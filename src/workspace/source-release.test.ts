import assert from 'node:assert/strict';
import test from 'node:test';
import { assertDeployedSourceCommit } from './source-release.ts';

test('Source promotion requires the exact clean deployed commit', async () => {
  const sha = 'a'.repeat(40);
  for (const marker of [
    { commit: 'b'.repeat(40), includesLocalChanges: false },
    { commit: sha, includesLocalChanges: true },
  ]) {
    await assert.rejects(assertDeployedSourceCommit(sha, async () => Response.json(marker)),
      { code: 'SOURCE_STAGING_NOT_DEPLOYED' });
  }
  await assertDeployedSourceCommit(sha, async url => {
    assert.equal(String(url), 'https://staging.copilotcontrolcenter.com/deployment.json');
    return Response.json({ commit: sha, includesLocalChanges: false });
  });
  await assert.rejects(
    assertDeployedSourceCommit(sha, async () => new Response('', { status: 503 })),
    { code: 'SOURCE_STAGING_UNAVAILABLE' },
  );
});
