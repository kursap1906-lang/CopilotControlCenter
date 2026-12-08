import type { GitHubAccount } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';

export const botRepositoryInclude = {
  project: { include: { mainGithubAccount: true } },
} as const;

export function botRepositoryAccount(bot: {
  userId: string;
  repository: string;
  project: { userId: string; repository: string | null; deletedAt: Date | null; mainGithubAccount: GitHubAccount | null };
}): GitHubAccount {
  const { project } = bot;
  const account = project.mainGithubAccount;
  if (project.userId !== bot.userId || project.deletedAt ||
      project.repository !== bot.repository || !account || account.userId !== bot.userId) {
    throw new ApiError(409, 'PROJECT_REPOSITORY_REQUIRED', 'Skonfiguruj dostęp do repozytorium projektu.');
  }
  if (account.status !== 'ACTIVE' || account.tokenExpiresAt && account.tokenExpiresAt <= new Date()) {
    throw new ApiError(401, 'GITHUB_REAUTH_REQUIRED', 'Połącz ponownie integrację GitHub projektu.');
  }
  return account;
}
