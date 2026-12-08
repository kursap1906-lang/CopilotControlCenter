import { z } from 'zod';
import type { Prisma } from '../generated/prisma/client.ts';
import { ApiError } from '../http/errors.ts';

export const projectBriefBackgroundSettingsSchema = z.object({
  automaticApproval: z.boolean(),
  incrementTokens: z.number().int().min(1).max(2_000_000),
  resumeInterrupted: z.boolean(),
  notifications: z.boolean(),
  artworkRetryAttempts: z.number().int().min(1).max(4).default(4),
}).strict();

export type ProjectBriefBackgroundSettings = z.infer<typeof projectBriefBackgroundSettingsSchema>;

export const defaultProjectBriefBackgroundSettings: ProjectBriefBackgroundSettings = {
  automaticApproval: false,
  incrementTokens: 1000,
  resumeInterrupted: false,
  notifications: true,
  artworkRetryAttempts: 4,
};

export function readProjectBriefBackgroundSettings(value: unknown): ProjectBriefBackgroundSettings {
  return value == null
    ? defaultProjectBriefBackgroundSettings
    : projectBriefBackgroundSettingsSchema.parse(value);
}

export async function loadProjectBriefBackgroundSettings(
  tx: Prisma.TransactionClient, userId: string, projectId: string,
): Promise<ProjectBriefBackgroundSettings> {
  const rows = await tx.$queryRaw<{ briefBackgroundSettings: unknown }[]>`
    SELECT "briefBackgroundSettings" FROM "Project"
    WHERE "id" = ${projectId} AND "userId" = ${userId} AND "deletedAt" IS NULL
  `;
  if (rows.length !== 1) throw new ApiError(404, 'PROJECT_NOT_FOUND', 'Nie znaleziono projektu.');
  return readProjectBriefBackgroundSettings(rows[0]!.briefBackgroundSettings);
}
