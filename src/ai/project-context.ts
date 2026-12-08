import type { Prisma } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';

const contextSelect = {
  id: true, name: true, description: true, brief: true, repository: true,
  repositoryContext: true, updatedAt: true,
  teams: {
    orderBy: { id: 'asc' },
    select: { id: true, name: true, description: true, roadmap: true },
  },
  tasks: {
    orderBy: { id: 'asc' },
    select: {
      id: true, title: true, description: true, status: true, teamId: true, botId: true,
      milestoneId: true, acceptanceCriteria: true, fileScopes: true,
    },
  },
  aiAnalyses: {
    where: { kind: 'PROJECT_BRIEF_SPECIFICATION', status: 'COMPLETED', teamId: null },
    orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: 1,
    select: { id: true, result: true, createdAt: true },
  },
} satisfies Prisma.ProjectSelect;
type ProjectAiContext = Prisma.ProjectGetPayload<{ select: typeof contextSelect }>;

export async function loadProjectAiContext(
  prisma: { project: { findFirst: (args: {
    where: Prisma.ProjectWhereInput; select: typeof contextSelect;
  }) => Promise<ProjectAiContext | null> } }, userId: string, projectId: string,
) {
  const project = await prisma.project.findFirst({
    where: { id: projectId, userId, deletedAt: null },
    select: contextSelect,
  });
  if (!project) throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Nie znaleziono projektu w Twoim obszarze.');
  return project;
}
