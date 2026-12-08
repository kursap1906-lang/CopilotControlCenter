# Bot quality metrics

The Bot and Roles library reports three distinct signals; none is a human-style IQ score.

## Critical API knowledge test

`Wiedza` is now a stored, sampled API benchmark, not a percentage of available documents. Untested profiles show “brak testu API”; merely attaching all packages never produces 100%. Creation and editing test the complete configured role/HEAD/HAND combination using the inexpensive existing mini model, with no research tools and at most 700 input + 300 output tokens, including reasoning output. Provider input counting precedes the single generation request; oversized samples are reduced before generation. The test is text-only: reference images are retained for preview and SDK task use, not analyzed by this benchmark.

Within one request, the model proposes a representative task, simulates the configured bot's answer and critically grades correctness, grounding, safety and verification from 0–5. The bot library has no manual test button; tests run automatically when a bot is created or its role, skills, prompt, or documentation changes. The manual test API endpoint is admin-only. The server computes:

`knowledge = round(100 * sum(scores)/20 * min(scores)/5)`

A missing dimension produces 0; a weak dimension caps the result even when other grades are high. The answer, explanation, usage and date remain visible in details. This sampled, model-graded signal is not an independent certification or proof of real execution. Custom prompts and documents may exceed the tiny benchmark budget, so the benchmark cannot establish complete document understanding.

The existing versioned, source-backed package checks still validate official reference materials separately.

## Custom bots and publication

Only Pro and Business accounts may create bots/components. Each account may retain 10 custom roles, 10 HEAD skills, 10 HAND skills and 5 original custom bot templates; official templates and imported community snapshots do not consume that custom-template limit. A template selects 1–3 skills per slot. Component creation is nested inside the bot creator, grouped by catalog category; skills must name their compatible role and HAND skills must select prerequisite HEAD skills.

Each component accepts a main prompt of up to 8,000 characters, up to 50,000 documentation characters (paste or UTF-8 TXT/Markdown), and up to five PNG/JPEG/WebP references of 2 MiB each. The server checks limits, image signatures, ownership and compatibility. Components and bot versions are persisted; catalogs omit large image/document bodies and details fetch full materials on demand.

Creating or duplicating a custom template costs exactly 1,250 account tokens, including the API benchmark. A wallet/account lock serializes limit checks and spending; benchmark or persistence failure rolls back creation and its charge. UUID request keys prevent retries from double-charging and cannot authorize a different payload. Editing a role, skills, system prompt, or bot documentation automatically retests the configuration and costs 1,250 tokens per saved change; ordinary name/description edits do not. Edits withdraw publication. Imported and official templates are read-only. Existing templates are marked official by the migration.

Authors explicitly confirm publication of their prompts, documentation and graphics. The public catalog is paginated. Import creates an attributed, read-only snapshot available in normal team member selection; repeat imports do not create duplicates or charge a creation fee. Withdrawal hides the source from new imports without deleting earlier snapshots. Authors may withdraw publication after a subscription downgrade.

Official definitions are shared globally, without copying them into individual accounts. Only admins can create, edit, or delete official definitions; other users can select and use them. Users can delete only their own definitions and imported copies. `GET /api/bot-definitions` returns all non-deleted official definitions plus the authenticated account's own/imported templates; `GET /api/community-bots` returns published originals from all accounts. Both responses disable HTTP caching. The library fetches fresh data on entry and tab changes and polls every two seconds while the app is in the foreground, so additions, edits, publication, withdrawal and deletion appear on new and existing accounts without logging in again or manually refreshing. Local writes refresh immediately. Failed refreshes are shown explicitly; imported and already assigned instances remain snapshots.

The team page manages reusable bot groups only, and each template needs at least one executor. Assigning a template to a project creates its required OpenAI API leader, which cannot be removed. After assignment, the project's team section owns Road Map/tasks, execution, bot membership (`Boty i GitHub`) and reporting hierarchy (`Współpraca`). Team/project deletion and bot membership/configuration edits are blocked while work is active; stop the team's tasks first. Community imports are local snapshots: editing the published source does not change existing copies, and removing the last team/template reference cleans up that user's imported copy. These controls do not change instance IDs, task ownership or confirmation requirements.

For each distinct completed task using another user's imported bot, the platform credits the original author 50 account tokens. Own usage, failed/incomplete tasks and repeat processing/feedback of the same task earn nothing. The task-usage insert and wallet credit commit atomically. This is a platform grant, not a charge to the importing user. New instances preserve the template and prompt snapshot at assignment.

Validation: `npm run test:bots`; integration tests require a disposable PostgreSQL database named `bot_feature_test` on localhost through `BOT_TEST_DATABASE_URL`, migrated with `npm run db:migrate`.

## Practice

`Praktyka` counts distinct completed tasks. Counts are global across users whose profile has the same role, selected HEAD/HAND skills, and knowledge version. The profile aggregate stores no user names or task text; a separate SHA-256 task key prevents a completed task from being counted twice without retaining its raw task ID. The display is red for 0 uses, amber for 1–4, and green for 5 or more.

## Effectiveness and competency index

Task feedback is optional. When an owner confirms a completed roadmap stage, the review lists each task and its assigned bot. A thumbs-down requires a reason. The effectiveness estimate uses global thumbs-up/down totals with a small neutral prior to reduce volatility:

`effectiveness = round(100 * (positive + 2) / (positive + negative + 4))`

The competency index is shown after the first rating:

`index = round(0.30 * knowledge benchmark + 0.70 * effectiveness)`

The UI also shows the rating sample size. The index combines the sampled benchmark and user judgments, not an IQ score or an objective guarantee.

## Task-based competency checks

In addition to the creation benchmark, real completed tasks and their owner ratings remain empirical competency checks. Ratings do not trigger model calls or token charges. A practice check is marked due for a new profile/knowledge version, after 20 completed tasks since the last check, or after at least two negative ratings among the last five. The next task rating resolves a pending practice check, without replacing the stored API knowledge score.

## Feedback log handling

Negative feedback stores the reason and a snapshot of the task report, related bot messages, available task-run events, and execution events. Log values are redacted for common credentials, tokens, passwords, and authorization headers before persistence. Feedback and log snapshots expire after 12 months; a periodic server cleanup removes expired rows. Aggregate usage and rating counters remain so global metrics do not drop when raw feedback expires.

Stored feedback is not sent to an external model and is not automatically used for training. It is retained on this service for future, explicitly designed analysis.
