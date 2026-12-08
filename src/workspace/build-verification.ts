import { z } from 'zod';
import { parseDocument } from 'yaml';
import { detectProjectTechnologies } from '../projects/project-scanner.ts';
import { ApiError } from '../http/errors.ts';
import type { workspaceGitHubClient } from './github.ts';

type GitHub = Awaited<ReturnType<typeof workspaceGitHubClient>>;
export const verificationJobNames = ['ccc-build', 'ccc-tests', 'ccc-runtime'] as const;
const permissionsSchema = z.record(z.string(), z.enum(['read', 'write', 'none'])).refine(value =>
  Object.entries(value).every(([key, permission]) => permission !== 'write' || ['pages', 'id-token', 'deployments'].includes(key)));
const isolatedWorkflowSchema = z.object({
  permissions: permissionsSchema,
  jobs: z.record(z.string(), z.object({
    name: z.string().optional(),
    'runs-on': z.enum(['ubuntu-latest', 'ubuntu-24.04', 'ubuntu-22.04', 'windows-latest', 'macos-latest']),
    'timeout-minutes': z.number().int().min(1).max(30),
    permissions: permissionsSchema.optional(),
  }).passthrough()).refine(jobs => Object.keys(jobs).length <= 10 && verificationJobNames.every(name =>
    Object.entries(jobs).filter(([key, job]) => (job.name ?? key) === name).length === 1)),
});

export function assertIsolatedPreviewWorkflow(text: string) {
  const document = parseDocument(text, { uniqueKeys: true });
  if (document.errors.length) throw new ApiError(409, 'PREVIEW_WORKFLOW_INVALID', 'Workflow ma niepoprawny YAML.');
  let value: unknown;
  try { value = document.toJS({ maxAliasCount: 50 }); } catch (error) {
    if (!(error instanceof ReferenceError)) throw error;
    throw new ApiError(409, 'PREVIEW_WORKFLOW_INVALID', 'Workflow przekracza limit aliasów YAML.');
  }
  if (!isolatedWorkflowSchema.safeParse(value).success) throw new ApiError(409, 'PREVIEW_WORKFLOW_ISOLATION_REQUIRED',
    'Workflow wymaga jawnych minimalnych permissions, maksymalnie 10 zadań na statycznie wskazanych GitHub-hosted runners, timeout-minutes 1–30 oraz osobnych ccc-build, ccc-tests, ccc-runtime. Self-hosted i dynamiczne runners nie są uruchamiane.');
}
export const buildJobsSchema = z.object({
  jobs: z.array(z.object({
    id: z.number().int().positive(), name: z.string(), status: z.string(),
    conclusion: z.string().nullable(), html_url: z.url(),
    steps: z.array(z.object({ name: z.string(), status: z.string(), conclusion: z.string().nullable() })).optional(),
  })),
});

export function verificationResults(jobs: z.infer<typeof buildJobsSchema>['jobs']) {
  return Object.fromEntries(verificationJobNames.map(name => {
    const matches = jobs.filter(job => job.name === name);
    const status: 'not_reported' | 'running' | 'passed' | 'failed' = matches.length !== 1 ? 'not_reported' : matches[0]!.status !== 'completed' ? 'running' :
      matches[0]!.conclusion === 'success' ? 'passed' : 'failed';
    return [name, status] as const;
  }));
}

export async function inspectBuildConfiguration(github: GitHub, sha: string) {
  const tree = await github(`/git/trees/${sha}?recursive=1`, z.object({
    truncated: z.boolean(), tree: z.array(z.object({ path: z.string(), type: z.string() })),
  }));
  if (tree.data.truncated || tree.hasNext) throw new ApiError(409, 'BUILD_TREE_INCOMPLETE', 'GitHub zwrócił niepełne drzewo plików. Nie zgadujemy konfiguracji builda.');
  const paths = tree.data.tree.filter(file => file.type === 'blob').map(file => file.path);
  return {
    sha, technologies: detectProjectTechnologies(paths),
    configurations: paths.filter(path => /(^|\/)(package\.json|pubspec\.yaml|pom\.xml|build\.gradle(\.kts)?|pyproject\.toml|Cargo\.toml|go\.mod|Dockerfile|Makefile)$|\.(csproj|sln)$|^\.github\/workflows\/[^/]+\.ya?ml$/i.test(path)),
  };
}
