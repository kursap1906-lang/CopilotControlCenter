#!/usr/bin/env python3
"""Local-only application lifecycle; never contacts a migration source host."""

import argparse
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import traceback
import urllib.error
import urllib.request
from urllib.parse import urlsplit, urlunsplit

BASE = Path("/srv/copilotcontrolcenter")
APP = BASE / "app"
OPS = BASE / "operations"
BACKUPS = BASE / "backups" / "releases"
DB = "ccc-staging-database-1"
DEFAULT_API = "ccc-staging-api-1"
DEFAULT_UPSTREAM = "control-center-staging-api:3000"
API = DEFAULT_API
WORKER = "ccc-staging-sdk-metadata-1"
TASK_RUNNER_SERVICE = "ccc-staging-sdk-task-runner.service"
TASK_RUNNER_UNIT = Path("/etc/systemd/system") / TASK_RUNNER_SERVICE
EDITOR = "ccc-staging-editor-editor-1"
PROXY = "ccc-proxy-caddy-1"
WRITERS = [API, WORKER, EDITOR]
SERVICES = [DB, API, WORKER, EDITOR, PROXY]
PUBLIC = "https://staging.copilotcontrolcenter.com"
EDITOR_PUBLIC = "https://editor.staging.copilotcontrolcenter.com"
NODE_BIN = Path("/home/ubuntu/.local/lib/nodejs/node-v24.22.0-linux-x64/bin")
FLUTTER_BIN = Path("/home/ubuntu/.local/flutter/bin")
WEB_RESOURCES = ("flutter_bootstrap.js", "main.dart.js", "assets/FontManifest.json")
ENVIRONMENT = "staging"
ENV_FILE = APP / ".env.staging"


def configure_target(environment):
    global APP, OPS, BACKUPS, DB, DEFAULT_API, DEFAULT_UPSTREAM, WORKER
    global TASK_RUNNER_SERVICE, TASK_RUNNER_UNIT, PUBLIC, ENVIRONMENT, ENV_FILE
    ENVIRONMENT = environment
    if environment == "production":
        APP = BASE / "production"
        OPS = BASE / "operations/production"
        BACKUPS = BASE / "backups/releases/production"
        DB = "ccc-production-database-1"
        DEFAULT_API = "ccc-production-api-1"
        DEFAULT_UPSTREAM = "control-center-production-api:3000"
        WORKER = "ccc-production-sdk-metadata-1"
        TASK_RUNNER_SERVICE = "ccc-production-sdk-task-runner.service"
        TASK_RUNNER_UNIT = Path("/etc/systemd/system") / TASK_RUNNER_SERVICE
        PUBLIC = "https://app.copilotcontrolcenter.com"
        ENV_FILE = BASE / "app/.env.production"
        OPS.mkdir(parents=True, exist_ok=True, mode=0o700)
        BACKUPS.mkdir(parents=True, exist_ok=True, mode=0o700)

