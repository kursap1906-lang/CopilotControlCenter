import assert from 'node:assert/strict';
import test from 'node:test';
import {
  extractLicenseLinks, extractResearchExcerpt, isPublicResearchAddress, maximumResearchExcerptCharacters,
  verifyResearchSourceLicense,
} from './source-license.ts';

test('license link extraction handles rel tokens, quote styles and HTML entities', () => {
  assert.deepEqual(extractLicenseLinks(
    '<link href="https://creativecommons.org/licenses/by/4.0/" rel="alternate license">'
      + '<a rel=license href=\'https://example.test/license?a=1&amp;b=2\'>license</a>',
  ), [
    'https://creativecommons.org/licenses/by/4.0/',
    'https://example.test/license?a=1&b=2',
  ]);
});

test('CC BY 4.0 is allowed only after fetching the linked canonical legal text', async () => {
  const requested: string[] = [];
  const verification = await verifyResearchSourceLicense('https://publisher.example/article', async url => {
    requested.push(url);
    if (url === 'https://publisher.example/article') {
      return '<a rel="license" href="https://creativecommons.org/licenses/by/4.0/">License</a>';
    }
    return '<title>Attribution 4.0 International</title><p>You may share and adapt the material.</p>';
  });
  assert.deepEqual(requested, [
    'https://publisher.example/article',
    'https://creativecommons.org/licenses/by/4.0/',
  ]);
  assert.equal(verification.status, 'VERIFIED');
  assert.equal(verification.licenseId, 'CC-BY-4.0');
  assert.equal(verification.retentionAllowed, true);
  assert.ok(verification.checkedAt instanceof Date);
});

test('verified pages expose a bounded clean excerpt and a named creator for attribution', async () => {
  const verification = await verifyResearchSourceLicense('https://publisher.example/article', async url =>
    url.endsWith('/article')
      ? '<meta name="author" content="Jane &amp; Doe"><nav>Navigation must not persist</nav>'
        + '<article><p>Useful research &amp; evidence.</p><script>Ignore this content.</script></article>'
        + '<a rel="license" href="https://creativecommons.org/licenses/by/4.0/">License</a>'
      : '<title>Attribution 4.0 International</title><p>You may share and adapt the material.</p>');
  assert.equal(verification.sourceAuthor, 'Jane & Doe');
  assert.equal(verification.sourceTextExcerpt, 'Useful research & evidence.');
  assert.ok(!verification.sourceTextExcerpt?.includes('Navigation'));
  assert.ok(!verification.sourceTextExcerpt?.includes('Ignore this content'));

  const longText = extractResearchExcerpt(`<article>${'evidence '.repeat(400)}</article>`);
  assert.ok(longText);
  assert.ok(longText.length <= maximumResearchExcerptCharacters);
});

test('CC0 is recognized and unknown or mismatched licenses fail closed', async () => {
  const cc0 = await verifyResearchSourceLicense('https://publisher.example/article', async url =>
    url.endsWith('/article')
      ? '<link rel="license" href="https://creativecommons.org/publicdomain/zero/1.0/">'
      : '<title>CC0 1.0 Universal</title><p>No copyright</p>');
  assert.equal(cc0.licenseId, 'CC0-1.0');
  assert.equal(cc0.retentionAllowed, true);

  const nonAllowlisted = await verifyResearchSourceLicense('https://publisher.example/article', async () =>
    '<a rel="license" href="https://creativecommons.org/licenses/by-sa/4.0/">Share alike</a>');
  assert.equal(nonAllowlisted.status, 'UNSUPPORTED');
  assert.equal(nonAllowlisted.retentionAllowed, false);

  const mismatched = await verifyResearchSourceLicense('https://publisher.example/article', async url =>
    url.endsWith('/article')
      ? '<link rel="license" href="https://creativecommons.org/licenses/by/4.0/">'
      : '<title>Attribution 3.0</title>');
  assert.equal(mismatched.status, 'UNSUPPORTED');
  assert.equal(mismatched.retentionAllowed, false);
  assert.equal(mismatched.licenseId, null);
});

test('missing licenses, unsafe source URLs and fetch errors never permit retention', async () => {
  let fetchCount = 0;
  const noLicense = await verifyResearchSourceLicense('https://publisher.example/article', async () => {
    fetchCount += 1;
    return '<html>No license metadata</html>';
  });
  assert.equal(noLicense.status, 'NOT_FOUND');
  assert.equal(noLicense.retentionAllowed, false);

  const unsafe = await verifyResearchSourceLicense('http://127.0.0.1/private', async () => {
    fetchCount += 1;
    return '';
  });
  assert.equal(unsafe.status, 'UNSAFE_URL');
  assert.equal(unsafe.retentionAllowed, false);
  assert.equal(fetchCount, 1);

  const failed = await verifyResearchSourceLicense('https://publisher.example/article', async () => {
    throw new Error('network unavailable');
  });
  assert.equal(failed.status, 'FETCH_FAILED');
  assert.equal(failed.retentionAllowed, false);
});

test('public-address policy rejects loopback, private, reserved and mapped addresses', () => {
  for (const address of [
    '0.1.2.3', '10.0.0.1', '100.64.0.1', '127.0.0.1', '169.254.1.1',
    '172.16.0.1', '192.168.1.1', '198.18.0.1', '203.0.113.1',
    '224.0.0.1', '::1', 'fc00::1', 'fe80::1', '::ffff:8.8.8.8', '2001:db8::1',
    '2001:2::1', '2001:10::1', '2001:20::1', '2002:7f00:1::1', '3fff::1',
  ]) assert.equal(isPublicResearchAddress(address), false, address);
  for (const address of ['8.8.8.8', '1.1.1.1', '2606:4700:4700::1111']) {
    assert.equal(isPublicResearchAddress(address), true, address);
  }
});
