# Copilot Control Center

Flutter UI prototyped in `copilot_control_center_ui` and mirrored in this app.

## Run

```bash
flutter pub get
flutter run -d chrome
```

Run on Android with `flutter run -d android` when an emulator or device is
connected. Building an APK is supported with `flutter build apk --release`.
iOS builds require macOS and Xcode.

## Default application and explicit demo

- `/` opens the authenticated, backend-connected `/workspace`. It validates the
  server session before displaying user data; signed-out users see login.
- Only `/demo` opens the local prototype described below. No demo data is
  injected into the live workspace. SDK task execution is still unavailable;
  switching the entry point does not enable an executor.

## Prototype limitations (`/demo` only)

- The UI uses local sample data and does not connect to the application backend,
  Copilot SDK, or GitHub APIs.
- Changes are kept only in memory and reset when the app restarts.
- GitHub settings links open the official GitHub website.
- Do not enter real tokens or secrets into the demonstration forms.

## Backend integration in progress

- The dashboard and calendar use the same server-calculated AI-credit forecast
  as **Koszty i kredyty** (`OBSERVED_USAGE`). Settled costs from complete UTC days
  within the latest 30 days are averaged from the first observed day, including
  idle time. Enabled schedules scale costs by historical/future availability
  using the currently saved team windows, IANA timezone, DST and date exceptions;
  calendar weekdays are Monday=0 through Sunday=6. Without a schedule, observed
  daily usage is projected instead of assuming continuous 24-hour work.
  Reported hours estimate active AI time, not scheduled team work. Teams never
  borrow other teams' rates; insufficient historical data remains unknown.
  Manual PDF/analysis calls have their own trend. The current incomplete day
  does not calibrate rates, and settled costs today are deducted from projected
  usage to avoid double counting. Refreshes within a UTC day do not change
  amounts unless costs or schedules change. The UI explains sample uncertainty
  and exclusion of unmetered GitHub/SDK charges. Refresh costs after saving a schedule.
  `npm run test:costs:forecast` covers the model independently of a database.
  **Koszty i kredyty** also shows earned bot tokens for today/current month,
  with a switchable daily/current-month and six-month chart in UTC. Only
  settled `BOT_USAGE_REWARD` ledger entries are counted, never subscriptions,
  topups or forecasts. Zero days are included; unavailable data is not zero.
  Rewards are already credited to the test wallet, not cash payouts.
  Aggregation tests: `npm run test:costs:earnings`.
  Cost history accepts paused and cancelled PDF jobs with their settled cost
  (including zero when stopped before submission); pending or uncertain jobs
  remain unconfirmed rather than displaying a fabricated zero.
  Run `npm run test:costs:integration` from the backend directory with
  `COSTS_TEST_DATABASE_URL` pointing to an isolated, migrated localhost database
  named `cost_estimate_test`; never point it at a deployment database.

- Only `/demo` opens the prototype. Do not wrap its sample
  workspace in authentication and treat its local actions as persisted data.
- `AuthenticatedWorkspaceGate` is the tested authentication boundary for the
  backend-connected workspace. It validates `/api/session` with the
  server before mounting private UI; a stored token alone is not proof of login.
- An expired session opens login and clears local credentials. A network/server
  failure shows an error with retry, without clearing valid credentials.
- Each authenticated workspace gets an independent Riverpod container. Logging
  out destroys user-specific provider state so another login cannot inherit it.
  Logout failures propagate to the caller and do not report successful logout.
- `/connect` mounts the gate and the real account-connections screen using the
  current app theme, without mounting any sample workspace. Users can register
  or log in, authorize GitHub in the same browser tab, refresh connections, and
  log out. `/auth/complete` exchanges the verified OAuth handoff and returns to
  `/connect`; the callback URI is captured before Flutter navigation starts.
  GoRouter owns these paths and preserves the callback query until exchange;
  web URLs use the path strategy, not manual history updates.
  These routes are a setup surface, not the completed workspace integration.
- `/workspace` is an authenticated, seed-free beta using the prototype's shared
  theme and shell. It connects persisted bot creation/editing, explicit
  templates, projects and shared briefs/context, generic file upload/download/
  deletion, and the main-account repository selector with pagination.
