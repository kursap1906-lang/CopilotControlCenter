import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { z } from 'zod';
import { applicationReportSchema } from './application-control.ts';
import { ApiError } from '../http/errors.ts';
import type { workspaceGitHubClient } from './github.ts';

export async function applicationControlBundle() {
  const names = ['common.mjs', 'node.mjs', 'browser.mjs', 'common.d.mts', 'node.d.mts', 'browser.d.mts'];
  const files = await Promise.all(names.map(async name => ({
    path: `.ccc/application-control/${name}`,
    content: await readFile(new URL(`./control-sdk/${name}`, import.meta.url), 'utf8'),
  })));
  files.push({
    path: '.ccc/application-control/report.schema.json',
    content: JSON.stringify(z.toJSONSchema(applicationReportSchema, { io: 'input' }), null, 2),
  });
  return { version: 1, files: files.map(file => ({
    ...file, sha256: createHash('sha256').update(file.content).digest('hex'),
  })) };
}

export async function copyApplicationControl(
  github: Awaited<ReturnType<typeof workspaceGitHubClient>>, branch: string,
) {
  const bundle = await applicationControlBundle();
  for (const file of bundle.files) {
    try {
      await github(`/contents/${file.path}?ref=${encodeURIComponent(branch)}`, z.object({ sha: z.string() }));
      // Existing integrations belong to the project; never overwrite them implicitly.
      continue;
    } catch (error) {
      if (!(error instanceof ApiError) || error.code !== 'GITHUB_NOT_FOUND') throw error;
    }
    await github(`/contents/${file.path}`, z.object({ commit: z.object({ sha: z.string() }) }), 'PUT', {
      message: `Install Application Control v${bundle.version}: ${file.path}`,
      branch, content: Buffer.from(file.content).toString('base64'),
    });
  }
}