# Only these migrations have been reviewed for this restored release.
APPROVED_MIGRATIONS = {
    "20261027093000_roadmap_graph_tasks":
        "1546d85c03da4072b3a4ab9af79328aff076524c0cd3ef9f536e97cdc8810a8b",
    "20261027100000_openai_runtime_messages":
        "c5d5b50aef9dd3b80b1dbcdc77510b9d803841ea39146d46b897f155605c4703",
    "20261028090000_ai_complete_plan_tokens":
        "c5288aa348cf486a3cd239b57807d42c40a5427d74522ad781b46f022d6d113e",
    "20261028110000_project_brief_generation":
        "1a1de0c67ddd3ce033313a75dcb6c88101ae9b1c11c7884725d24f8273533842",
    "20261028170000_openai_per_action_limits":
        "56b2157be22c5acb2aaa844b2a359c7794042dd25c02c2d09edf47ef38205fdd",
    "20261029000000_notification_adapters":
        "06077ae493d7bc5a09a267caca4dc4cead9f66b72450fd948e729de25fbd5472",
    "20261029020000_sdk_task_runner":
        "48ed05294fb2f290801559155d68207c024273a41111b228489519a368af256a",
    "20261029070000_account_tokens":
        "74402801e1d14115d6796dedd59fb4c5bfda8adca8cb029651bc188cf6300dc8",
    "20261029180000_team_leader_display_name":
        "282e5788f1db592ecaa91ede599d00523a1a16140ea0ae1e2d84061a569a0f63",
    "20261029190000_notification_center":
        "3057ffcd5817959aef4cb72f44e811746817e7cc8bd949378e20caf898478e89",
    "20261029190000_project_brief_checkpoints":
        "715ae1891112423dc48736c70cc6b5b38e7deadab9a4f438fdba1a17e4e13968",
    "20261029200000_project_brief_workflow_controls":
        "b26c0bc3ae81deab3d678841eba7464a24bd4d669e9b8be82fba1a75a35022b0",
    "20261029220000_cost_estimate":
        "50f58609c5b0a0d3ce6d49b5a9c165aa47cdc84704eae868f4e2823a6433f92a",
    "20261030000000_work_schedule_team_ids":
        "94c24dd2b51c07bb5fbcc78acc3a5e4e28998158c7e8687b3fd9cca7c7ed6fe5",
    "20261030010000_team_specific_work_schedules":
        "9afb254edc4ce672718e72e060c203919c876cdf005f66c9053d0abde90f5dfa",
    "20261030020000_bot_template_configuration":
        "0386c2a24475acb860219ddeb9d46804cce38176dd79a1d98fc9476584b7733e",
    "20261030100000_project_research_sources":
        "819bdb80b012f1c61a27f2bd028ad5c840c764f271ae78de03dbe86358a4c95b",
    "20261030200000_bot_quality_feedback":
        "f89d2e49a048225d62decc93999cf33e531affa2f76597f3cba2f71dc0c48288",
    "20261031100000_user_profiles":
        "91e4a98e198fd67ba038d03dfb174da5edd34c026c9881c9b387517c56b0a1bb",
    "20261101110000_community_bots":
        "ac490df169b7e0f1044bdfb332da0b26bc6c1b845bd4ccf5c5b79df67844b2e2",
    "20261101130000_workspace_automation":
        "18a8a7dceb4a54fac8cd7ebf1f04cf1bc3cb89271d93eb55119bb654c987571f",
    "20261101150000_account_roles_and_soft_deletes":
        "95675b307bd6cabbe08e870d52955ee1f64e1782f5b08310b709160bdd91ae27",
    "20261102150000_admin_account_controls":
        "ec3c231cea8f51b233a28a84655c221ebe9cc87b2050a4f9f06a66dc198f084f",
    "20261102160000_bot_project_sdk":
        "2ed30e407664b4281dceca01ba3ee41fe5dcd86b94b8b9168568d4aadb293745",
    "20261102170000_bot_catalog_availability":
        "5ca268d6b909b193589d9c9e5bce4e1ac69ff0a230ddb30ea0b914c13fd375a9",
    "20261102170000_team_templates_project_types":
        "f42afd664f3bcc2071e36ec51c66b4f6abbeedcd7648dc4c4e6a61f50dad2302",
    "20261103070000_document_team":
        "d7b56eeea852dfb59b8ab46617d99a77ecebb2e7a698baa24afbf50ae103a7bb",
    "20261103100000_project_drafts":
        "c55686b69b5a8d8f7e4d5e6c9f00226f66b39308f9b289363560e26844f02cc7",
    "20261104120000_community_messages":
        "72f5007e46d8dd4cb7ea74a5c735ac4805c4df804fcd9aa2e01889330473e7ca",
    "20261105090000_community_project_publications":
        "b1c1404f552ed3957564d8942ac8da7966c62bfc7bb8fba25289b5cc4a8a1974",
    "20261105120000_community_social_data":
        "3e831781ddb92bc01726f865943d7ed3276cb2bc8d6ba54b096fe33e6850f9c1",
    "20261109120000_project_brief_reference_images":
        "a4f38f65077d61cc825cfb9d669f25c98c8002343e4087397b9812492130b81a",
    "20261109130000_project_brief_survey_state":
        "b87742e201c0cf105ff0f590a21db494b3c583fac1c0416cf39d2e17712b89fd",
    "20261109130000_community_chat_profiles":
        "6bd5ed23a420a03c38bca9c57d7f33f7f7bc47963a6bdcaf2031b3c846e29637",
    "20261109150000_application_control":
        "d4ac3de1b462a03e32071de205336df0149b182bfcf214d1f06a389f239da8d8",
    "20261109183000_antivirus_settings":
        "3ab8efd85d8905b94cde005fcfe06c879dd63fc569abbeee12ed932228c9d154",
    "20261109192000_admin_activity_logs":
        "937a553f001485f245ace4c7b9cd4cebf59d99feef1abe3f2fa87d0a853aedee",
    "20261110150000_community_listing_details":
        "beb47da3891f12b2d071179799285711bea9dc7c45aab499df87ab04b42cb411",
    "20261110153000_community_listing_specialty":
        "3e60d4e79688973a0570fc96a5235076065025a16c6ff6d9195dde0264d67b51",
    "20261110220000_remove_legacy_analysis_reservation_cap":
        "e6c332862d4e78176b012deaaa6b3662d65f332fb6cc0e149cf2b350e0d43bd5",
    "20261111070000_project_brief_queued_edits":
        "cacb409691a9806056d632ac04f48aaaca2aae382c9e7b36e6c90fa4c8111b98",
    "20261112090000_project_brief_token_pool":
        "79462f04367e1cfcc0e7d21c3d5c4f19099737a86e063b95f5cfc2f3ab6219fa",
    "20261112121500_generated_workspace_file_size":
        "3be3ea1919e8f39f71a964cf0cb19506dd2dc7cfb5aa99469007aa100705df34",
    "20261123190000_project_brief_background_settings":
        "dba92868b3f97434ddae9636b561febda30505aaa5e259e527e26f55dbd019c5",
    "20261124120000_project_brief_approval":
        "f4411ccd4342e46a88aaa918c30c842ef69b4c7f4e8024f7024ba006b683b390",
    "20261207170000_source_workspace":
        "4cb5576bc6c859c9b994cff1899a5261cae08a5aecbc16666b5a9349dd1979ce",
    "20261207180000_task_ports":
        "0343a47fd2bdb7745eb5d07893dd2a12dfbd3cce8de7fcc3277d2964a729579f",
    "20261207190000_source_task_graph":
        "a389ec7027de29c25e9f875585c0209734c3c93116bf6adfba77da401399fa05",
    "20261208110000_source_canvas_comments":
        "4f1e53cf9a9699ad8f9a971d3a02b710754e576b53d6f4fb3b3b3e934353d29c",
    "20261208123000_source_bot_usage":
        "9ab2db2a1066caa1856947a59d14b473fd8beb65c3e325bd6b8622b51a438ecc",
}


def run(args, *, capture=False, input=None, env=None, user=False, cwd=None):
    if user:
        args = ["sudo", "-u", "ubuntu", "--", "env",
                f"PATH={FLUTTER_BIN}:{NODE_BIN}:/usr/local/bin:/usr/bin:/bin",
                "HOME=/home/ubuntu", *map(str, args)]
    options = {
        "cwd": cwd or APP,
        "check": True,
        "stdout": subprocess.PIPE if capture else None,
        "env": env,
    }
    if input is None:
        options["stdin"] = subprocess.DEVNULL
    else:
        options["input"] = input
    return subprocess.run(list(map(str, args)), **options)


def inspect(names=None):
    return json.loads(run(["docker", "inspect", *(SERVICES if names is None else names)],
                         capture=True).stdout)


def release_state():
    path = OPS / "current-release.json"
    return json.loads(path.read_text()) if path.exists() else {}


def select_api(name):
    global API, WRITERS, SERVICES
    API = name
    WRITERS = [API, WORKER, *([EDITOR] if ENVIRONMENT == "staging" else [])]
    SERVICES = [DB, *WRITERS, PROXY]


def all_writers():
    names = list(dict.fromkeys([*WRITERS, *release_state().get("retiredApis", [])]))
    if ENVIRONMENT == "staging":
        return names
    return [name for name in names if run(
        ["docker", "ps", "-aq", "--filter", f"name=^/{name}$"], capture=True
    ).stdout.strip()]


def container_env(container):
    return dict(item.split("=", 1) for item in container["Config"]["Env"])


def atomic_json(path, value):
    partial = path.with_suffix(path.suffix + ".partial")
    with partial.open("w") as stream:
        json.dump(value, stream, indent=2)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    partial.replace(path)


def psql(sql, database=None):
    command = 'exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d '
    command += '"$POSTGRES_DB"' if database is None else '"$1"'
    command += " -At"
    args = ["docker", "exec", "-i", DB, "sh", "-c", command]
    if database:
        args += ["sh", database]
    return run(args, input=sql.encode(), capture=True).stdout.decode()