- **Community** uses server-backed data in the authenticated workspace; the
  standalone demo remains a local preview.
  The global chat stores messages on the server and refreshes the latest 100
  every 10 seconds. Administrators can remove messages and issue or lift
  temporary or permanent chat restrictions; moderation actions are audited.
  The top-right profile button opens the full profile page, where Community
  skills, interests, public HTTPS links, collaboration availability and
  contact preferences are saved separately from account settings. Community
  publications, statistics and earned badges come from the server. The
  workspace-wide private-message bubble remains the entry to direct messages.
  Apply the reviewed `20261109130000_community_chat_profiles` database
  migration before deploying these endpoints and UI. URLs posted in chat or
  the Community profile require a completed VirusTotal check.
  **Publishing a project** opens an in-page four-step wizard (not a dialog):
  1. choose an unpublished CCC project tile (the authenticated
  `/api/community/projects/published-ids` endpoint covers all own publications,
  not just the latest feed page); 2. compose the description on a
  free-form canvas (fonts incl. bundled OFL fonts Playfair Display, Oswald,
  JetBrains Mono and Pacifico, size, bold/italic/underline/strike, colour,
  highlight, alignment, inline links, images/GIFs/videos from disk or URL that
  are positioned and resized by drag and drop); 3. details — announcement vs.
  open source, listing type (advertisement, investor search, team search,
  beta testers, publisher search, showcase), toggles for repository (open
  source only), road map, bot collaboration history, AI team, progress stats,
  changelog, tech stack, documents (an investor search requires at least one
  document), external demo download and contact; 4. summary and publish.
  Navigation actions are grouped on the left; AI and messages bubbles sit
  at the middle of the right edge instead of covering the footer.
  Canvas move/resize handles are 44 logical pixels and stay inside their
  tiles for reliable hit testing. Drop a tile's center onto another tile to
  swap positions; resizing does not swap tiles. The preview button opens the
  same presentation renderer used after publication, without editor frames,
  grid, handles or inputs, and preserves the draft on close.
  Publications, uploaded media (max 7 MB; video max 30 MB, type-checked) and the project
  snapshot are stored by the backend (`/api/community/projects`,
  `/api/community/media`). With enforcement enabled, uploaded files are scanned
  locally with ClamAV before storage and when downloaded. Publication URLs are
  checked with VirusTotal (`VIRUSTOTAL_API_KEY` on the server): malicious,
  suspicious, unavailable, rate-limited or incomplete results block publishing.
  An administrator can disable enforcement after acknowledging the risk; such
  publications are marked unverified, not clean.
  During the publication request a modal shows indeterminate progress; the
  server does not currently expose a percentage or per-file progress.
  The free test API allows 4 requests/minute and 500/day and is not licensed
  for commercial use. Retry after the quota recovers: completed results are
  cached for 30 minutes and pending analyses resume without reuploading.
  External URL checks are reputation checks, not scans of every hosted download.
  Files are not sent to VirusTotal; URL checks do send URLs to that service.
  Images can be pasted from the
  clipboard, and desktop images/GIFs/videos can be dropped on the canvas.
  Direct videos have a player; YouTube/Vimeo use web embeds. The
  listing composer uses the older rich editor and media presentation, plus its
  category, skills, budget and work-mode tiles. Published listings, ratings,
  comments with attachments, bookmarks, downloads and follows are stored
  on the server. Unpublished drafts remain in memory. Private messages open in a separate
  responsive dialog. Member search, conversations, message history and
  read/unread state use the authenticated
  backend and are stored in the database; new messages are refreshed every
  30 seconds. Project and listing authors have profile views
  with bio, specialties, portfolio links and public projects; the signed-in
  user's profile uses the existing profile editor, which also links back to
  Community, and profiles show CCC/Community badges, collaboration availability
  and saved projects. Project and listing tiles open a details page with
  presentation and forum discussion tabs; project publications also have
  tabs for each enabled shared section, including empty states. Repository
  sections currently expose only the shared link, not a copy of the code;
  document links open externally rather than in an in-app reader. A workspace-wide
  messages bubble displays backend unread counts and opens the same conversation
  window from every workspace tab. Composer forms use selectable category/project tiles
  and include richer listing fields and attachments. Demo and repository
  URLs open as external HTTPS links. `/demo` uses local sample data only.
