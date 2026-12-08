import { z } from 'zod';

export const projectBriefRegenerationSchema = z.enum(['illustrations', 'references', 'descriptions']);
export type ProjectBriefRegeneration = z.infer<typeof projectBriefRegenerationSchema>;

export function regenerationCheckpointKeys(
  category: ProjectBriefRegeneration,
  sections: readonly { id: string }[],
  artworks: readonly { kind: string }[],
): string[] {
  const keys = new Set<string>();
  const add = (key: string) => { keys.add(key); keys.add(`provider:${key}`); };
  if (category === 'descriptions') {
    for (const section of sections) {
      add(`chapter:${section.id}`);
      add(`repair:${section.id}`);
    }
    for (const role of ['critic', 'consistency', 'scenario', 'technical']) {
      add(`review:${role}`);
      add(`recheck:${role}`);
    }
    keys.add('quality');
  }
  if (category === 'references') {
    for (const section of sections) add(`visuals:${section.id}`);
  }
  for (const [index, artwork] of artworks.entries()) {
    if ((category === 'references' && artwork.kind === 'interface') ||
        (category === 'illustrations' && artwork.kind !== 'interface')) add(`artwork:${index}`);
  }
  return [...keys];
}
