import assert from 'node:assert/strict';
import test from 'node:test';
import { readNbpUsdPlnRate } from './nbp-rate.ts';

test('reads and validates the latest NBP USD/PLN rate', async () => {
  const result = await readNbpUsdPlnRate(async () => new Response(JSON.stringify({
    code: 'USD',
    rates: [{ effectiveDate: '2026-03-10', mid: 3.9876 }],
  })));

  assert.deepEqual(result, {
    rate: { source: 'NBP', usdPln: 3.9876, effectiveDate: '2026-03-10' },
    error: null,
  });
});

test('reports NBP HTTP errors without inventing a rate', async () => {
  const result = await readNbpUsdPlnRate(async () => new Response(null, { status: 503 }));

  assert.equal(result.rate, null);
  assert.equal(result.error, 'Serwer NBP zwrócił HTTP 503.');
});

test('rejects malformed NBP responses', async () => {
  const result = await readNbpUsdPlnRate(async () => new Response(JSON.stringify({
    code: 'USD',
    rates: [{ effectiveDate: 'not-a-date', mid: 0 }],
  })));

  assert.equal(result.rate, null);
  assert.equal(result.error, 'Serwer NBP zwrócił nieprawidłowy kurs przeliczenia wpisów na kredyty AI.');
});

test('network failures do not expose provider currency details', async () => {
  const result = await readNbpUsdPlnRate(async () => { throw new Error('USD/PLN unavailable'); });
  assert.equal(result.rate, null);
  assert.equal(result.error, 'Nie udało się pobrać kursu przeliczenia wpisów na kredyty AI z NBP.');
});