- The live bot library separates **Boty Oficjalne** and **Boty Społeczności**.
  **Dodaj bota** is shown only for Pro/Business. Role/HEAD/HAND creation uses
  nested category-based surveys, with prompts, UTF-8 documentation and bounded
  reference images. Own templates can be published explicitly; public templates
  can be imported into normal team selection. Cards use content-sized wrapping,
  not a fixed-height grid, so all six skills, metrics and actions remain visible
  with scaled text. Limits and the 1,250-token creation charge are enforced by
  the backend; its capped API knowledge test is included in creation.
  Focused widget validation:
  `flutter test test/workspace_roles_page_test.dart test/bot_catalog_test.dart`.
- Existing search inputs open a shared, responsive dialog with tiled detail
  fields, catalog suggestions, applied-filter chips, cancel and clear actions.
  Bot searches support name, role, category, any skill, HEAD/HAND skills,
  technology, description and author in both the library and team selectors.
  Numeric tiles accept inclusive from/to ranges for tested knowledge,
  effectiveness, competency index (0–100), usage count and rating count
  (nonnegative integers). Unknown/unassessed metrics do not match a range,
  including a lower bound of zero; a measured zero still matches. Invalid or
  reversed ranges are rejected in the dialog and API. Public metric searches
  scan text-matched summaries in batches using the authoritative metric
  calculator before paginating matches, including profiles with legacy IDs.
  Role and HEAD/HAND skill pickers, custom-element dependency pickers and
  admin availability lists expose their own detail searches. Search only
  narrows compatible choices; it never clears selected roles or skills.
  The AI teams list and project-team selector share filters for name,
  description, bot, role, skill, template/project source, working state and
  bot-count range. Counts refer to saved members (including the leader when
  present), or selected bot definitions for a template without instances.
  Local searches combine all supplied fields and words, ignoring case and
  Polish accents. Community bot searches use the same matching rules on the
  server **before pagination**, resetting to page one when criteria change.
  Other dialogs expose fields appropriate to projects, teams, repositories,
  PRs, tasks, accounts and demo integrations. PR filters apply to loaded pages
  in the selected repository/state; the dialog explicitly explains this scope.
  Search state is kept while the page is mounted, not saved to the account.
  Validation:
  `flutter test test/workspace_search_test.dart test/workspace_catalog_search_test.dart`.
  Backend search integration: set `BOT_TEST_DATABASE_URL` to an isolated,
  migrated localhost database named `bot_feature_test` and run
  `npx tsx --test src/workspace/bot-search.integration.test.ts` from the backend
  directory. Never run these tests against deployment databases.
- Team creation saves a reusable bot composition: name, description and up to
  19 selected bot definitions. It does not choose a repository or create task,
  documentation or Road Map data. The legacy `POST /api/teams` creation route
  remains disabled; templates use `POST /api/workspace/teams`.
  Bot selection tiles (including the project team editor) share the bot library's
  knowledge-test score, practice level/count, effectiveness and competency index.
  Missing knowledge-test results and ratings are explicitly marked as unavailable.
- Project creation assigns a team template, repository and work type
  (**Tworzenie aplikacji** or **Utrzymanie aplikacji**). The project owns its
  brief, files, documentation, Road Map, tasks and bot execution. Assigning a
  team creates its repository-bound bot instances and the required OpenAI leader.
- Team details show bot tiles and team-wide bot statistics only. Project details
  contain the Road Map, active tasks, bot execution controls, project charts and
  shared materials. Projects with existing teams keep their saved configuration.
  Pending stage decisions are available directly on project-list cards and in
  the project overview, using the dashboard's approval/change-request component,
  confirmation dialogs, backend evidence validation and refresh callback.
- **Utrzymanie** includes automation/reporting status, summary metrics and three
  charts: severity, handling status and incident type, plus status/critical filters.
  Charts count the fetched incidents (at most 100, ordered by priority), not the
  complete event history or application uptime; occurrence totals are separate.
  Empty and unavailable data are distinguished. Configuration, feature requests,
  attachments, owner-only publication and JSON export retain their existing flow.
- Project details include all project tasks, including legacy tasks without a
  team. Remote files stay metadata rather than being represented by empty local
  byte arrays. Partial uploads retain only unsent drafts; quotas include remote
  files. Deletion verifies the backend's HTTP 204 contract.
- Wizard file drafts survive switching steps and must be uploaded or removed
  before saving the team. Refresh failures explicitly retain cached data and
  open forms; errors do not fabricate a successful save.
