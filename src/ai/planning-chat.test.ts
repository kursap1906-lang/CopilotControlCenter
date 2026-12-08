import assert from 'node:assert/strict';
import test from 'node:test';
import { z } from 'zod';
import { buildAnalysisRequest } from './openai.ts';
import { enablePlanningChat, planningChatSchema } from './planning-chat.ts';

test('planning chat supports a reply without a plan and validates edits with the original schema', () => {
  const schema = planningChatSchema(z.object({ summary: z.string(), tasks: z.array(z.string()).min(1) }).strict());
  assert.deepEqual(schema.parse({ reply: 'W czym pomóc?', plan: null }), { reply: 'W czym pomóc?', plan: null });
  assert.equal(schema.safeParse({ reply: '', plan: null }).success, false);
  assert.equal(schema.safeParse({ reply: 'Zmieniam.', plan: { summary: 'Plan', tasks: [] } }).success, false);
  assert.equal(schema.safeParse({ reply: 'Zmieniam.', plan: { summary: 'Plan', tasks: ['API'] } }).success, true);
});

test('chat wrapper preserves shared task references and instructs the model not to edit for questions', () => {
  const task = { type: 'string' };
  const plan = {
    type: 'object', additionalProperties: false, required: ['tasks'],
    $defs: { task },
    properties: { tasks: { type: 'array', items: { $ref: '#/$defs/task' } } },
  };
  const request = buildAnalysisRequest({
    name: 'team_plan', instructions: 'Keep existing scopes.', input: [{ type: 'input_text', text: 'Context' }], schema: plan,
  });
  enablePlanningChat(request);
  assert.equal(request.text.format.name, 'team_planning_chat');
  assert.deepEqual(request.text.format.schema.$defs, { task });
  assert.deepEqual(request.text.format.schema.properties, {
    reply: { type: 'string', minLength: 1, maxLength: 4000 },
    plan: { anyOf: [
      { type: 'object', additionalProperties: false, required: ['tasks'], properties: plan.properties },
      { type: 'null' },
    ] },
  });
  assert.ok(request.instructions.includes('plan=null'));
  assert.ok(request.instructions.includes('Keep existing scopes.'));
  assert.ok(request.instructions.includes('między 1 a 2'));
  assert.ok(request.instructions.includes('existingTaskId'));
  assert.ok(request.instructions.includes('unikalne key'));
  assert.deepEqual(request.input[0]!.content, [{ type: 'input_text', text: 'Context' }]);
});