def table_counts():
    sql = """SELECT format('SELECT %L || chr(9) || count(*)::text FROM %I.%I;',
schemaname || '.' || tablename, schemaname, tablename)
FROM pg_tables WHERE schemaname = 'public' AND tablename <> '_prisma_migrations'
ORDER BY tablename
\\gexec
"""
    return dict(line.split("\t", 1) for line in psql(sql).splitlines())


def expected_migration_counts(pending):
    expected = table_counts()
    if "20261102160000_bot_project_sdk" in pending:
        live_project = "" if "20261101150000_account_roles_and_soft_deletes" in pending else 'AND p."deletedAt" IS NULL'
        projects = int(psql("""
SELECT count(*) FROM "Bot" b
WHERE NOT EXISTS (
  SELECT 1 FROM "TeamBot" m JOIN "Team" t ON t.id = m."teamId"
  JOIN "Project" p ON p.id = t."projectId"
  WHERE m."botId" = b.id AND p."userId" = b."userId" AND p.repository = b.repository
) AND NOT EXISTS (
  SELECT 1 FROM "Project" p WHERE p."userId" = b."userId"
  AND p.repository = b.repository """ + live_project + """
);""").strip())
        tasks = int(psql("""
SELECT count(*) FROM "Stage" s WHERE NOT EXISTS (
  SELECT 1 FROM "ProjectTask" t WHERE t."githubStageId" = s.id
);""").strip())
        expected["public.Project"] = str(int(expected["public.Project"]) + projects)
        expected["public.ProjectTask"] = str(int(expected["public.ProjectTask"]) + tasks)
    return expected


def database_backup(directory):
    partial = directory / "database.dump.partial"
    destination = directory / "database.dump"
    with partial.open("xb") as stream:
        subprocess.run(["docker", "exec", DB, "sh", "-c",
                        'exec pg_dump -Fc -U "$POSTGRES_USER" -d "$POSTGRES_DB"'],
                       stdout=stream, check=True)
        stream.flush()
        os.fsync(stream.fileno())
    with partial.open("rb") as stream:
        listing = subprocess.run(["docker", "exec", "-i", DB, "pg_restore", "--list"],
                                 stdin=stream, stdout=subprocess.PIPE, check=True).stdout
    if not listing or partial.stat().st_size == 0:
        raise RuntimeError("Logical backup is empty")
    (directory / "database.toc").write_bytes(listing)
    with partial.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    (directory / "database.sha256").write_text(f"{digest}  database.dump\n")
    partial.replace(destination)
    print(f"Validated logical backup: {destination}", flush=True)


def pending_migrations(source=None):
    rows = psql('SELECT migration_name, checksum, finished_at IS NOT NULL, '
                'rolled_back_at IS NOT NULL FROM "_prisma_migrations" ORDER BY migration_name;')
    applied = {}
    for row in rows.splitlines():
        name, checksum, finished, rolled_back = row.split("|")
        if rolled_back == "t":
            continue
        if finished != "t":
            raise RuntimeError(f"Unfinished database migration: {name}")
        applied[name] = checksum
    pending = []
    for migration in sorted(((source or APP) / "prisma/migrations").glob("*/migration.sql")):
        name = migration.parent.name
        checksum = hashlib.sha256(migration.read_bytes()).hexdigest()
        if name in applied:
            if applied[name] != checksum:
                raise RuntimeError(f"Applied migration checksum differs: {name}")
        elif APPROVED_MIGRATIONS.get(name) == checksum:
            pending.append(name)
        else:
            raise RuntimeError(f"Migration requires explicit safety review: {name}")
    return pending


def wait_healthy(names=None):
    deadline = time.monotonic() + 180
    while time.monotonic() < deadline:
        containers = inspect(names)
        if all(c["State"]["Running"] and
               c["State"].get("Health", {}).get("Status", "healthy") == "healthy"
               for c in containers):
            return
        time.sleep(2)
    states = [(c["Name"], c["State"]["Status"],
               c["State"].get("Health", {}).get("Status", "no-healthcheck"))
              for c in containers]
    raise RuntimeError(f"Container readiness timeout: {states}")


def get(url):
    deadline = time.monotonic() + 60
    while True:
        try:
            with urllib.request.urlopen(url, timeout=30) as response:
                if response.status != 200:
                    raise RuntimeError(f"Unexpected HTTPS status {response.status}: {url}")
                return response.read()
        except urllib.error.HTTPError:
            raise
        except (urllib.error.URLError, TimeoutError, ConnectionError) as error:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise RuntimeError(f"HTTPS verification endpoint unavailable: {url}") from error
            time.sleep(min(2, remaining))


def verify(release=None, candidate_ready=False):
    wait_healthy([DB, WORKER, EDITOR, PROXY] if candidate_ready else None)
    health = json.loads(get(PUBLIC + "/health/ready"))
    if health != {"status": "ok", "database": "connected"}:
        raise RuntimeError("Public readiness does not confirm database connectivity")
    if b"flutter_bootstrap.js" not in get(PUBLIC + "/"):
        raise RuntimeError("Public page is not the Flutter application")
    expected_hashes = json.loads(
        (BACKUPS / release / "asset-hashes.json").read_text()) if release else {}
    for name in WEB_RESOURCES:
        actual = get(PUBLIC + "/" + name)
        if release and hashlib.sha256(actual).hexdigest() != expected_hashes.get(name):
            raise RuntimeError(f"Public resource differs from new build: {name}")
    if release and json.loads(get(PUBLIC + "/deployment.json"))["release"] != release:
        raise RuntimeError("Public release marker does not match the deployed build")
    if ENVIRONMENT == "staging":
        try:
            get(EDITOR_PUBLIC + "/editor/")
        except urllib.error.HTTPError as error:
            with error:
                if error.code != 401:
                    raise RuntimeError(f"Unexpected editor auth response: {error.code}") from error
        else:
            raise RuntimeError("Editor is accessible without authentication")
    for container in inspect():
        if container["RestartCount"]:
            raise RuntimeError(f"Container restarted unexpectedly: {container['Name']}")
    print("PASS: containers healthy, HTTPS ready, Flutter assets, editor authentication",
          flush=True)


def current_images():
    api = inspect([API])[0]
    workers = inspect_candidate(WORKER)
    return {"api": api["Config"]["Image"],
            "worker": workers[0]["Config"]["Image"] if workers else
                json.loads((BASE / "operations/current-release.json").read_text())["worker"]}


def compose_args():
    return ["docker", "compose", "--project-name", f"ccc-{ENVIRONMENT}", "--profile", "sdk",
            "--env-file", str(ENV_FILE),
            "--file", str(APP / "docker-compose.yml"),
            "--file", str(BASE / "operations/compose.runtime.yml")]