- The team's **Dokumentacja** tab and the new-team wizard's **PDF** step have an
  optional **Generuj projekt z ankiety** action. Its four steps first offer
  three scope choices with approximate token-cost ranges and the current wallet
  balance, then collect project type and matching questions, core project
  details, and extended requirements, reference images and the whole-job token
  cap. The survey validates project type, target platforms, audience,
  objectives, an uncapped feature list, UX, languages,
  monetization, integrations, security, accessibility, performance, technology
  preferences, success measures, constraints, timing and budget; long-form
  answers accept substantially more detail. At the end, the user confirms the
  token quote for a fixed-template AI questionnaire tailored to the project,
  answers every question using a suggested or custom option, and can save the
  draft. Changing the project or survey requires new questions. The validated
  questions and answers become part of the specification context.
  Up to three PNG/JPEG references
  are stored with the project and included in the researched AI specification.
  When editing an existing project's full scope, the interface map supports up
  to ten screens and five marked controls per screen. Controls are placed in a
  zoomable full-screen editor by dragging a transparent, resizable rectangle;
  the compact tree branches in multiple directions and connects each control
  to its destination. AI-generated destinations use the control name and the
  preceding screenshot as context. Additional AI questions have their own final
  seventh step.
  The map precedes module selection; module suggestions use the structured map
  and survey without asking AI to regenerate the entire survey. Screen images
  themselves are not sent for module suggestions. Older drafts are migrated
  while retaining their map and selected modules. Drafts retain screen images,
  positions and parent links. The AI survey sends
  the same structured map and reference-image order; coordinates are normalized
  to a centered, aspect-preserving 360×220 image viewport; optional width and
  height describe the rectangle, while older point markers remain readable.
  An accepted one-prompt proposal retains its original description as context
  when the survey is saved or reopened; later survey answers take precedence.
  OpenAI runs a
  bounded web search and first presents a researched specification for explicit
  approval before generating the PDF. The three document modes contain 4, 12
  or 24 detailed systems and target approximately 12 or 50 pages, or at most
  200 pages; the generator never adds empty or repetitive pages to meet a target.
  Each system includes user flows,
  interface descriptions, components, implementation steps, risks and tests.
  The cited PDF includes the project's assumptions, decisions, four independent
  specialist reviews (project critique, consistency, user scenarios and
  technical audit), findings and unresolved risks. When the remaining approved
  budget permits, AI repairs and rechecks identified affected chapters; otherwise
  the report keeps them marked for review. Findings naming chapter IDs are
  routed to those chapters; ambiguous findings are retained. A user-set token budget caps
  the whole workflow, including specification, retries and resumed runs.
  During generation the selected scope is locked; the dialog shows timestamped
  progress logs and refreshes a PDF preview as chapters are checkpointed. It
  shows stage counts rather than an estimated overall percentage, since reviews
  and artwork can still be pending after all chapters are written.
  Durable checkpoints allow a failed run to resume without repeating completed
  research, chapters or images; active generation can be paused or cancelled at
  stage boundaries. The dialog shows live progress and the final page, reviewer,
  quality, token and cost reports. On success it replaces both the prior project
  description and brief; other team settings and existing attachments are unchanged.
  The PDF buttons switch between the full specification and four developer views:
  gameplay, architecture and repository structure, UI and accessibility, and
  QA/build/release. During generation these are partial previews from saved
  chapters and refresh as generation progresses; after completion they open separately saved,
  versioned PDFs which can be downloaded. Developer PDFs are snapshots from
  generation; the PDF editor edits the full specification, not those snapshots.
  Extended and complete modes build a section-by-section visual inventory before
  image generation; each inventoried building gets at least three multiview
  concepts, with each building variant requested separately. The inventory can exceed the initial illustration estimate, but
  every request remains bounded by the approved workflow budget. Inventory
  completeness still depends on the specification and model output.
