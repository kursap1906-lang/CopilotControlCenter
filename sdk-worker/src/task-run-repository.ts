import { createHash } from 'node:crypto';
import { z } from 'zod';
import { readLimited } from './isolation.ts';
import { checkedFile, checkedPath, maxFileBytes, maxRepositoryBytes, maxRepositoryFiles, type RepositoryFile } from './task-run-bounds.ts';

const sha = z.string().regex(/^[a-f0-9]{40}$/);
const entrySchema = z.object({
  path: z.string(), mode: z.string(), type: z.string(), sha,
  size: z.number().int().nonnegative().optional(),
});

// Only this broker has credentials/network access; model tools cannot choose URLs.
export async function readTaskRepository(options: {
  repository: string; branch: string; token: string; signal: AbortSignal; fetcher?: typeof fetch;
}): Promise<{ baseSha: string; files: RepositoryFile[] }> {
  if (!/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(options.repository) ||
      options.repository.split('/').some((part) => part === '.' || part === '..') ||
      !options.branch || options.branch.length > 255 || /[\u0000-\u001f\u007f]/.test(options.branch)) {
    throw new Error('Invalid repository context.');
  }
  const api = `https://api.github.com/repos/${options.repository}`;
  const get = async (path: string, limit: number): Promise<unknown> => {
    options.signal.throwIfAborted();
    const response = await (options.fetcher ?? fetch)(`${api}${path}`, {
      method: 'GET', redirect: 'error',
      headers: {
        accept: 'application/vnd.github+json',
        authorization: `Bearer ${options.token}`,
        'x-github-api-version': '2022-11-28',
      },
      signal: AbortSignal.any([options.signal, AbortSignal.timeout(15_000)]),
    });
    if (!response.ok || !response.body) throw new Error('Repository read failed.');
    return JSON.parse((await readLimited(response.body, limit)).toString('utf8'));
  };
  const commit = z.object({ sha }).parse(await get(`/commits/${encodeURIComponent(options.branch)}`, 128 * 1024));
  const tree = z.object({
    truncated: z.literal(false),
    tree: z.array(entrySchema).max(2000),
  }).parse(await get(`/git/trees/${commit.sha}?recursive=1`, 1024 * 1024));
  // Automation is deliberately absent from the editable checkout and proposals.
  const blobs = tree.tree.filter((entry) => entry.type !== 'tree' &&
    entry.path.split('/')[0]?.toLowerCase() !== '.github');
  if (blobs.length > maxRepositoryFiles) throw new Error('Repository file count exceeded its safety limit.');
  let total = 0;
  for (const entry of blobs) {
    checkedPath(entry.path);
    if (entry.type !== 'blob' || !['100644', '100755'].includes(entry.mode) ||
        entry.size === undefined || entry.size > maxFileBytes) {
      throw new Error('Unsupported repository entry (links, submodules or oversized files).');
    }
    total += entry.size;
  }
  if (total > maxRepositoryBytes || new Set(blobs.map((file) => file.path)).size !== blobs.length) {
    throw new Error('Repository exceeded its safety limits.');
  }
  const files: RepositoryFile[] = [];
  for (const entry of blobs) {
    const blob = z.object({
      encoding: z.literal('base64'), size: z.number().int(), content: z.string(),
    }).parse(await get(`/git/blobs/${entry.sha}`, 400 * 1024));
    const file = checkedFile({
      path: entry.path, executable: entry.mode === '100755',
      contentBase64: blob.content.replace(/\n/g, ''),
    });
    const bytes = Buffer.from(file.contentBase64, 'base64');
    const hash = createHash('sha1').update(`blob ${bytes.length}\0`).update(bytes).digest('hex');
    if (hash !== entry.sha || bytes.length !== blob.size || bytes.length !== entry.size) {
      throw new Error('Repository blob integrity check failed.');
    }
    files.push(file);
  }
  return { baseSha: commit.sha, files };
}