def deployment_env(images):
    active = container_env(inspect([API])[0])
    return {**os.environ, "APP_ENV_FILE": str(ENV_FILE),
            "CCC_API_IMAGE": images["api"], "CCC_SDK_IMAGE": images["worker"],
            "CCC_SDK_TASK_EXECUTION_ENABLED": active.get("SDK_TASK_EXECUTION_ENABLED", "false")}


def task_runner(action):
    if TASK_RUNNER_UNIT.is_file():
        run(["systemctl", action, TASK_RUNNER_SERVICE])


def wait_task_runner():
    if not TASK_RUNNER_UNIT.is_file():
        return
    active = container_env(inspect([API])[0])
    capability = "ready" if active.get("SDK_TASK_EXECUTION_ENABLED") == "true" else "disabled"
    started_waiting = datetime.now(timezone.utc).isoformat()
    deadline = time.monotonic() + 300
    while time.monotonic() < deadline:
        try:
            run(["systemctl", "is-active", "--quiet", TASK_RUNNER_SERVICE])
        except subprocess.CalledProcessError as error:
            if error.returncode != 3:
                raise RuntimeError("Unable to check Copilot SDK task runner status") from error
            time.sleep(2)
            continue
        ready = psql(f"""SELECT count(*) FROM "SdkTaskRunnerHeartbeat"
WHERE id='local-sdk' AND "workerVersion"='local-runtime-v2'
AND capabilities @> ARRAY['task-run:{capability}']::text[]
AND "lastSeenAt" >= '{started_waiting}'::timestamptz
AND "lastSeenAt" > NOW() - INTERVAL '90 seconds';""").strip()
        if ready == "1":
            return
        time.sleep(2)
    raise RuntimeError("Copilot SDK task runner did not report a fresh ready heartbeat")


def validate_configuration(images):
    env = deployment_env(images)
    desired = json.loads(run([*compose_args(), "config", "--format", "json"],
                             env=env, capture=True).stdout)
    for name, service in ((API, "api"), (WORKER, "sdk-metadata")):
        if not inspect_candidate(name):
            continue
        actual_env = container_env(inspect([name])[0])
        next_env = desired["services"][service]["environment"]
        for key in ("DATABASE_URL", "APP_ENCRYPTION_KEY"):
            if not actual_env.get(key) or actual_env[key] != next_env.get(key):
                raise RuntimeError(f"{service}: {key} mismatch; refusing deployment")


def apply_images(images):
    validate_configuration(images)
    run([*compose_args(), "up", "-d", "--no-deps", "--no-build",
         "--pull", "never", "api", "sdk-metadata"], env=deployment_env(images))


def apply_api_image(api_image, worker_image):
    images = {"api": api_image, "worker": worker_image}
    validate_configuration(images)
    run([*compose_args(), "up", "-d", "--no-deps", "--no-build",
         "--pull", "never", "api"], env=deployment_env(images))


def migrate(image, directory, database=None):
    config = container_env(inspect([API])[0])
    url = config["DATABASE_URL"]
    if database:
        parts = urlsplit(url)
        url = urlunsplit((parts.scheme, parts.netloc, "/" + database,
                         parts.query, parts.fragment))
    env_file = directory / "migration.env"
    env_file.write_text("DATABASE_URL=" + url + "\nHOME=/tmp\n")
    try:
        run(["docker", "run", "--rm", "--network", f"ccc-{ENVIRONMENT}_data",
             "--user", "node", "--read-only",
             "--tmpfs", "/tmp:rw,nosuid,nodev,size=64m",
             "--env-file", env_file, image, "npm", "run", "db:migrate"])
    finally:
        env_file.unlink()


def test_migrations(image, directory):
    database = "ccc_preflight_" + directory.name.replace("-", "_")
    psql(f'CREATE DATABASE "{database}";')
    try:
        with (directory / "database.dump").open("rb") as stream:
            subprocess.run(["docker", "exec", "-i", DB, "sh", "-c",
                            'exec pg_restore --exit-on-error --single-transaction '
                            '-U "$POSTGRES_USER" -d "$1"', "sh", database],
                           stdin=stream, check=True)
        migrate(image, directory, database)
    finally:
        psql(f'DROP DATABASE "{database}" WITH (FORCE);')
    print("PASS: pending migrations applied to isolated database copy", flush=True)


def build(release, directory, source=None):
    source = source or APP
    run(["sh", "-c", "cd mobile && flutter pub get"], user=True, cwd=source)
    run(["sh", "-c", "cd mobile && flutter analyze --no-pub "
         "lib/src/features/workspace/workspace_projects_page.dart "
         "lib/src/features/workspace/workspace_teams_page.dart "
         "lib/src/features/workspace/workspace_project_brief_generator.dart "
         "test/workspace_project_brief_generator_test.dart "
         "test/live_workspace_projects_test.dart "
         "test/live_workspace_teams_test.dart test/sdk_execution_test.dart"], user=True, cwd=source)
    run(["sh", "-c", 'cd mobile && flutter test --no-pub --concurrency=1 '
         'test/live_workspace_projects_test.dart test/live_workspace_teams_test.dart '
         'test/workspace_project_brief_generator_test.dart '
         'test/sdk_execution_test.dart'],
        user=True, cwd=source)
    # Migrated incremental build stamps can reference paths on the previous host.
    for cached_path, name in (
        (source / "mobile/.dart_tool/flutter_build", "previous-flutter-cache"),
        (source / "mobile/build/web", "previous-web"),
    ):
        if cached_path.exists():
            shutil.move(cached_path, directory / name)
    run(["sh", "-c", 'cd mobile && flutter build web --release --no-pub '
         '--no-wasm-dry-run '
         f'--dart-define=API_BASE_URL={PUBLIC}/api'],
        user=True, cwd=source)
    for resource in ("index.html", "flutter_bootstrap.js", "main.dart.js",
                     "assets/FontManifest.json"):
        path = source / "mobile/build/web" / resource
        if not path.is_file() or path.stat().st_size == 0:
            raise RuntimeError(f"Flutter build is incomplete: missing {resource}")
    commit = run(["git", "rev-parse", "HEAD"], capture=True, user=True).stdout.decode().strip()
    status = run(["git", "status", "--porcelain"], capture=True, user=True).stdout
    marker = {**json.loads((directory / "source-state.json").read_text()),
              "release": release} if (directory / "source-state.json").exists() else {
                  "release": release, "commit": commit, "includesLocalChanges": bool(status)}
    atomic_json(source / "mobile/build/web/deployment.json", marker)
    os.chmod(source / "mobile/build/web/deployment.json", 0o644)
    atomic_json(directory / "asset-hashes.json", {
        name: hashlib.sha256((source / "mobile/build/web" / name).read_bytes()).hexdigest()
        for name in WEB_RESOURCES
    })
    env = {**os.environ, "DOCKER_BUILDKIT": "0"}
    api_image = "copilot-control-center:" + release
    worker_image = "copilot-control-center-sdk-metadata:" + release
    migrate_image = "copilot-control-center-migrate:" + release
    for target, image in (("runtime", api_image), ("build", migrate_image)):
        run(["docker", "build", "--pull=false", "--target", target,
             "--label", "ccc.release=" + release, "--tag", image, "."], env=env, cwd=source)
    run(["docker", "build", "--pull=false", "--file", "sdk-worker/Dockerfile.metadata",
         "--build-arg", "APP_IMAGE_TAG=" + release,
         "--label", "ccc.release=" + release, "--tag", worker_image, "."], env=env, cwd=source)
    run_image_tests(migrate_image)
    images = {"api": api_image, "worker": worker_image}
    atomic_json(directory / "new-images.json", images)
    validate_configuration(images)
    return images, migrate_image


