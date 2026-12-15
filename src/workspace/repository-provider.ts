import { z } from 'zod';
import { ApiError } from '../http/errors.ts';
import { runChangesSchema, type RunChange } from './run-shared.ts';

const repositoryName = z.string().regex(/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/);
const shaSchema = z.string().regex(/^[a-f0-9]{40}$/);
const refSchema = z.object({ object: z.object({ sha: shaSchema }) });
const updatedRefSchema = z.object({ ref: z.string(), object: z.object({ sha: shaSchema }) });
const commitSchema = z.object({
  sha: shaSchema,
  message: z.string(),
  parents: z.array(z.object({ sha: shaSchema })),
});
const baseCommitSchema = z.object({ tree: z.object({ sha: shaSchema }) });
const blobSchema = z.object({ sha: shaSchema });
const treeSchema = z.object({ sha: shaSchema });
const githubUrl = z.url().refine(value => new URL(value).origin === 'https://github.com');
const pullSchema = z.object({
  number: z.number().int().positive(),
  html_url: githubUrl,
  head: z.object({ ref: z.string(), sha: shaSchema }),
  base: z.object({ ref: z.string() }),
});
const pullListSchema = z.array(pullSchema);

export interface RepositoryProvider {
  getBranchSha(branch: string): Promise<string>;
  publishChanges(input: {
    branch: string;
    baseSha: string;
    taskRunId: string;
    title: string;
    changes: RunChange[];
  }): Promise<{ commitSha: string }>;
  ensurePullRequest(input: {
    branch: string;
    baseBranch: string;
    expectedHeadSha: string;
    title: string;
    body: string;
  }): Promise<{ number: number; url: string }>;
}

export class GitHubRepositoryProvider implements RepositoryProvider {
  private readonly repository: string;
  private readonly token: string;
  private readonly fetcher: typeof fetch;
  private readonly api: string;

  constructor(repository: string, token: string, fetcher: typeof fetch = fetch) {
    this.repository = repositoryName.parse(repository);
    if (!token.trim()) throw new TypeError('A GitHub repository token is required.');
    this.token = token;
    this.fetcher = fetcher;
    this.api = `https://api.github.com/repos/${repository.split('/').map(encodeURIComponent).join('/')}`;
  }

  async getBranchSha(branch: string): Promise<string> {
    const ref = await this.request(`/git/ref/heads/${this.branchPath(branch)}`, refSchema);
    return ref.object.sha;
  }

  async publishChanges(input: {
    branch: string;
    baseSha: string;
    taskRunId: string;
    title: string;
    changes: RunChange[];
  }): Promise<{ commitSha: string }> {
    const branch = this.branchPath(input.branch);
    const baseSha = shaSchema.parse(input.baseSha);
    const taskRunId = z.string().regex(/^[A-Za-z0-9_-]{1,64}$/).parse(input.taskRunId);
    const changes = runChangesSchema.parse(input.changes);
    if (!changes.length) throw new ApiError(409, 'RUN_HAS_NO_CHANGES', 'Uruchomienie nie zawiera zmian do opublikowania.');

    const existing = await this.optionalBranchSha(branch);
    if (existing && existing !== baseSha) {
      const recovered = await this.recoverCommit(existing, baseSha, taskRunId);
      if (recovered) return { commitSha: recovered };
      throw new ApiError(409, 'RUN_BRANCH_CHANGED', 'Gałąź zmieniła się od wykonania zadania. Nie nadpisano historii.');
    }

    const base = await this.request(`/git/commits/${baseSha}`, baseCommitSchema);
    const entries: Record<string, unknown>[] = [];
    for (const change of changes) {
      const mode = change.executable ? '100755' : '100644';
      if (change.status === 'deleted') {
        entries.push({ path: change.path, mode, type: 'blob', sha: null });
        continue;
      }
      const blob = await this.request('/git/blobs', blobSchema, 'POST', {
        content: change.contentBase64, encoding: 'base64',
      });
      entries.push({ path: change.path, mode, type: 'blob', sha: blob.sha });
    }
    const tree = await this.request('/git/trees', treeSchema, 'POST', {
      base_tree: base.tree.sha, tree: entries,
    });
    const message = `${input.title.replace(/[\r\n]+/g, ' ').slice(0, 200)}\n\nCCC-TaskRun:${taskRunId}`;
    const commit = await this.request('/git/commits', commitSchema, 'POST', {
      message, tree: tree.sha, parents: [baseSha],
    });
    try {
      let updatedRef: z.infer<typeof updatedRefSchema>;
      if (existing) {
        updatedRef = await this.request(`/git/refs/heads/${branch}`, updatedRefSchema, 'PATCH', {
          sha: commit.sha, force: false,
        });
      } else {
        updatedRef = await this.request('/git/refs', updatedRefSchema, 'POST', {
          ref: `refs/heads/${input.branch}`, sha: commit.sha,
        });
      }
      if (updatedRef.object.sha !== commit.sha) {
        throw new ApiError(502, 'GITHUB_RESPONSE_INVALID', 'GitHub nie potwierdził oczekiwanego commita gałęzi.');
      }
    } catch (error) {
      if (!(error instanceof ApiError) || error.code !== 'GITHUB_REJECTED') throw error;
      const current = await this.optionalBranchSha(branch);
      const recovered = current ? await this.recoverCommit(current, baseSha, taskRunId) : null;
      if (!recovered) throw error;
      return { commitSha: recovered };
    }
    return { commitSha: commit.sha };
  }

