import assert from 'node:assert/strict';
import test from 'node:test';
import {
  answerWorkspaceQuestion, findWorkspaceAssistantFaqAnswer, workspaceAssistantMaximumGenerationCostMicros,
  workspaceAssistantRequest,
} from './workspace-assistant.ts';
import { actionCostLimitMicros } from './budget.ts';
import { analysisModel, maximumPolicyOutputTokens } from './openai.ts';
import { advancedAnalysisModel } from './models.ts';

const response = (answer: unknown) => ({
  id: 'resp_assistant_fixture',
  model: analysisModel,
  status: 'completed',
  usage: {
    input_tokens: 1000,
    output_tokens: 100,
    input_tokens_details: { cached_tokens: 0 },
  },
  output: [{
    type: 'message',
    role: 'assistant',
    status: 'completed',
    content: [{ type: 'output_text', text: JSON.stringify(answer) }],
  }],
});

test('workspace FAQ answers common Polish application questions without treating edits as FAQ', () => {
  assert.match(
    findWorkspaceAssistantFaqAnswer('Do czego służy ta aplikacja?') ?? '',
    /pomaga zarządzać projektami/,
  );
  assert.match(
    findWorkspaceAssistantFaqAnswer('Jak działa ta aplikacja?') ?? '',
    /śledzić ich realizację/,
  );
  assert.match(
    findWorkspaceAssistantFaqAnswer('Co to za aplikacja?') ?? '',
    /bezpłatnie/,
  );
  assert.match(findWorkspaceAssistantFaqAnswer('Jak mogę dodać bota do zespołu?') ?? '', /Boty dodasz/);
  assert.match(findWorkspaceAssistantFaqAnswer('Jak utworzyć nowy projekt?') ?? '', /Kreator/);
  assert.equal(findWorkspaceAssistantFaqAnswer('Dodaj nowy etap Road Mapy'), null);
  assert.equal(
    findWorkspaceAssistantFaqAnswer(
      'Do czego służy ta aplikacja? Dodaj nowy etap Road Mapy.',
    ),
    null,
  );
  assert.equal(findWorkspaceAssistantFaqAnswer('Jaka jest pogoda?'), null);
});

test('workspace assistant keeps its model request bounded and makes no tools available', () => {
  const request = workspaceAssistantRequest('Jak działa Road Map w aplikacji?');
  assert.equal(request.inputTokenLimit, 32768);
  assert.equal(request.outputTokenLimit, 2048);
  assert.deepEqual(request.reasoning, { effort: 'low' });
  assert.equal(request.tools, undefined);
  const withHistory = workspaceAssistantRequest('A jak to zrobić?', [{
    question: 'Jak utworzyć projekt?',
    answer: 'Otwórz sekcję Projekty.',
  }]);
  assert.equal(withHistory.input[0]!.content.length, 2);
  const historyInput = withHistory.input[0]!.content[1]!;
  assert.equal(historyInput.type, 'input_text');
  if (historyInput.type === 'input_text') {
    assert.match(historyInput.text, /Poprzednie wiadomości rozmowy/);
  }
  assert.ok(workspaceAssistantMaximumGenerationCostMicros(32768) > 6_000);
  assert.ok(actionCostLimitMicros(null, {
    kind: 'TEAM_TASKS', inputContext: { chatMode: true },
  }) > 50_000);
  assert.ok(maximumPolicyOutputTokens > request.outputTokenLimit!);
});

test('workspace assistant preflights input, reports bounded usage and identifies paid changes without applying them', async () => {
  const calls: string[] = [];
  let recordedCost = 0;
  const result = await answerWorkspaceQuestion({
    message: 'Dodaj nowy etap do Road Mapy',
    key: 'fixture-key',
    onUsage: cost => { recordedCost = cost; },
    fetcher: async url => {
      calls.push(String(url));
      return String(url).endsWith('/input_tokens')
        ? Response.json({ object: 'response.input_tokens', input_tokens: 1000 })
        : Response.json(response({
          relatedToApp: true,
          answer: 'To żądanie wymaga płatnej zmiany Road Mapy.',
          actionRequired: true,
          actionKind: 'roadmap',
        }));
    },
  });

  assert.deepEqual(calls, [
    'https://api.openai.com/v1/responses/input_tokens',
    'https://api.openai.com/v1/responses',
  ]);
  assert.deepEqual(result.answer, {
    relatedToApp: true,
    answer: 'To żądanie wymaga płatnej zmiany Road Mapy.',
    actionRequired: true,
    actionKind: 'roadmap',
  });
  assert.equal(recordedCost, result.costMicros);
  assert.ok(result.costMicros <= 6_000);
});

test('project assistant retains canonical decisions and routes large project context to a stronger model', () => {
  const context = { id: 'owned-project', brief: 'Full project decisions. '.repeat(4000), tasks: [{ id: 'task-42' }] };
  const request = workspaceAssistantRequest('Co ustalilismy w projekcie?', [], context);
  assert.equal(request.model, advancedAnalysisModel);
  assert.equal(request.inputTokenLimit, 272_000);
  assert.ok(request.input[0]!.content.some(part =>
    part.type === 'input_text' && part.text === JSON.stringify({ projectContext: context })));
});

test('workspace assistant rejects unrelated questions with a fixed application-only response', async () => {
  const result = await answerWorkspaceQuestion({
    message: 'Napisz mi wiersz o górach',
    key: 'fixture-key',
    fetcher: async url => String(url).endsWith('/input_tokens')
      ? Response.json({ object: 'response.input_tokens', input_tokens: 1000 })
      : Response.json(response({
        relatedToApp: false,
        answer: 'Nie będę odpowiadał na to pytanie.',
        actionRequired: false,
        actionKind: 'none',
      })),
  });
  assert.deepEqual(result.answer, {
    relatedToApp: false,
    answer: 'Mogę pomagać wyłącznie w obsłudze Copilot Control Center.',
    actionRequired: false,
    actionKind: 'none',
  });
});

test('workspace assistant refuses to generate when preflight input exceeds the budget', async () => {
  let generated = false;
  await assert.rejects(answerWorkspaceQuestion({
    message: 'Pytanie o aplikację',
    key: 'fixture-key',
    fetcher: async url => {
      if (String(url).endsWith('/input_tokens')) {
        return Response.json({ object: 'response.input_tokens', input_tokens: 32769 });
      }
      generated = true;
      return Response.json(response({
        relatedToApp: true, answer: 'Nie powinno się wygenerować.',
        actionRequired: false, actionKind: 'none',
      }));
    },
  }));
  assert.equal(generated, false);
});