def build_web_api(release, directory, source=None):
    source = source or APP
    # Snapshotted package paths may point into a different developer's private cache.
    run(["sh", "-c", "cd mobile && flutter pub get --offline --enforce-lockfile"],
        user=True, cwd=source)
    run(["sh", "-c", 'cd mobile && flutter build web --release --no-pub '
         '--no-wasm-dry-run '
         f'--dart-define=API_BASE_URL={PUBLIC}/api'],
        user=True, cwd=source)
    for resource in ("index.html", *WEB_RESOURCES):
        path = source / "mobile/build/web" / resource
        if not path.is_file() or path.stat().st_size == 0:
            raise RuntimeError(f"Flutter build is incomplete: missing {resource}")
    snapshot = directory / "source-state.json"
    if snapshot.exists():
        metadata = json.loads(snapshot.read_text())
    else:
        metadata = {
            "commit": run(["git", "rev-parse", "HEAD"], capture=True,
                          user=True).stdout.decode().strip(),
            "includesLocalChanges": bool(run(["git", "status", "--porcelain"],
                                            capture=True, user=True).stdout),
        }
    atomic_json(source / "mobile/build/web/deployment.json", {
        **metadata, "release": release,
    })
    os.chmod(source / "mobile/build/web/deployment.json", 0o644)
    atomic_json(directory / "asset-hashes.json", {
        name: hashlib.sha256((source / "mobile/build/web" / name).read_bytes()).hexdigest()
        for name in WEB_RESOURCES
    })
    image = "copilot-control-center:" + release
    run(["docker", "build", "--pull=false", "--target", "runtime",
         "--label", "ccc.release=" + release, "--tag", image, "."],
        env={**os.environ, "DOCKER_BUILDKIT": "0"}, cwd=source)
    return image


def snapshot_sources(directory):
    source = APP / ".run/reload-source"
    source.mkdir(parents=True, exist_ok=True)
    run(["chown", "ubuntu:ubuntu", source.parent, source])

    def files():
        output = run(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
                     capture=True, user=True).stdout
        result = {}
        resolved_dependencies = [
            "mobile/.dart_tool/package_config.json",
            "mobile/.dart_tool/package_graph.json",
            "mobile/.dart_tool/version",
        ]
        for item in [*output.decode().split("\0"), *resolved_dependencies]:
            if not item:
                continue
            path = APP / item
            if path.is_symlink():
                raise RuntimeError(f"Reload snapshot refuses source symlink: {item}")
            if path.is_file():
                stat = path.stat()
                result[item] = (stat.st_ino, stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns)
        return result

    manifest = source / ".snapshot-files.json"
    commit = run(["git", "rev-parse", "HEAD"], capture=True, user=True).stdout.decode().strip()
    before = files()
    previous = json.loads(manifest.read_text()) if manifest.exists() else []
    atomic_json(manifest, list(dict.fromkeys([*previous, *before])))
    for name in (".dart_tool", "build"):
        cache = APP / "mobile" / name
        destination = source / "mobile" / name
        if cache.exists() and not destination.exists():
            destination.parent.mkdir(parents=True, exist_ok=True)
            run(["cp", "-a", "--reflink=auto", cache, destination])
    for name in previous:
        if name not in before:
            (source / name).unlink(missing_ok=True)
    for name in before:
        destination = source / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(APP / name, destination)
    next_commit = run(["git", "rev-parse", "HEAD"], capture=True, user=True).stdout.decode().strip()
    if before != files() or commit != next_commit:
        raise RuntimeError("Sources changed during snapshot; live application untouched. Retry Reload.")
    atomic_json(manifest, list(before))
    run(["chown", "-R", "ubuntu:ubuntu", source])
    atomic_json(directory / "source-state.json", {
        "commit": commit,
        "includesLocalChanges": bool(run(["git", "status", "--porcelain"],
                                        capture=True, user=True).stdout),
    })
    return source


def deployment_control(container, action=None):
    path = "/internal/deployment" + ("/" + action if action else "")
    script = (
        "const r = await fetch('http://127.0.0.1:3000' + process.argv[1], "
        "{method: process.argv[2], signal: AbortSignal.timeout(10000)});"
        "if (!r.ok) throw new Error('Deployment control HTTP ' + r.status);"
        "console.log(JSON.stringify(await r.json()));"
    )
    try:
        result = json.loads(run(["docker", "exec", container, "node", "--input-type=module",
                                 "-e", script, path, "POST" if action else "GET"],
                                capture=True).stdout)
    except (subprocess.CalledProcessError, ValueError) as error:
        raise RuntimeError(f"Deployment control unavailable on {container}. "
                           "Legacy APIs require one initial Restart in a maintenance window; "
                           "Reload will not force-stop them.") from error
    if result.get("protocol") != 1:
        raise RuntimeError("Running API lacks graceful Reload support. "
                           "One initial Restart is required in a maintenance window; "
                           "no containers were stopped.")
    return result


def validate_hot_schema(source):
    deployed = run(["docker", "exec", API, "cat", "/app/prisma/schema.prisma"],
                   capture=True).stdout
    expected = (source / "prisma/schema.prisma").read_bytes()
    if hashlib.sha256(deployed).digest() != hashlib.sha256(expected).digest():
        raise RuntimeError("Prisma schema changed; Hot Reload requires the deployed schema. "
                           "Use Restart after reviewing database migrations.")