- The generator opens its PDF editor directly after generation; **Otwórz
  edytor PDF** returns to the same generator for a saved brief. It previews the
  PDF with `pdfrx`. Select a text block to change its font family, size, bold,
  italic, underline, color, alignment or link, or insert another block below it.
  Formatting and links apply to the entire selected block. Images can be
  selected from a file or pasted from the clipboard (PNG or JPEG).
  Add text or images directly on a page; new elements appear
  immediately, can be selected, dragged, resized, edited or deleted, and support
  undo/redo before saving. Editing an existing document field refreshes a
  temporary PDF preview immediately; only **Zapisz PDF** creates a new saved
  version. If the generator remains open until completion, changes made in its
  live preview are transferred as unsaved changes and must be saved. For externally edited
  PDFs, native overlays and AI edits remain disabled to avoid silently replacing
  external edits.
  The AI chat can target a selected
  document field, added text, concept-art image, or added image; image edits
  replace only the selected image. Editor conversations use the same saved
  topics as the generator. Save pending manual PDF changes before sending an
  AI edit, so the refreshed document cannot discard them. A save from an
  outdated editor is rejected rather than overwriting a newer version. Older
  PDF versions remain as attachments.
  Text, web-search and image-generation charges share the account token wallet;
  image generation reserves an estimated $0.10 per 1024px low-quality image.
  The reservation is a conservative estimate; the provider's final price may
  vary. Neither
  generation nor editing runs automatically.
- The API emits structured progress logs for project-PDF jobs, including source
  loading and validation, OpenAI requests, research, concept-art generation or
  edits, PDF assembly, saving, completion, and failure. Logs include phase and
  operational metadata rather than project prompts or document text.
- Road Map has an explicit OpenAI confirmation dialog, persistent analysis
  history and asynchronous polling. The creator exposes it after explicitly
  saving the configuration without starting bots; finishing never duplicates
  that saved team. Analysis reads the saved project brief/context, current PDF
  versions, supported attachments, roles and existing tasks. One call generates
  and atomically saves functional stages and detailed bot tasks together.
  Research/documentation is always first; final tests depend on the entire plan
  and are always last. Research tasks create project documentation in the repo
  (sources, repository map, technology decisions and handoff); planning itself
  does not create files or start workers. Functional stages require at least three
  existing/new tasks across appropriate specialties. Missing specialists leave
  tasks unassigned with explicit capability warnings rather than fabricated
  assignments or rejecting the entire plan. It never starts bots or replaces
  execution history. A changed source rejects
  application but still accounts for known provider usage. Failed task planning
  can be retried only with explicit additional-cost consent.
- Existing-team analysis compares documents with current functional stages,
  task descriptions, completion states and prerequisite edges. It can reuse
  planned stages, place waiting legacy tasks into functional milestones such
  as Login or Client dashboard, and propose only missing work. Moves preserve
  task IDs/assignees and cannot rewrite execution history. An oversized TODO
  task can be narrowed to one function through an explicit `taskRefinements`
  proposal; the original content is audited, and remaining functions receive
  separate stages and small tasks in the same call. Stages, tasks, refinements
  and task moves save atomically. Legacy pending proposals are prominently labelled
  as awaiting approval; an already-covered project shows an explicit no-change
  result without a misleading approval action. Task lists follow prerequisites.
- The responsive AI planning dialog shows a three-step workflow and only the
  newest planning proposal with approval actions. Older results are read-only
  history, including after approval, so old warnings cannot reappear. Text
  feedback starts a new paid revision with the prior proposal as context.
  Saving immediately refreshes the diagram; completed task planning refreshes
  it again. Functional stages remain the main graph points; linked task cards
  appear beneath their stages and can be toggled off for a stage-only view.
- **Chat z AI** is a bottom-left floating assistant across live workspace tabs,
  with an automatic free welcome, an explicit team selector, persisted turns,
  text and project attachments. It replaces **Edytuj taski AI**. New stages
  include specialist tasks in the same generation; TODO refinements reuse IDs.
  Questions can return a conversational reply with no plan or project writes.
  Each sent message uses one paid generation after confirming its account-token quote;
  document analysis remains separate. Minimizing keeps the draft, uploads and
  polling alive. Confirming a lost response reuses its request key and uploaded
  file IDs; no automatic paid model repair or generation retry is performed.
  The panel is viewport-bounded and keyboard-aware on mobile.
- Unassigned tasks display incomplete-team warnings in the task pane and a
  warning icon in the graph. **Poproś lidera o przydział** explicitly requests a
  paid, stage-scoped OpenAI planning decision without starting execution. It
  preserves task scope and dependencies and retains capability-gap warnings
  for fallback assignments. Manual editing does not require inventing an assignee.