  async ensurePullRequest(input: {
    branch: string;
    baseBranch: string;
    expectedHeadSha: string;
    title: string;
    body: string;
  }): Promise<{ number: number; url: string }> {
    const headSha = shaSchema.parse(input.expectedHeadSha);
    const head = `${this.repository.split('/')[0]}:${input.branch}`;
    const query = new URLSearchParams({ state: 'open', head, base: input.baseBranch, per_page: '100' });
    const existing = await this.request(`/pulls?${query}`, pullListSchema);
    if (existing.length > 1 || existing.some(pull =>
      pull.head.ref !== input.branch || pull.base.ref !== input.baseBranch || pull.head.sha !== headSha,
    )) {
      throw new ApiError(409, 'GITHUB_PR_CONFLICT', 'Istniejący Pull Request nie odpowiada sprawdzanej próbie.');
    }
    const pull = existing[0] ?? await this.request('/pulls', pullSchema, 'POST', {
      title: input.title.slice(0, 200), head: input.branch, base: input.baseBranch, body: input.body,
    });
    if (pull.head.ref !== input.branch || pull.base.ref !== input.baseBranch || pull.head.sha !== headSha) {
      throw new ApiError(409, 'GITHUB_PR_CONFLICT', 'GitHub zwrócił Pull Request dla innej gałęzi lub SHA.');
    }
    return { number: pull.number, url: pull.html_url };
  }

  private async optionalBranchSha(branch: string): Promise<string | null> {
    try {
      return await this.getBranchSha(branch);
    } catch (error) {
      if (error instanceof ApiError && error.code === 'GITHUB_NOT_FOUND') return null;
      throw error;
    }
  }

  private async recoverCommit(sha: string, baseSha: string, taskRunId: string): Promise<string | null> {
    const commit = await this.request(`/git/commits/${sha}`, commitSchema);
    return commit.parents[0]?.sha === baseSha && commit.message.includes(`CCC-TaskRun:${taskRunId}`)
      ? commit.sha : null;
  }

  private branchPath(branch: string): string {
    if (
      !/^ccc\/[A-Za-z0-9._/-]{1,220}$/.test(branch) ||
      branch.split('/').some(part => !part || part === '.' || part === '..')
    ) {
      throw new ApiError(400, 'SDK_BRANCH_INVALID', 'Gałąź wykonania ma nieprawidłową nazwę.');
    }
    return branch.split('/').map(encodeURIComponent).join('/');
  }

  private async request<T>(
    path: string,
    schema: z.ZodType<T>,
    method = 'GET',
    body?: unknown,
  ): Promise<T> {
    let response: Response;
    try {
      response = await this.fetcher(`${this.api}${path}`, {
        method, redirect: 'error', signal: AbortSignal.timeout(30_000),
        headers: {
          accept: 'application/vnd.github+json',
          authorization: `Bearer ${this.token}`,
          'x-github-api-version': '2022-11-28',
          'content-type': 'application/json',
        },
        ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      });
    } catch {
      throw new ApiError(502, 'GITHUB_REQUEST_FAILED', 'Nie udało się potwierdzić operacji GitHub.');
    }
    if (response.status === 401 || response.status === 403) {
      throw new ApiError(502, 'GITHUB_PERMISSION_DENIED', 'GitHub odmówił zapisu do repozytorium.');
    }
    if (response.status === 404) throw new ApiError(404, 'GITHUB_NOT_FOUND', 'Nie znaleziono repozytorium lub gałęzi.');
    if (response.status === 422) throw new ApiError(409, 'GITHUB_REJECTED', 'GitHub odrzucił żądanie zapisu.');
    if (!response.ok) throw new ApiError(502, 'GITHUB_REQUEST_FAILED', `GitHub zwrócił HTTP ${response.status}.`);
    if (path.startsWith('/pulls?') && response.headers.get('link')?.includes('rel="next"')) {
      throw new ApiError(409, 'GITHUB_PR_SEARCH_INCOMPLETE', 'Wyszukiwanie Pull Requestów wymaga paginacji.');
    }
    let payload: unknown;
    try {
      payload = await response.json();
    } catch {
      throw new ApiError(502, 'GITHUB_RESPONSE_INVALID', 'GitHub zwrócił nieprawidłową odpowiedź.');
    }
    const parsed = schema.safeParse(payload);
    if (!parsed.success) throw new ApiError(502, 'GITHUB_RESPONSE_INVALID', 'GitHub zwrócił nieprawidłową odpowiedź.');
    return parsed.data;
  }
}