def proxy_file():
    mounts = inspect([PROXY])[0]["Mounts"]
    matches = [Path(mount["Source"]) for mount in mounts
               if mount["Destination"] == "/etc/caddy/Caddyfile" and mount["Type"] == "bind"]
    if len(matches) != 1:
        raise RuntimeError("Expected one persistent Caddyfile bind mount")
    return matches[0]


def proxy_config(content, command="reload"):
    run(["docker", "exec", "-i", PROXY, "caddy", command,
         "--config", "-", "--adapter", "caddyfile"], input=content.encode())


def persist_proxy(path, content):
    # Keep the inode: Caddy has a file bind mount, not a directory mount.
    with path.open("w") as stream:
        stream.write(content)
        stream.flush()
        os.fsync(stream.fileno())


def switch_proxy(previous, target):
    path = proxy_file()
    original = path.read_text()
    changed, count = re.subn(r"(?<![\w.-])" + re.escape(previous) + r"(?![\w.:-])",
                            lambda _: target, original)
    if not count:
        raise RuntimeError(f"Proxy does not reference expected upstream: {previous}")
    proxy_config(changed, "validate")
    try:
        proxy_config(changed)
        persist_proxy(path, changed)
    except (subprocess.CalledProcessError, OSError):
        proxy_config(original)
        persist_proxy(path, original)
        raise


def create_candidate(image, name, directory, execution_enabled=None):
    active = inspect([API])[0]
    if any(mount["Destination"] != "/deployment" for mount in active["Mounts"]):
        raise RuntimeError("Active API has custom mounts; refusing to omit them in hot reload")
    networks = set(active["NetworkSettings"]["Networks"])
    required_networks = {"ccc-staging_data", "ccc-staging-edge"}
    if not required_networks <= networks or networks - required_networks - {"ccc-staging_antivirus"}:
        raise RuntimeError("Unexpected API networks; refusing unsafe hot reload")
    config = container_env(active)
    if execution_enabled is not None:
        config["SDK_TASK_EXECUTION_ENABLED"] = str(execution_enabled).lower()
    transient_hosts = {API, DEFAULT_API, "api", DEFAULT_UPSTREAM.split(":")[0]}
    for network in active["NetworkSettings"]["Networks"].values():
        transient_hosts.update(network.get("Aliases") or [])
    onlyoffice_url = config.get("ONLYOFFICE_APP_URL")
    if onlyoffice_url and urlsplit(onlyoffice_url).hostname in transient_hosts:
        raise RuntimeError("ONLYOFFICE_APP_URL points directly to a retiring API. "
                           "Configure it to use the stable public APP_ORIGIN through Caddy "
                           "during the initial Restart before enabling Hot Reload.")
    desired = json.loads(run([*compose_args(), "config", "--format", "json"],
                             env=deployment_env({"api": image, "worker": release_state()["worker"]}),
                             capture=True).stdout)["services"]["api"]["environment"]
    for key in ("VIRUSTOTAL_API_KEY", "VIRUSTOTAL_REQUESTS_PER_MINUTE",
                "OPENROUTER_API_KEY", "OPENROUTER_MANAGEMENT_KEY", "AI_ENABLED", "OPENAI_ANALYSIS_ENABLED"):
        if desired.get(key):
            config[key] = str(desired[key])
        else:
            config.pop(key, None)
    config["DEPLOYMENT_STANDBY"] = "true"
    config["DEPLOYMENT_STATE_FILE"] = "/deployment/state"
    state_dir = directory / "deployment"
    state_dir.mkdir(mode=0o700)
    (state_dir / "state").write_text("standby\n")
    run(["chown", "-R", "1000:1000", state_dir])
    if any("\n" in value or "\r" in value for value in config.values()):
        raise RuntimeError("API environment contains unsupported multiline values")
    env_file = directory / "candidate.env"
    env_file.write_text("".join(f"{key}={value}\n" for key, value in config.items()))
    try:
        run(["docker", "create", "--name", name, "--network", "ccc-staging_data",
             "--restart", "unless-stopped", "--read-only",
             "--tmpfs", "/tmp:size=32m,noexec,nosuid", "--cap-drop", "ALL",
             "--security-opt", "no-new-privileges:true",
             "--mount", f"type=bind,src={state_dir},dst=/deployment",
             "--log-opt", "max-size=10m", "--log-opt", "max-file=5",
             "--label", "ccc.hot-reload=true", "--env-file", env_file, image])
        for network in sorted(networks - {"ccc-staging_data"}):
            run(["docker", "network", "connect", network, name])
        run(["docker", "start", name])
    finally:
        env_file.unlink()


def wait_candidate(name):
    script = """
const deadline = Date.now() + 60000;
let last;
while (Date.now() < deadline) {
  try {
    const r = await fetch('http://127.0.0.1:3000/health/ready',
      {signal: AbortSignal.timeout(2000)});
    const body = await r.json();
    if (r.ok && body.status === 'ok' && body.database === 'connected') process.exit(0);
    last = JSON.stringify(body);
  } catch (error) { last = String(error); }
  await new Promise(resolve => setTimeout(resolve, 100));
}
throw new Error('Candidate readiness timed out: ' + last);
"""
    run(["docker", "exec", name, "node", "--input-type=module", "-e", script])


def retire_idle(containers):
    retained = []
    for name in containers:
        state = inspect([name])[0]["State"]
        if not state["Running"]:
            continue
        status = deployment_control(name)
        if not status["draining"]:
            raise RuntimeError(f"Refusing to retire a non-draining API: {name}")
        if not status["idle"]:
            retained.append(name)
            print(f"Draining {name}: active work retained; next Reload/verify will recheck",
                  flush=True)
            continue
        run(["docker", "update", "--restart=no", name])
        run(["docker", "stop", "--timeout", "-1", name])
    return retained


def start():
    run(["docker", "start", DB])
    wait_healthy([DB])
    run(["docker", "start", *WRITERS, PROXY])
    task_runner("start")
    wait_task_runner()
    if release_state().get("apiContainer"):
        wait_healthy([API])
        deployment_control(API, "resume")
    state = OPS / "current-release.json"
    release = json.loads(state.read_text()).get("release") if state.exists() else None
    verify(release)
    (OPS / "intentionally-stopped").unlink(missing_ok=True)


