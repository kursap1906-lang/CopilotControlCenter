import type { Prisma } from '../generated/prisma/client.ts';

export const openAiLeaderAutomation = { kind: 'OPENAI_TEAM_LEADER' } as const;

export function isMandatoryOpenAiLeader(bot: { automation: Prisma.JsonValue }): boolean {
  const value = bot.automation;
  return value !== null && typeof value === 'object' && !Array.isArray(value) &&
    value.kind === openAiLeaderAutomation.kind;
}

export async function createOpenAiTeamLeader(
  tx: Prisma.TransactionClient,
  teamId: string,
  data: Prisma.BotUncheckedCreateInput,
) {
  const bot = await tx.bot.create({ data: { ...data, automation: openAiLeaderAutomation } });
  return tx.teamBot.create({ data: { teamId, botId: bot.id } });
}
