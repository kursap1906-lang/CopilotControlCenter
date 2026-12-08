import { z } from 'zod';
import { ApiError } from '../http/errors.ts';
import type { workspaceGitHubClient } from '../workspace/github.ts';

type GitHub = Awaited<ReturnType<typeof workspaceGitHubClient>>;
const sha = z.string().regex(/^[a-f0-9]{40}$/i);
const maximumFiles = 12;
const maximumBytes = 64000;
const eligible = /^(?:README(?:\.md)?|package\.json|pubspec\.yaml|pom\.xml|docs\/[^/]+\.(?:md|txt)|(?:src|lib|app|backend|frontend|mobile)\/.+\.(?:ts|tsx|js|jsx|java|dart|py|go|rs|cs))$/i;
const excluded = /(?:^|\/)(?:node_modules|vendor|generated|build|dist|\.git|secrets?|credentials?|private|fixtures?)(?:\/|[._-])|(?:password|secret|credential|token|key)(?:s)?[._-]/i;

export async function repositoryHead(github: GitHub, branch: string) {
  return (await github(`/git/ref/heads/${branch.split('/').map(encodeURIComponent).join('/')}`,
    z.object({ object: z.object({ sha }) }))).data.object.sha;
}

export async function loadRepositoryContext(github: GitHub, branch: string) {
  const commit = await repositoryHead(github, branch);
  const tree = await github(`/git/trees/${commit}?recursive=1`, z.object({
    truncated: z.boolean(),
    tree: z.array(z.object({ path: z.string(), type: z.string(), size: z.number().int().nonnegative().optional() })),
  }));
  if (tree.data.truncated || tree.hasNext) throw new ApiError(409, 'AI_REPOSITORY_TREE_INCOMPLETE', 'Niepełne drzewo repozytorium. Nie wygenerowano planu z niepełnego kontekstu.');
  const eligibleFiles = tree.data.tree.filter(file => file.type === 'blob' && eligible.test(file.path) && !excluded.test(file.path));
  if (eligibleFiles.some(file => file.size === undefined)) {
    throw new ApiError(502, 'AI_REPOSITORY_FILE_INVALID', 'Drzewo repozytorium nie zawiera rozmiaru pliku kodu.');
  }
  const candidates = eligibleFiles.filter(file => file.size! <= 16000)
    .sort((a, b) => Number(!/^(README|package\.json|pubspec\.yaml|pom\.xml|docs\/)/i.test(a.path)) -
      Number(!/^(README|package\.json|pubspec\.yaml|pom\.xml|docs\/)/i.test(b.path)) || a.path.localeCompare(b.path));
  const files: { path: string; content: string }[] = [];
  let bytes = 0;
  for (const candidate of candidates) {
    if (files.length >= maximumFiles) break;
    if (bytes + candidate.size! > maximumBytes) continue;
    const response = await github(`/contents/${candidate.path.split('/').map(encodeURIComponent).join('/')}?ref=${commit}`,
      z.object({ encoding: z.literal('base64'), content: z.string().max(24000), size: z.number().int().max(16000) }));
    const content = Buffer.from(response.data.content, 'base64');
    if (content.length !== response.data.size || content.length !== candidate.size) throw new ApiError(502, 'AI_REPOSITORY_FILE_INVALID', 'Rozmiar pliku repozytorium nie zgadza się z metadanymi.');
    let text: string;
    try { text = new TextDecoder('utf-8', { fatal: true }).decode(content); } catch (error) {
      if (!(error instanceof TypeError)) throw error;
      throw new ApiError(409, 'AI_REPOSITORY_FILE_INVALID', 'Plik kodu nie jest poprawnym tekstem UTF-8.');
    }
    if (text.includes('\0')) throw new ApiError(409, 'AI_REPOSITORY_FILE_INVALID', 'Plik kodu zawiera dane binarne.');
    // Fail closed rather than sending obvious embedded credentials to the model.
    if (/-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,})/.test(text)) {
      throw new ApiError(409, 'AI_REPOSITORY_CREDENTIAL_DETECTED', 'W kodzie wykryto możliwe poświadczenia. Usuń je z repozytorium i unieważnij przed analizą.');
    }
    bytes += content.length;
    files.push({ path: candidate.path, content: text });
  }
  return {
    branch, commit, files, bytes,
    eligibleFileCount: eligibleFiles.length,
    partial: files.length < eligibleFiles.length,
    note: 'Ograniczony wycinek kodu i dokumentacji, nie pełny audyt. Pozostałe pliki nie zostały przeczytane. Nie wyciągaj wniosków o ich zawartości.',
  };
}

export async function loadOptionalRepositoryContext(github: GitHub, branch: string) {
  try {
    return await loadRepositoryContext(github, branch);
  } catch (error) {
    if (error instanceof ApiError && error.code === 'GITHUB_REPOSITORY_CONFLICT') return null;
    throw error;
  }
}