def stop():
    (OPS / "intentionally-stopped").touch()
    task_runner("stop")
    run(["docker", "stop", "--timeout", "60", *all_writers()])
    run(["docker", "stop", "--timeout", "60", DB])
    if any(c["State"]["Running"] for c in inspect([DB, *WRITERS])):
        raise RuntimeError("Some application containers are still running")
    print("Application stopped; containers, images, database and volumes retained",
          flush=True)


def reload(config_only=False):
    wait_healthy()
    deployment_control(API)
    previous = current_images()
    current = release_state()
    release = ("vps-config-" if config_only else "vps-hot-") + datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S-%f")
    directory = BACKUPS / release
    directory.mkdir(mode=0o700)
    atomic_json(directory / "previous-images.json", previous)
    previous_state = OPS / "current-release.json"
    if previous_state.exists():
        (directory / "previous-release.json").write_bytes(previous_state.read_bytes())

    old_api = API
    candidate = "ccc-staging-api-" + release
    previous_upstream = current.get("apiUpstream", DEFAULT_UPSTREAM)
    target = candidate + ":3000"
    switched = False
    drained = False
    try:
        if config_only:
            if not current.get("release"):
                raise RuntimeError("Cannot refresh configuration without a verified current release.")
            api_image = previous["api"]
        else:
            source = snapshot_sources(directory)
            pending = pending_migrations(source)
            if pending:
                raise RuntimeError("Hot Reload does not run schema migrations; use Restart: "
                                   + ", ".join(pending))
            validate_hot_schema(source)
            api_image = build_web_api(release, directory, source)
        images = {"api": api_image, "worker": previous["worker"]}
        atomic_json(directory / "new-images.json", images)
        validate_configuration(images)
        create_candidate(api_image, candidate, directory)
        wait_candidate(candidate)
        if not deployment_control(candidate)["paused"]:
            raise RuntimeError("Candidate started workers before activation")
        switch_proxy(previous_upstream, target)
        switched = True
        # Switch traffic first: no rejection window while Caddy is reloading.
        drained = True
        run(["docker", "update", "--restart=no", old_api])
        deployment_control(old_api, "drain")
        select_api(candidate)
        verify(current["release"] if config_only else release, candidate_ready=True)
        atomic_json(previous_state, {
            **current, **({} if config_only else {"release": release, "backup": str(directory)}), **images,
            "apiContainer": candidate, "apiUpstream": target,
            "retiredApis": [*current.get("retiredApis", []), old_api],
            "migrationsApplied": current.get("migrationsApplied", []),
        })
        deployment_control(candidate, "resume")
    except (subprocess.CalledProcessError, RuntimeError, OSError, ValueError):
        print("Hot Reload FAILED; preserving active operations and previous release.",
              file=sys.stderr, flush=True)
        if drained:
            deployment_control(old_api, "resume")
            run(["docker", "update", "--restart=unless-stopped", old_api])
        if switched:
            switch_proxy(target, previous_upstream)
            deployment_control(candidate, "drain")
        select_api(old_api)
        if previous_state.exists():
            if (directory / "previous-release.json").exists():
                atomic_json(previous_state, current)
            else:
                previous_state.unlink()
        # A failed candidate might have served a request during verification.
        # Keep it draining rather than killing an operation on a failed rollout.
        if inspect_candidate(candidate):
            run(["docker", "update", "--restart=no", candidate])
            if inspect([candidate])[0]["State"]["Running"]:
                deployment_control(candidate, "drain")
                retained = retire_idle([candidate])
                if retained:
                    atomic_json(previous_state, {
                        **current, "retiredApis": [*current.get("retiredApis", []), *retained],
                    })
        raise
    state = release_state()
    state["retiredApis"] = retire_idle(state["retiredApis"])
    atomic_json(previous_state, state)
    print(f"{'CONFIGURATION REFRESHED' if config_only else 'HOT RELOADED'} {release}: {PUBLIC}; active operations were not killed",
          flush=True)


def inspect_candidate(name):
    ids = run(["docker", "ps", "-aq", "--filter", f"name=^/{name}$"], capture=True).stdout
    return inspect([name]) if ids.strip() else []


def run_image_tests(image):
    run(["docker", "run", "--rm", "--network", "none", "--read-only",
         "--tmpfs", "/tmp:rw,nosuid,nodev,size=128m", "--env", "HOME=/tmp",
         "--entrypoint", "npm", image, "test"])


def restart():
    run(["docker", "start", DB])
    wait_healthy([DB])
    release = "vps-" + datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    directory = BACKUPS / release
    directory.mkdir(mode=0o700)
    previous = current_images()
    atomic_json(directory / "previous-images.json", previous)
    if (OPS / "current-release.json").exists():
        (directory / "previous-release.json").write_bytes(
            (OPS / "current-release.json").read_bytes())
    source = snapshot_sources(directory)
    pending = pending_migrations(source)
    if pending:
        print("Reviewed required migrations: " + ", ".join(pending), flush=True)
    images, migrate_image = build(release, directory, source)
    database_backup(directory)
    if pending:
        test_migrations(migrate_image, directory)
    switched = False
    try:
        task_runner("stop")
        run(["docker", "stop", "--timeout", "60", *all_writers()])
        # A second dump after stopping writers is the exact rollback point.
        final = directory / "before-switch"
        final.mkdir(mode=0o700)
        database_backup(final)
        before = table_counts()
        expected = expected_migration_counts(pending)
        atomic_json(final / "table-counts.json", before)
        if pending:
            migrate(migrate_image, directory)
            if pending_migrations(source):
                raise RuntimeError("Migrations still pending after deployment")
            after = table_counts()
            if any(after.get(name) != count for name, count in expected.items()):
                raise RuntimeError("Existing row counts changed during schema migration")
        switched = True
        apply_images(images)
        normalize_proxy()
        select_api(DEFAULT_API)
        run(["docker", "update", "--restart=unless-stopped", API])
        run(["docker", "start", *([EDITOR] if ENVIRONMENT == "staging" else []), PROXY])
        task_runner("start")
        wait_task_runner()
        verify(release)
        time.sleep(10)
        verify(release)
        atomic_json(OPS / "current-release.json", {
            **release_state(), "release": release, **images, "backup": str(directory),
            "apiContainer": DEFAULT_API, "apiUpstream": DEFAULT_UPSTREAM, "retiredApis": [],
            "migrationsApplied": list(dict.fromkeys([*release_state().get("migrationsApplied", []), *pending])),
        })
    except (subprocess.CalledProcessError, RuntimeError, OSError, ValueError):
        print("Deployment FAILED; restoring previous application images. "
              "Database backups retained; no automatic destructive DB rollback.",
              file=sys.stderr, flush=True)
        if switched:
            apply_images(previous)
            normalize_proxy()
            select_api(DEFAULT_API)
            state = release_state()
            state.update(apiContainer=DEFAULT_API, apiUpstream=DEFAULT_UPSTREAM, retiredApis=[])
            atomic_json(OPS / "current-release.json", state)
        run(["docker", "start", *all_writers(), PROXY])
        task_runner("start")
        wait_healthy()
        raise
    print(f"DEPLOYED {release}: {PUBLIC}", flush=True)


