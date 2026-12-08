import type { Prisma } from '../generated/prisma/client.ts';
import { parseBotAvailabilityOverrides } from './bot-catalog.ts';

type AvailabilityStore = Pick<Prisma.TransactionClient, 'botCatalogAvailability' | 'botDefinition'>;

export async function getBotAvailabilityOverrides(store: AvailabilityStore) {
  const setting = await store.botCatalogAvailability.findUnique({
    where: { id: 'global' },
    select: { overrides: true },
  });
  const overrides = parseBotAvailabilityOverrides(setting?.overrides);
  const ids = Object.keys(overrides.definitions);
  if (!ids.length) return overrides;

  const definitions = await store.botDefinition.findMany({
    where: { id: { in: ids } },
    select: { id: true, sourceDefinitionId: true },
  });
  for (const definition of definitions) {
    const sourceId = definition.sourceDefinitionId;
    if (!sourceId) continue;
    if (typeof overrides.definitions[sourceId] !== 'boolean') {
      overrides.definitions[sourceId] = overrides.definitions[definition.id]!;
    }
  }
  const copies = await store.botDefinition.findMany({
    where: { sourceDefinitionId: { in: Object.keys(overrides.definitions) } },
    select: { id: true, sourceDefinitionId: true },
  });
  for (const copy of copies) {
    if (copy.sourceDefinitionId) {
      overrides.definitions[copy.id] = overrides.definitions[copy.sourceDefinitionId]!;
    }
  }
  return overrides;
}
