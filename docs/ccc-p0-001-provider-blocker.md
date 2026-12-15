# CCC-P0-001: Platform-funded task-run provider blocker

## Status

The central-provider path is implemented for the SDK task worker. The worker
uses the platform `OPENROUTER_API_KEY` through the officially supported SDK
BYOK `ProviderConfig`; linked GitHub OAuth is used only for repository access.
Copilot quota discovery is no longer an execution prerequisite. No paid live
request or production deployment was performed.

## Verified SDK surface

The worker pins `@github/copilot-sdk` to `1.0.26`; its package metadata pins
Copilot runtime `1.0.103`. The official
[BYOK guide](https://github.com/microsoft/copilot-sdk/blob/v1.0.26/docs/auth/byok.md)
documents the same singular `provider` API used here and states that custom
providers bypass Copilot API authentication. OpenRouter documents both
Chat Completions and tool calling. The worker pins a supported model and uses
`wireApi: "completions"` for OpenRouter's OpenAI-compatible endpoint.

The official
[session event reference](https://github.com/microsoft/copilot-sdk/blob/v1.0.26/docs/features/streaming-events.md)
defines `assistant.usage.cost` as a **model multiplier cost for billing**, not
the provider's monetary charge. The worker therefore does not report it as
USD. It persists the OpenRouter generation ID, then reads `total_cost` from
OpenRouter's authenticated [generation metadata endpoint](https://openrouter.ai/docs/api/api-reference/generations/get-request-&-usage-metadata-for-a-generation).
Amounts are rounded up to integer microdollars. Missing IDs, lookup errors, or
invalid metadata fail the execution and leave the usage row visibly unpriced
for reconciliation rather than silently recording zero.

## Remaining verification limits

1. No paid live SDK/OpenRouter tool-call test was run. Provider/model
   availability and tool support must still be confirmed in an authorized
   staging run with an approved spend limit.
2. Unit tests cover generation identity validation, accounting conversion,
   missing-key readiness, and credential separation. Disposable database tests
   and a real generation lookup remain unrun because the required integration
   database and approved live budget are unavailable.
3. This adds durable, provider-reported per-call cost, not an application-level
   monthly reservation or hard budget. Keep OpenRouter's key/account spending
   limits enabled until a separate serialized application budget is completed.

The existing Copilot SDK session loop, Docker sandbox, custom tool handlers,
repository credential flow, review workflow, and Source Workspace remain.
Only the model provider and usage accounting changed. The central OpenRouter
key is passed to the SDK session configuration on the trusted worker host; it
is not included in the Docker environment or tool results. The task worker
heartbeat is versioned so older instances cannot advertise readiness without
the required provider configuration.

## Sources

- Installed package pin: `sdk-worker/package.json` and
  `sdk-worker/package-lock.json` (`@github/copilot-sdk` 1.0.26; runtime
  1.0.103).
- [Official SDK BYOK documentation, v1.0.26](https://github.com/microsoft/copilot-sdk/blob/v1.0.26/docs/auth/byok.md).
- [Official SDK usage-event documentation, v1.0.26](https://github.com/microsoft/copilot-sdk/blob/v1.0.26/docs/features/streaming-events.md).
- [OpenRouter tool calling](https://openrouter.ai/docs/guides/features/tool-calling).
- [OpenRouter generation cost metadata](https://openrouter.ai/docs/api/api-reference/generations/get-request-&-usage-metadata-for-a-generation).