- Road Map opens at a readable scale rather than shrinking large plans.
  The diagram viewport is capped at 640 logical pixels (and fits narrow screens).
  Descriptions and advanced editing tools sit below it in an expandable section,
  keeping the diagram higher on the page. Mouse-wheel scrolling moves horizontally
  inside the diagram without zooming or scrolling the page behind it. Zoom uses
  explicit buttons or pinch gestures. Clicking stages/tasks preserves the view;
  only the explicit stage-navigation list recenters on the chosen stage.
  Stages and task groups flow from left to right on desktop and mobile, with tasks
  below their stage and redundant transitive edges omitted visually.
  Generated and arranged stages use automatic positions (null in the API), so
  even long plans do not overlap at the stored-position coordinate limit.
  Explicit desktop node positions remain editable when task groups are hidden.
  All underlying dependencies remain saved. On narrow screens
  one-finger panning and pinch zoom navigate the diagram. Explicit full-plan
  overview, readable-view reset, zoom buttons, arrange controls and a stage
  selector remain available. Order links and dependency arrows connect stages.
  Stages can be
  merged, split, reordered, edited or deleted with confirmation. Task moves
  accompanying merges/splits save atomically; approved stages and tasks with
  execution history remain protected. Team-task status cannot be set by users;
  project-only tasks retain their previous status controls.
- The backend must explicitly enable OpenAI. AI actions reserve account tokens,
  replacing user-configurable per-action USD limits. Unknown charges
  retain their reservation; neither the server nor the UI retries paid calls
  automatically. Lost POST responses reuse the same request UUID. Closing the
  dialog stops polling, not the persistent server job. Costs shown are token
  price estimates, not invented billing balances.
  Tests: `flutter test test/workspace_analysis_test.dart`.
- **Koszty i kredyty** loads owned OpenAI accounting and real per-account
  GitHub quota metadata. Unknown provider data is not rendered as zero or
  invented USD. Quota refresh is an asynchronous read-only job without a
  conversation or inference. Polling stops when the page is disposed.
  Token balance and each AI action cost are rounded upward to whole application
  tokens; one token corresponds to USD 0.001 of API cost (not one model token).
  Account identity, available tokens and subscription actions live in the
  persistent account panel at the bottom of the navigation drawer.
  Every manual AI action gets a server-counted quote, estimated cost, maximum
  reservation and available balance before confirmation. Cancelling leaves
  projects and balances untouched; actual usage settles the reservation.
  Staged planning authorizes follow-up batches; team-start confirmation
  explains automatic leader charges. GitHub credits remain separate.
  Subscription choices and topups are currently test-only grants with no payment.
  Starter/Pro/Business grant 1000/10000/50000 tokens per UTC month; topups grant
  1000/5000/20000. Switching plans grants only the current month's difference
  up to the highest selected allowance. Unused tokens carry over; missed months
  are not backfilled. The UI clearly labels that no money is collected.
  Tests: `flutter test test/tokens_test.dart test/workspace_costs_test.dart`.
- SDK extra-spend policy is persisted in exact USD cents with optimistic
  version checking. Conflicts and failed refreshes retain unsaved edits.
  The policy does not change GitHub billing settings; runtime enforcement is
  still pending with the disabled executor. Native SDK Auto and each bot's
  selected GitHub subscription are separate from OpenAI analysis billing.
  Tests: `flutter test test/workspace_costs_test.dart`.
- SDK execution, AI repository scanning, and persistence for prototype-only
  features remain pending.
- Authentication regression tests: `flutter test test/authenticated_workspace_test.dart`.
- Setup and callback regressions: `flutter test test/backend_setup_test.dart`.
- `workspace_data.dart` validates the new shared-project/role-definition API
  without sample-data or empty-list fallbacks. File upload/download methods
  preserve binary bytes and use the existing authenticated Dio transport.
  These adapters are mounted in the private beta, not in the prototype. Tests:
  `flutter test test/workspace_data_test.dart test/workspace_file_api_test.dart`.
- Beta UI regressions:
  `flutter test test/live_workspace_roles_test.dart test/live_workspace_projects_test.dart test/live_workspace_teams_test.dart`.
- The beta calendar reuses the prototype's weekly editor, but loads schedules
  for actual team-instance IDs and persists explicit IANA timezones and ISO
  weekdays 1-7. The week overview displays saved values, not failed edits.
  Successful API saves validate the returned owner and complete schedule.
  Scheduling SDK start/stop is still unavailable and is explicitly labelled.
  Regression tests: `flutter test test/workspace_schedule_test.dart`.

## Calendar and review feedback

