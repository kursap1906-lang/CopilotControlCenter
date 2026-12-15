import assert from 'node:assert/strict';
import test from 'node:test';
import { deriveParentTaskStatus } from './task-hierarchy.ts';

test('parent task status follows all required subtask states', () => {
  assert.equal(deriveParentTaskStatus(['TODO', 'TODO']), 'TODO');
  assert.equal(deriveParentTaskStatus(['TODO', 'IN_PROGRESS']), 'IN_PROGRESS');
  assert.equal(deriveParentTaskStatus(['IN_PROGRESS', 'BLOCKED']), 'BLOCKED');
  assert.equal(deriveParentTaskStatus(['COMPLETED', 'BLOCKED']), 'BLOCKED');
  assert.equal(deriveParentTaskStatus(['COMPLETED', 'IN_PROGRESS']), 'IN_PROGRESS');
  assert.equal(deriveParentTaskStatus(['COMPLETED', 'COMPLETED']), 'COMPLETED');
  assert.equal(deriveParentTaskStatus([]), 'TODO');
});
