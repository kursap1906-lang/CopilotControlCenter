import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';

test('roadmap migration preserves populated legacy tasks and selects the latest surviving milestone', async () => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl) throw new Error('Set WORKSPACE_TEST_DATABASE_URL to the disposable integration database.');
  const url = new URL(databaseUrl);
  if (url.hostname !== 'workspace-db' || url.pathname !== '/workspace_integration') {
    throw new Error('Refusing to run migration tests outside the disposable integration database.');
  }
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  const migration = await readFile(new URL('../../prisma/migrations/20261027093000_roadmap_graph_tasks/migration.sql', import.meta.url), 'utf8');
  try {
    await prisma.$transaction(async tx => {
      await tx.$executeRawUnsafe('SET LOCAL search_path TO pg_temp');
      for (const statement of [
        'CREATE TEMP TABLE "Team" ("id" TEXT PRIMARY KEY, "roadmap" JSONB NOT NULL) ON COMMIT DROP',
        'CREATE TEMP TABLE "ProjectTask" ("id" TEXT PRIMARY KEY, "teamId" TEXT, "status" TEXT DEFAULT \'TODO\') ON COMMIT DROP',
        'CREATE TEMP TABLE "TeamExecution" ("id" TEXT PRIMARY KEY, "teamId" TEXT, "data" JSONB, "createdAt" TIMESTAMPTZ) ON COMMIT DROP',
      ]) await tx.$executeRawUnsafe(statement);
      await tx.$executeRaw`
        INSERT INTO "Team" ("id", "roadmap") VALUES
          ('with-history', '[{"id":"first","title":"First"},{"id":"second","title":"Second","status":"APPROVED"}]'::jsonb),
          ('empty', '[]'::jsonb), ('untouched', '[]'::jsonb)
      `;
      await tx.$executeRaw`
        INSERT INTO "ProjectTask" ("id", "teamId") VALUES
          ('shared-history', 'with-history'), ('deleted-stage', 'with-history'),
          ('unassigned', 'with-history'), ('empty-plan', 'empty'), ('project-only', NULL)
      `;
      await tx.$executeRaw`
        INSERT INTO "TeamExecution" ("id", "teamId", "data", "createdAt") VALUES
          ('old', 'with-history', '{"milestoneId":"first","items":[{"taskId":"shared-history"}]}'::jsonb, '2026-01-01'),
          ('new', 'with-history', '{"milestoneId":"second","items":[{"taskId":"shared-history"}]}'::jsonb, '2026-02-01'),
          ('deleted', 'with-history', '{"milestoneId":"removed","items":[{"taskId":"deleted-stage"},{"taskId":"shared-history"}]}'::jsonb, '2026-03-01')
      `;
      for (const statement of migration.split(';').map(value => value.trim()).filter(Boolean)) {
        await tx.$executeRawUnsafe(statement);
      }
      const tasks = await tx.$queryRaw<{ id: string; milestoneId: string | null; estimatedMinutes: number | null; acceptanceCriteria: string[] }[]>`
        SELECT "id", "milestoneId", "estimatedMinutes", "acceptanceCriteria" FROM "ProjectTask"
      `;
      assert.equal(tasks.length, 5);
      const milestoneByTask = new Map(tasks.map(task => [task.id, task.milestoneId]));
      assert.equal(milestoneByTask.get('shared-history'), 'second');
      for (const id of ['deleted-stage', 'unassigned', 'empty-plan']) assert.equal(milestoneByTask.get(id), 'imported-tasks');
      assert.equal(milestoneByTask.get('project-only'), null);
      assert.ok(tasks.every(task => task.estimatedMinutes === null && task.acceptanceCriteria.length === 0));
      const teams = await tx.$queryRaw<{ id: string; roadmap: { id: string; status?: string; dependsOn: string[]; position: { x: number; y: number } }[] }[]>`
        SELECT "id", "roadmap" FROM "Team"
      `;
      const history = teams.find(team => team.id === 'with-history')!.roadmap;
      assert.deepEqual(history.map(step => step.id), ['first', 'second', 'imported-tasks']);
      assert.deepEqual(history[0]!.dependsOn, []);
      assert.deepEqual(history[1]!.dependsOn, ['first']);
      assert.deepEqual(history[1]!.position, { x: 300, y: 20 });
      assert.equal(history[1]!.status, 'APPROVED');
      assert.deepEqual(teams.find(team => team.id === 'untouched')!.roadmap, []);
    }, { timeout: 30_000 });
  } finally {
    await prisma.$disconnect();
  }
});