- **Kalendarz** configures one weekly schedule per bot: weekdays, start/end time
  in the browser's local time, and an enabled switch. Save changes to update
  the week overview. End time must be later than start time on the same day;
  overnight windows are not supported.
- Schedules are illustrative only: they do not start or stop bots.
- **Do poprawek** requires written instructions before rejecting a stage.
  Instructions are shown with the stage on the dashboard and team detail.
  Cancelling leaves the stage awaiting approval.
- Schedules and feedback survive navigation but reset on page refresh.

## Team briefs, files, and task assignments

- Attach PDF documents, images, and other files to revision feedback, bot
  messages, or the team's **Dokumentacja** tab. Files are held as bytes locally, not
  uploaded. Limits: 10 MB per file and 30 MB per attachment collection.
- Messages may contain files without text; revision feedback still requires
  written instructions. Attachments may be removed before submission.
- **Projekt** selects a main demonstration GitHub account and a sample
  repository. **GitHub** selects a demonstration account for each selected bot.
  Neither list is fetched from GitHub or represents verified OAuth connections.
- **Dokumentacja** holds the full brief and supporting files, without an analysis button.
  **Zadanie** contains editable tasks with bot assignments. Removing a bot
  requires reassigning its tasks before saving.
- **Analizuj dokument przez AI** is located only in **Zadanie** and explains
  that AI is not configured. It does not send files or fabricate generated tasks.
- Editing a team restores its saved brief, attachments, accounts, and tasks;
  all of this remains in memory and resets on refresh.

## Team workspace and custom bots

- **Projekty** opens a full-screen, tabbed project creator for basic settings,
  reusable AI-team templates, Road Map, documentation, and a final summary.
  Road Map and questionnaire documentation are prepared against a hidden draft;
  only **Utwórz projekt** in the summary publishes it to the project list.
  The first available AI-team template is selected by default: its project
  instance owns the generated Road Map, and the questionnaire PDF is
  automatically uploaded to that team's documents.
  Any owned team can be selected as the source, including a team assigned to
  another project; its bot composition is copied without changing the source.
  The Road Map diagram can be edited manually, and the documentation step
  includes an editable main prompt and project attachments alongside its
  existing AI generators.
  In project details, **Dodaj zespół** opens searchable AI-team cards and
  copies the selected team into the project instead of asking the user to
  assemble a new team from individual bots.
  Cancelling hides the draft and its project-specific team instance. Choosing
  a team template preserves the original for other projects.
- Project cards and summaries count both uploaded PDFs and general project-file
  attachments as delivered documents. AI generation uses the existing project
  analysis and questionnaire flows. `./Restart` analyzes the project creator
  and runs its widget tests before building the staging release.
- **Boty i role → Dodaj własnego bota** creates a local bot with a unique name,
  role, description, sample account, and sample plan. Custom bots are available
  in team creation, assignments, collaboration graphs, costs, and the calendar.
- **Projekty i PDF** opens read-only task details, materials, progress, and the
  team's task list. Editing materials is an explicit action, not the default
  project click.
- Tasks and execution controls belong to project details, not the team-template
  view. Team templates remain available in **Zespoły AI** for project assignment.
- Team creation is available only in **Zespoły AI**, not every page header.
  **Ustawienia** remains the last navigation item.
- **Wyloguj** calls the existing logout API and clears stored credentials only
  after server confirmation (an already expired session is also accepted).
  Network or server errors are shown without reporting success. The signed-out
  screen can reopen a fresh public demonstration; the demo is not an
  authenticated workspace and refreshing it still opens the public demo.

## Bot task planning and repository context

- The team's **Zadanie** wizard step groups tasks by bot using selector buttons
  with counts. Each task has an assignee, status, and priority (Niski, Normalny,
  Wysoki, Pilny). Priorities survive team edits and are visible in team/project
  task lists. Tasks whose bot was removed appear under **Taski bez bota** and
  must be reassigned or removed before the team can be saved.
- **Profil projektu**, within a team's overview, contains its repository and
  a manually editable context brief. **Skanuj repozytorium z AI** only explains
  the missing GitHub/AI configuration: no scan or automatic analysis is run.
- **Przekaż kontekst botom** lets the user choose team members and copies the
  repository, manual context, task brief, each bot's assigned tasks (including
  status and priority), and supporting files to their local
  demo chats. It does not contact the bots or SDK. Cancelling changes nothing.
  Empty context cannot be shared. All context and chat data resets on refresh.
