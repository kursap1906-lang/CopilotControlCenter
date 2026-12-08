import assert from 'node:assert/strict';
import test from 'node:test';
import { loadProjectAiContext } from './project-context.ts';

type Reader = Parameters<typeof loadProjectAiContext>[0];

test('project context lookup enforces owner and nondeleted project without falling back to other projects', async () => {
  let calls = 0;
  const reader: Reader = { project: { findFirst: async args => {
    calls++;
    assert.deepEqual(args.where, { id: 'foreign-project', userId: 'owner', deletedAt: null });
    return null;
  } } };
  await assert.rejects(loadProjectAiContext(reader, 'owner', 'foreign-project'), { code: 'PROJECT_NOT_FOUND' });
  assert.equal(calls, 1);
});

test('canonical project context keeps all task requirements and roadmaps without a recent-items sample', async () => {
  const reader: Reader = { project: { findFirst: async args => {
    assert.equal('take' in args.select.tasks, false);
    assert.equal('take' in args.select.teams, false);
    assert.deepEqual(args.select.aiAnalyses.where, { kind: 'PROJECT_BRIEF_SPECIFICATION', status: 'COMPLETED', teamId: null });
    return {
      id: 'owned-project', name: 'Synthetic Orchard', description: 'A project', brief: 'Keep forty-two trees',
      repository: 'synthetic/orchard', repositoryContext: 'Never discard the orchard',
      updatedAt: new Date('2026-01-01T00:00:00Z'),
      teams: [{ id: 'team', name: 'Team', description: '', roadmap: [{ id: 'stage', name: 'First stage' }] }],
      tasks: Array.from({ length: 60 }, (_, index) => ({
        id: `task-${index}`, title: `Task ${index}`, description: `Requirement ${index}`, status: 'TODO' as const,
        teamId: 'team', botId: null, milestoneId: null, acceptanceCriteria: ['Verify outcome'], fileScopes: [],
      })),
      aiAnalyses: [],
    };
  } } };
  const result = await loadProjectAiContext(reader, 'owner', 'owned-project');
  assert.equal(result.tasks.length, 60);
  assert.equal(result.tasks[0]!.description, 'Requirement 0');
  assert.equal(result.tasks[59]!.description, 'Requirement 59');
  assert.equal(result.brief, 'Keep forty-two trees');
});
