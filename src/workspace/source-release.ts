import { z } from 'zod';
import { ApiError } from '../http/errors.ts';

export const sourceStagingOrigin = 'https://staging.copilotcontrolcenter.com';

export function executionBaseBranch(isSource: boolean, defaultBranch: string | null): string {
  const branch = isSource ? 'staging' : defaultBranch;
  if (!branch?.trim()) {
    throw new ApiError(409, 'PROJECT_DEFAULT_BRANCH_REQUIRED', 'Repozytorium nie ma skonfigurowanego domyślnego brancha.');
  }
  return branch;
}

export async function assertDeployedSourceCommit(sha: string, fetcher: typeof fetch = fetch) {
  const response = await fetcher(`${sourceStagingOrigin}/deployment.json`, {
    signal: AbortSignal.timeout(10000), redirect: 'error',
    headers: { 'cache-control': 'no-cache' },
  });
  if (!response.ok) throw new ApiError(409, 'SOURCE_STAGING_UNAVAILABLE', 'Nie można potwierdzić wdrożenia staging.');
  const marker = z.object({
    commit: z.string().regex(/^[a-f0-9]{40}$/),
    includesLocalChanges: z.boolean(),
  }).parse(await response.json());
  if (marker.commit !== sha || marker.includesLocalChanges) {
    throw new ApiError(409, 'SOURCE_STAGING_NOT_DEPLOYED', 'Najpierw poczekaj na wdrożenie dokładnie tego commita na staging i przetestuj aplikację.');
  }
}
