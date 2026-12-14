# CCC-P0-001: Platform-funded task-run provider blocker

## Status

Blocked pending verification of OpenRouter compatibility and authoritative,
per-call cost accounting. No runtime or production execution behavior has been
changed.

## Verified SDK surface

The worker pins `@github/copilot-sdk` to `1.0.26`; its package metadata pins
Copilot runtime `1.0.103`. The official
[BYOK guide](https://github.com/microsoft/copilot-sdk/blob/v1.0.26/docs/auth/byok.md)
documents OpenAI-compatible providers with an explicit model, `provider.type:
"openai"`, `baseUrl`, `apiKey`, and `wireApi: "responses"`. It also documents
`onListModels` as a way to avoid runtime model discovery. This is a supported
direction for separating model credentials from GitHub credentials.

The official
[session event reference](https://github.com/microsoft/copilot-sdk/blob/v1.0.26/docs/features/streaming-events.md)
defines `assistant.usage.cost` as a **model multiplier cost for billing**, not
the provider's monetary charge. It exposes token counts and `apiCallId`, but
does not establish that an OpenRouter generation lookup can reliably map that
identifier to a confirmed charge.

## Blocking acceptance criteria

1. OpenRouter's official API documentation and a live, tool-capable model
   request could not be reached from this environment. Therefore the
   SDK/OpenRouter Responses API and tool-call compatibility for any selected
   model has not been verified.
2. The SDK's documented usage event is not authoritative OpenRouter cost.
   Recording its `cost` as provider spend would misstate billing. Without
   confirmed cost, the platform cannot accurately account for provider spend
   or fail closed against a monthly spend cap.
3. No admin-managed credential/model/budget configuration is being enabled
   until these conditions can be tested end to end. In particular, existing
   GitHub Copilot quota discovery must not simply be removed before the
   replacement provider and budget gates are operational.

## Compatible alternative to validate

Keep the existing TaskRun worker, Docker sandbox, custom tool handlers,
repository credential flow, review workflow, and Source Workspace. Replace
only the Copilot SDK model/session loop with a small worker-owned OpenAI
Responses API tool loop targeting OpenRouter. Use the existing isolated
`createTaskRunTools` handlers for tool execution; never mount or pass the
platform provider key to the sandbox. The worker can then validate the exact
OpenRouter response shape, capture provider-reported model, tokens, and
monetary cost, and associate each call with `userId`, `projectId`, `botId`,
and `taskRunId`.

Before switching runtimes, verify with an OpenRouter-backed integration test
that the chosen model supports function tools through the Responses API and
that each successful call returns (or can be authoritatively reconciled to)
its actual cost. Then add encrypted administrator configuration, serialized
monthly budget reservation/preflight, idempotent usage persistence, invalid
credential and exhausted-budget tests, and a credential-separation test.
Keep the existing worker execution and proposal-review boundaries unchanged;
do not auto-deploy, push, or merge.

## Sources

- Installed package pin: `sdk-worker/package.json` and
  `sdk-worker/package-lock.json` (`@github/copilot-sdk` 1.0.26; runtime
  1.0.103).
- [Official SDK BYOK documentation, v1.0.26](https://github.com/microsoft/copilot-sdk/blob/v1.0.26/docs/auth/byok.md).
- [Official SDK usage-event documentation, v1.0.26](https://github.com/microsoft/copilot-sdk/blob/v1.0.26/docs/features/streaming-events.md).