def rollback(release):
    if not release or Path(release).name != release:
        raise RuntimeError("Specify a single release directory name with --release")
    directory = BACKUPS / release
    images = json.loads((directory / "previous-images.json").read_text())
    run(["docker", "start", DB])
    wait_healthy([DB])
    validate_configuration(images)
    task_runner("stop")
    run(["docker", "stop", "--timeout", "60", *all_writers()])
    apply_images(images)
    normalize_proxy()
    select_api(DEFAULT_API)
    run(["docker", "start", EDITOR, PROXY])
    task_runner("start")
    wait_task_runner()
    verify()
    previous_state = directory / "previous-release.json"
    if previous_state.exists():
        state = json.loads(previous_state.read_text())
        state.update(apiContainer=DEFAULT_API, apiUpstream=DEFAULT_UPSTREAM, retiredApis=[])
        atomic_json(OPS / "current-release.json", state)
    else:
        (OPS / "current-release.json").unlink(missing_ok=True)
    print("Previous images restored. Database retained without destructive rollback.",
          flush=True)


def normalize_proxy():
    if ENVIRONMENT == "production":
        path = proxy_file()
        content = path.read_text()
        if DEFAULT_UPSTREAM not in content:
            updated = content + (
                "\n{$PRODUCTION_DOMAIN:app.copilotcontrolcenter.com} {\n"
                "\tencode zstd gzip\n"
                "\theader Strict-Transport-Security \"max-age=31536000; includeSubDomains\"\n"
                f"\treverse_proxy {DEFAULT_UPSTREAM}\n"
                "}\n"
            )
            proxy_config(updated, "validate")
            proxy_config(updated)
            persist_proxy(path, updated)
    previous = release_state().get("apiUpstream", DEFAULT_UPSTREAM)
    if previous != DEFAULT_UPSTREAM:
        run(["docker", "start", PROXY])
        wait_healthy([PROXY])
        content = proxy_file().read_text()
        if previous in content:
            switch_proxy(previous, DEFAULT_UPSTREAM)
        elif DEFAULT_UPSTREAM not in content:
            raise RuntimeError("Proxy references neither active nor canonical API")


def verify_current():
    state = release_state()
    verify(state.get("release"))
    if state.get("retiredApis"):
        state["retiredApis"] = retire_idle(state["retiredApis"])
        atomic_json(OPS / "current-release.json", state)

def health_watch():
    if (OPS / "intentionally-stopped").exists() or not release_state():
        return
    database, api = inspect([DB, API])
    if not database["State"]["Running"] or database["State"].get("Health", {}).get("Status") != "healthy":
        raise RuntimeError("Database is unavailable; refusing to restart the API for a database outage")
    state = api["State"]
    if state.get("Restarting") or state.get("Health", {}).get("Status") == "starting":
        return
    if state["Running"] and state.get("Health", {}).get("Status") != "unhealthy":
        return
    recovery = OPS / "api-recovery.json"
    previous = json.loads(recovery.read_text()) if recovery.exists() else {}
    if time.time() - previous.get("attemptedAt", 0) < 300:
        raise RuntimeError("API is still unavailable; recovery cooldown is active (5 minutes)")
    atomic_json(recovery, {"attemptedAt": time.time(), "container": API})
    print(f"Recovering API {API}: status={state['Status']}, health={state.get('Health', {}).get('Status')}",
          flush=True)
    run(["docker", "restart" if state["Running"] else "start", API])
    wait_healthy([API])
    print(f"API recovered: {API}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("start", "stop", "restart", "reload", "refresh-scanner-config", "verify", "rollback", "health-watch"))
    parser.add_argument("--release", help="Release directory whose previous images to restore")
    parser.add_argument("--environment", choices=("staging", "production"), default="staging")
    args = parser.parse_args()
    if args.environment == "production" and args.action not in ("restart", "verify", "health-watch"):
        parser.error("Production supports restart, verify and health-watch only")
    configure_target(args.environment)
    if args.release and args.action != "rollback":
        parser.error("--release is only valid for rollback")
    if args.action == "rollback" and not args.release:
        parser.error("rollback requires --release")
    if os.geteuid() != 0:
        parser.error("Use sudo; private backups must remain root-only")
    os.umask(0o077)
    select_api(release_state().get("apiContainer", DEFAULT_API))
    with (OPS / "lifecycle.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            if args.action == "health-watch":
                print("Health watch skipped: lifecycle operation in progress", flush=True)
                return
            parser.error("Another Start/Stop/Restart/Reload is already running")
        if args.action == "health-watch":
            health_watch()
            return
        log_path = BASE / "logs" / (
            datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ") + "-" + args.action + ".log")
        print(f"Private log: {log_path}", flush=True)
        stdout_fd, stderr_fd = os.dup(1), os.dup(2)
        status = 0
        with log_path.open("ab", buffering=0) as log:
            tee = subprocess.Popen(["tee", "/dev/stderr"], stdin=subprocess.PIPE, stdout=log)
            try:
                os.dup2(tee.stdin.fileno(), sys.stdout.fileno())
                os.dup2(tee.stdin.fileno(), sys.stderr.fileno())
                if args.action == "rollback":
                    rollback(args.release)
                else:
                    {"start": start, "stop": stop, "restart": restart,
                     "reload": reload, "refresh-scanner-config": lambda: reload(config_only=True),
                     "verify": verify_current}[args.action]()
                if args.action in ("start", "restart", "reload", "refresh-scanner-config", "rollback"):
                    (OPS / "intentionally-stopped").unlink(missing_ok=True)
            except (subprocess.CalledProcessError, RuntimeError, OSError, ValueError):
                traceback.print_exc()
                status = 1
            finally:
                sys.stdout.flush()
                sys.stderr.flush()
                os.dup2(stdout_fd, 1)
                os.dup2(stderr_fd, 2)
                os.close(stdout_fd)
                os.close(stderr_fd)
                tee.stdin.close()
                tee.wait()
        if status:
            print(f"FAILED; inspect private log: {log_path}", file=sys.stderr)
            raise SystemExit(status)


if __name__ == "__main__":
    main()
