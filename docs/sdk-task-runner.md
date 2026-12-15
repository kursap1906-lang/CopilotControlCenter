# Local SDK task runner

Polish GitHub authentication and application setup:
[Konfiguracja Copilot SDK](copilot-sdk-konfiguracja.md).
Bots belong to a project/repository, never to a GitHub account. The project's
linked GitHub account authorizes both repository operations and SDK sessions.
The team leader stays on OpenAI.

The local runner executes `TaskRun` work in a disposable, offline Docker
container. The worker stores proposed file changes; it never pushes branches,
opens pull requests, or merges changes.
For uncoordinated runs, an owner must approve the result before the API publishes
it to a separate branch. For team-coordinated Source work, the trusted API
publishes a tested proposal only after validating its assigned file scope and
required report, then opens or recovers its pull request idempotently. The
leader still reviews the pull request, and the owner acceptance gate remains
required before stage completion. GitHub credentials stay in the trusted API
process, not the SDK session or sandbox.
Inference uses the platform's central OpenRouter key through the SDK's supported
BYOK provider. A project's GitHub account is used only for repository access;
it does not need a GitHub Copilot subscription or quota.

## Start the runner

Run this only on a dedicated, isolated worker host, not on the API host. The host
needs Node.js 24, the app dependencies, Docker, the pinned sandbox image from
`sdk-worker/src/isolation.ts`, database connectivity, and access to GitHub and
OpenRouter. It also needs outbound access to any assigned external
providers. The worker uses `sudo -n docker`; do not expose the Docker socket to
the API container or the sandbox.

1. Apply database migrations with `npm run db:migrate`.
2. Provide the same `DATABASE_URL`, `APP_ENCRYPTION_KEY`, and central
   `OPENROUTER_API_KEY` as the API. The worker decrypts the GitHub token
   associated with the task's project for repository operations only; no
   Copilot token or subscription is required. The model key is sent to the
   trusted SDK runtime, never to the Docker sandbox. It loads `app/.env` when
   present; existing process environment values take precedence. Keep the
   database connection private and encrypted across hosts.
3. Ensure the pinned image is already present on the worker host:

   ```sh
   sudo docker pull node:24-bookworm-slim@sha256:55fb5f5a527ea2c5c4a95f963e48ef90aa38c7b346054fdc8ee9957a2b55d205
   ```

4. Build the pinned runtime image on the worker host, then start the worker from `app/`:

   ```sh
   sudo docker build -f sdk-worker/Dockerfile.sandbox -t copilot-control-center-task-sandbox:runtime-v1 .
   npm ci
   npm --prefix sdk-worker ci
   SDK_TASK_EXECUTION_ENABLED=true npm --prefix sdk-worker run task-runner
   ```

5. Keep the API flag `false` until the worker reports a fresh
   `task-run:ready` heartbeat, then enable it on the API and restart it. The flag
   defaults to `false`; the API will not queue work unless the worker version
   and heartbeat are valid.

The worker claims up to `SDK_TASK_MAX_CONCURRENT_RUNS` tasks in parallel
(default `2`, maximum `8`). The limit is shared by the database claim path;
per-project/team/user/bot quotas and distinct heartbeat identities for multiple
worker processes are not yet implemented. It stops accepting work when the flag
is disabled and marks its heartbeat stale on shutdown. Monitor the process exit
status and runner heartbeat; task failures intentionally expose only generic
error codes.

## Prepared skill references

The worker reads the selected role and skill guides from
`src/workspace/skill-knowledge/` on the worker host and includes them with the
task instructions. Keep this directory from the same application revision as
the API; guide versions, source links, and SHA-256 checksums are validated
locally. Custom templates also include the user's role/skill prompt and
documentation snapshot. The initial context is bounded to 36 KiB to preserve
the runner's overall prompt limit. For assigned custom components only,
`bot_material_read` retrieves full documentation in chunks of up to 8,000
characters or one reference image as an SDK binary result. It shares the
existing tool-call budget and authorization checks and cannot access another
bot's materials, arbitrary URLs or host files.

New instances retain their assignment-time configuration, so editing the
source template does not rewrite a running instance's knowledge. Legacy
instances without a snapshot continue resolving their existing definition.
Bot creation/editing runs a separate capped, sampled API benchmark, not web
research. The full-material/image tool is available to the isolated SDK runner.

## Bot integrations

The runner registers bounded tools for Redis, S3-compatible storage, Figma,
Context7, GitHub MCP, Sentry, Cloudflare, Node.js, Python, Flutter, Blender,
FreeCAD, Inkscape, ImageMagick, FFmpeg, Playwright, Filesystem MCP, Security
Skills, and Docker isolation status. Local tools execute inside the offline
runtime image; arbitrary Docker daemon access is never exposed. The worker
advertises a local capability only after its runtime probe succeeds. Configure
and enable a provider in **Settings and integrations**, test it, then assign it
to a bot. External service secrets are decrypted only in the worker process and
are not passed to the SDK. Only explicitly assigned providers are exposed to a
bot session.

Playwright renders local HTML to a bounded screenshot; it does not run arbitrary
browser tests. Security Skills reports a limited set of source-pattern matches
and is not a full security audit. Flutter analysis and tests do not fetch
dependencies; the project must already include its package configuration.
