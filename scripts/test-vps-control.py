import importlib.util
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
import urllib.error
from unittest.mock import MagicMock, Mock, patch

spec = importlib.util.spec_from_file_location(
    "vps_control", Path(__file__).with_name("vps-control.py"))
control = importlib.util.module_from_spec(spec)
spec.loader.exec_module(control)


class LifecycleTests(unittest.TestCase):
    def test_production_uses_separate_checkout_database_and_no_staging_writers(self):
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with tempfile.TemporaryDirectory() as temporary, \
                patch.object(module, "BASE", Path(temporary)):
            module.configure_target("production")
            module.select_api(module.DEFAULT_API)
            self.assertEqual(module.APP, Path(temporary) / "production")
            self.assertEqual(module.DB, "ccc-production-database-1")
            self.assertEqual(module.PUBLIC, "https://app.copilotcontrolcenter.com")
            self.assertEqual(module.ENV_FILE, Path(temporary) / "app/.env.production")
            self.assertNotIn(module.EDITOR, module.SERVICES)
            self.assertTrue(all("staging" not in name for name in module.WRITERS))
            args = module.compose_args()
            self.assertIn("ccc-production", args)
            self.assertIn(str(module.APP / "docker-compose.yml"), args)

    def setUp(self):
        control.select_api(control.DEFAULT_API)

    def tearDown(self):
        control.select_api(control.DEFAULT_API)

    def test_watch_does_not_restart_healthy_api(self):
        database = {"State": {"Running": True, "Health": {"Status": "healthy"}}}
        api = {"State": {"Running": True, "Health": {"Status": "healthy"}}}
        with tempfile.TemporaryDirectory() as temp, \
                patch.object(control, "OPS", Path(temp)), \
                patch.object(control, "release_state", return_value={"release": "test"}), \
                patch.object(control, "inspect", return_value=[database, api]), \
                patch.object(control, "run") as run:
            control.health_watch()
        run.assert_not_called()

    def test_watch_recovers_unhealthy_api_and_limits_restart_frequency(self):
        database = {"State": {"Running": True, "Health": {"Status": "healthy"}}}
        api = {"State": {"Status": "running", "Running": True, "Health": {"Status": "unhealthy"}}}
        with tempfile.TemporaryDirectory() as temp, \
                patch.object(control, "OPS", Path(temp)), \
                patch.object(control, "release_state", return_value={"release": "test"}), \
                patch.object(control, "inspect", return_value=[database, api]), \
                patch.object(control, "wait_healthy") as wait, \
                patch.object(control, "run") as run:
            control.health_watch()
            run.assert_called_once_with(["docker", "restart", control.API])
            wait.assert_called_once_with([control.API])
            with self.assertRaisesRegex(RuntimeError, "cooldown"):
                control.health_watch()
            self.assertEqual(run.call_count, 1)

    def test_watch_starts_an_unexpectedly_stopped_api(self):
        database = {"State": {"Running": True, "Health": {"Status": "healthy"}}}
        api = {"State": {"Status": "exited", "Running": False}}
        with tempfile.TemporaryDirectory() as temp, \
                patch.object(control, "OPS", Path(temp)), \
                patch.object(control, "release_state", return_value={"release": "test"}), \
                patch.object(control, "inspect", return_value=[database, api]), \
                patch.object(control, "wait_healthy"), \
                patch.object(control, "run") as run:
            control.health_watch()
        run.assert_called_once_with(["docker", "start", control.API])

    def test_watch_respects_intentional_stop(self):
        with tempfile.TemporaryDirectory() as temp, \
                patch.object(control, "OPS", Path(temp)), \
                patch.object(control, "inspect") as inspect:
            (Path(temp) / "intentionally-stopped").touch()
            control.health_watch()
        inspect.assert_not_called()

    def test_watch_does_not_restart_api_for_database_failure(self):
        database = {"State": {"Running": False}}
        with tempfile.TemporaryDirectory() as temp, \
                patch.object(control, "OPS", Path(temp)), \
                patch.object(control, "release_state", return_value={"release": "test"}), \
                patch.object(control, "inspect", return_value=[database, {}]), \
                patch.object(control, "run") as run:
            with self.assertRaisesRegex(RuntimeError, "Database is unavailable"):
                control.health_watch()
        run.assert_not_called()

    def test_watch_does_not_interrupt_api_startup(self):
        database = {"State": {"Running": True, "Health": {"Status": "healthy"}}}
        for state in [
            {"Running": True, "Restarting": True},
            {"Running": True, "Health": {"Status": "starting"}},
        ]:
            with tempfile.TemporaryDirectory() as temp, \
                    patch.object(control, "OPS", Path(temp)), \
                    patch.object(control, "release_state", return_value={"release": "test"}), \
                    patch.object(control, "inspect", return_value=[database, {"State": state}]), \
                    patch.object(control, "run") as run:
                control.health_watch()
                run.assert_not_called()

    def test_commands_without_input_do_not_wait_for_terminal_prompts(self):
        with patch.object(control.subprocess, "run") as process:
            control.run(["true"])
        self.assertIs(process.call_args.kwargs["stdin"], subprocess.DEVNULL)
        self.assertNotIn("input", process.call_args.kwargs)

    def test_commands_with_input_keep_the_explicit_input_stream(self):
        with patch.object(control.subprocess, "run") as process:
            control.run(["command"], input=b"payload")
        self.assertEqual(process.call_args.kwargs["input"], b"payload")
        self.assertNotIn("stdin", process.call_args.kwargs)

    def test_worker_profile_is_enabled_for_configuration_and_deployment(self):
        args = control.compose_args()
        self.assertEqual(args[args.index("--profile") + 1], "sdk")

    def test_release_tests_run_in_the_build_image_with_development_dependencies(self):
        with patch.object(control, "run") as run:
            control.run_image_tests("copilot-control-center-migrate:test-release")
        command = run.call_args.args[0]
        self.assertEqual(command[0:3], ["docker", "run", "--rm"])
        self.assertEqual(command[command.index("--network") + 1], "none")
        self.assertEqual(command[command.index("--entrypoint") + 1], "npm")
        self.assertEqual(command[-2:], ["copilot-control-center-migrate:test-release", "test"])

    def test_counts_execute_generated_queries_once(self):
        with patch.object(control, "psql", return_value="public.User\t4\npublic.Team\t2\n") as sql:
            self.assertEqual(control.table_counts(), {"public.User": "4", "public.Team": "2"})
            query = sql.call_args.args[0]
            self.assertIn("ORDER BY tablename\n\\gexec", query)
            self.assertNotIn("ORDER BY tablename;", query)

    def test_https_verification_retries_transient_network_errors(self):
        response = MagicMock(status=200)
        response.read.return_value = b"ready"
        response.__enter__.return_value = response
        with patch.object(control.urllib.request, "urlopen", side_effect=[
                urllib.error.URLError("temporary DNS failure"), response]) as request, \
                patch.object(control.time, "sleep") as sleep:
            self.assertEqual(control.get("https://staging.example/health"), b"ready")
        self.assertEqual(request.call_count, 2)
        sleep.assert_called_once_with(2)

    def test_https_verification_does_not_retry_http_errors(self):
        error = urllib.error.HTTPError(
            "https://staging.example/health", 503, "Unavailable", {}, None)
        with patch.object(control.urllib.request, "urlopen", side_effect=error) as request, \
                patch.object(control.time, "sleep") as sleep:
            with self.assertRaises(urllib.error.HTTPError):
                control.get("https://staging.example/health")
        error.close()
        request.assert_called_once()
        sleep.assert_not_called()

    def test_configuration_rejects_encryption_key_change(self):
        container = {"Config": {"Env": ["DATABASE_URL=db", "APP_ENCRYPTION_KEY=original"]}}
        services = {
            name: {"environment": {"DATABASE_URL": "db", "APP_ENCRYPTION_KEY": "changed"}}
            for name in ("api", "sdk-metadata")
        }
        with patch.object(control, "inspect", return_value=[container]), \
                patch.object(control, "run", return_value=subprocess.CompletedProcess(
                    [], 0, stdout=json.dumps({"services": services}).encode())):
            with self.assertRaisesRegex(RuntimeError, "APP_ENCRYPTION_KEY mismatch"):
                control.validate_configuration({"api": "api:test", "worker": "worker:test"})

    def test_schema_refuses_unreviewed_migration(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            migration = root / "prisma/migrations/unreviewed"
            migration.mkdir(parents=True)
            (migration / "migration.sql").write_text("DROP TABLE important;")
            with patch.object(control, "APP", root), patch.object(control, "psql", return_value=""):
                with self.assertRaisesRegex(RuntimeError, "explicit safety review"):
                    control.pending_migrations()

    def test_schema_refuses_changed_applied_migration(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            migration = root / "prisma/migrations/existing"
            migration.mkdir(parents=True)
            (migration / "migration.sql").write_text("SELECT 1;")
            with patch.object(control, "APP", root), \
                    patch.object(control, "psql", return_value="existing|wrong|t|f\n"):
                with self.assertRaisesRegex(RuntimeError, "checksum differs"):
                    control.pending_migrations()

    def test_new_additive_migrations_are_reviewed_and_pending(self):
        names = (
            "20261029000000_notification_adapters",
            "20261029020000_sdk_task_runner",
            "20261029070000_account_tokens",
            "20261029180000_team_leader_display_name",
            "20261029190000_notification_center",
            "20261029190000_project_brief_checkpoints",
            "20261029200000_project_brief_workflow_controls",
            "20261029220000_cost_estimate",
            "20261030000000_work_schedule_team_ids",
            "20261030010000_team_specific_work_schedules",
            "20261030020000_bot_template_configuration",
            "20261030100000_project_research_sources",
            "20261030200000_bot_quality_feedback",
            "20261101110000_community_bots",
            "20261101130000_workspace_automation",
            "20261101150000_account_roles_and_soft_deletes",
            "20261103070000_document_team",
            "20261104120000_community_messages",
            "20261105090000_community_project_publications",
            "20261109120000_project_brief_reference_images",
            "20261109130000_community_chat_profiles",
            "20261109130000_project_brief_survey_state",
            "20261109150000_application_control",
            "20261110150000_community_listing_details",
            "20261110153000_community_listing_specialty",
            "20261112090000_project_brief_token_pool",
        )
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for name in names:
                sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
                self.assertEqual(
                    hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
                migration = root / "prisma/migrations" / name
                migration.mkdir(parents=True)
                (migration / "migration.sql").write_bytes(sql)
            with patch.object(control, "APP", root), patch.object(control, "psql", return_value=""):
                self.assertEqual(control.pending_migrations(), list(names))
                for name in names:
                    with self.subTest(migration=name):
                        path = root / "prisma/migrations" / name / "migration.sql"
                        original = path.read_bytes()
                        path.write_text("DROP TABLE important;")
                        with self.assertRaisesRegex(RuntimeError, "explicit safety review"):
                            control.pending_migrations()
                        path.write_bytes(original)

    def test_project_brief_background_settings_migration_only_adds_optional_column(self):
        name = "20261123190000_project_brief_background_settings"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertEqual(sql.strip(), b'ALTER TABLE "Project" ADD COLUMN "briefBackgroundSettings" JSONB;')

    def test_project_brief_approval_migration_preserves_existing_visibility(self):
        name = "20261124120000_project_brief_approval"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertEqual(sql.decode().strip(),
            'ALTER TABLE "WorkspaceFile"\n'
            'ADD COLUMN "projectBriefApprovalPending" BOOLEAN NOT NULL DEFAULT false;\n\n'
            'ALTER TABLE "Document"\n'
            'ADD COLUMN "projectBriefApprovalPending" BOOLEAN NOT NULL DEFAULT false;')

    def test_project_brief_reference_images_migration_only_adds_marker(self):
        name = "20261109120000_project_brief_reference_images"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertEqual(
            sql.decode().strip(),
            'ALTER TABLE "WorkspaceFile"\n'
            'ADD COLUMN "isProjectBriefReferenceImage" BOOLEAN NOT NULL DEFAULT false;',
        )

    def test_project_brief_survey_migration_preserves_rows_and_fixes_scope(self):
        name = "20261109130000_project_brief_survey_state"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertIn(b'ADD COLUMN "briefSurveyDraft" JSONB', sql)
        self.assertIn(b"'PROJECT_BRIEF_SPECIFICATION'", sql)
        self.assertIn(b'"teamId" IS NULL', sql)
        self.assertNotIn(b"DROP TABLE", sql)
        self.assertNotIn(b"DROP COLUMN", sql)
        self.assertNotIn(b"DELETE ", sql)
        self.assertNotIn(b"UPDATE ", sql)

    def test_community_chat_profiles_migration_only_creates_new_tables(self):
        name = "20261109130000_community_chat_profiles"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertEqual(sql.count(b"CREATE TABLE "), 3)
        for table in (b"CommunityChatMessage", b"CommunityChatBan", b"CommunityProfile"):
            self.assertIn(b'CREATE TABLE "' + table + b'"', sql)
        self.assertNotIn(b"DROP ", sql)
        self.assertNotIn(b"ALTER ", sql)
        self.assertNotIn(b"DELETE FROM ", sql)
        self.assertNotIn(b"UPDATE \"", sql)

    def test_document_team_migration_only_adds_optional_team_relation(self):
        name = "20261103070000_document_team"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertIn(b'ADD COLUMN "teamId" TEXT', sql)
        self.assertIn(b'FOREIGN KEY ("teamId") REFERENCES "Team"("id")', sql)
        self.assertIn(b'CREATE INDEX "Document_teamId_idx"', sql)
        self.assertNotIn(b"DROP ", sql.upper())
        self.assertNotIn(b"\nDELETE ", sql.upper())
        self.assertNotIn(b"\nUPDATE ", sql.upper())

    def test_application_control_migration_is_additive_and_disabled_by_default(self):
        name = "20261109150000_application_control"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertEqual(sql.count(b"CREATE TABLE "), 3)
        for table in (b"ApplicationControl", b"ApplicationIncident", b"ApplicationEvent"):
            self.assertIn(b'CREATE TABLE "' + table + b'"', sql)
        self.assertIn(b'"enabled" BOOLEAN NOT NULL DEFAULT false', sql)
        for statement in (b"DROP ", b"ALTER ", b"DELETE FROM ", b'UPDATE "'):
            self.assertNotIn(statement, sql)

    def test_community_messages_migration_only_adds_tables_and_constraints(self):
        name = "20261104120000_community_messages"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertIn(b'CREATE TABLE "CommunityConversation"', sql)
        self.assertIn(b'CREATE TABLE "CommunityMessage"', sql)
        self.assertIn(b'FOREIGN KEY ("participantOneId") REFERENCES "User"("id")', sql)
        self.assertIn(b'FOREIGN KEY ("participantTwoId") REFERENCES "User"("id")', sql)
        self.assertIn(b'FOREIGN KEY ("conversationId") REFERENCES "CommunityConversation"("id")', sql)
        self.assertIn(b'FOREIGN KEY ("senderId") REFERENCES "User"("id")', sql)
        self.assertNotIn(b"\nDROP ", sql.upper())
        self.assertNotIn(b"\nDELETE FROM ", sql.upper())
        self.assertNotIn(b"\nUPDATE ", sql.upper())

    def test_community_publications_migration_only_adds_tables_and_constraints(self):
        name = "20261105090000_community_project_publications"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertIn(b'CREATE TABLE "CommunityProjectPublication"', sql)
        self.assertIn(b'CREATE TABLE "CommunityMedia"', sql)
        self.assertIn(b'FOREIGN KEY ("projectId") REFERENCES "Project"("id")', sql)
        self.assertIn(b'FOREIGN KEY ("publicationId") REFERENCES "CommunityProjectPublication"("id")', sql)
        self.assertNotIn(b"DROP ", sql.upper())
        self.assertNotIn(b"DELETE FROM ", sql.upper())
        self.assertNotIn(b"UPDATE \"", sql.upper())
        self.assertNotIn(b"ALTER TABLE \"PROJECT\"", sql.upper())
        self.assertNotIn(b"ALTER TABLE \"USER\"", sql.upper())

    def test_community_bots_migration_is_private_by_default_and_atomic(self):
        name = "20261101110000_community_bots"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertTrue(sql.startswith(b"BEGIN;\n"))
        self.assertTrue(sql.endswith(b"COMMIT;\n"))
        self.assertIn(b'ADD COLUMN "isPublic" BOOLEAN NOT NULL DEFAULT false', sql)
        self.assertIn(b'UPDATE "BotDefinition" SET "isOfficial" = true;', sql)
        self.assertIn(b'CREATE TABLE "CustomBotElement"', sql)
        self.assertIn(b'ON DELETE RESTRICT ON UPDATE CASCADE', sql)
        self.assertIn(b'UNIQUE INDEX "BotDefinition_userId_sourceDefinitionId_key"', sql)
        self.assertNotIn(b"DROP ", sql)
        self.assertNotIn(b"DELETE FROM ", sql)

    def test_workspace_automation_migration_only_adds_private_account_preferences(self):
        name = "20261101130000_workspace_automation"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertEqual(sql.strip(), b'ALTER TABLE "User"\nADD COLUMN "workspaceAutomation" JSONB NOT NULL DEFAULT \'{}\'::jsonb;')

    def test_account_roles_and_soft_deletes_migration_is_additive(self):
        name = "20261101150000_account_roles_and_soft_deletes"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertTrue(sql.startswith(b"BEGIN;\n"))
        self.assertTrue(sql.endswith(b"COMMIT;\n"))
        self.assertIn(b'CREATE TYPE "UserRole" AS ENUM', sql)
        self.assertIn(b'ADD COLUMN "role" "UserRole" NOT NULL DEFAULT \'USER\'', sql)
        for table in (b'"BotDefinition"', b'"Project"', b'"Team"'):
            self.assertIn(b'ALTER TABLE ' + table + b' ADD COLUMN "deletedAt"', sql)
        self.assertNotIn(b"DROP ", sql)
        self.assertNotIn(b"DELETE FROM ", sql)

    def test_bot_catalog_availability_migration_is_reviewed_and_additive(self):
        name = "20261102170000_bot_catalog_availability"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertIn(b'CREATE TABLE "BotCatalogAvailability"', sql)
        self.assertIn(b'"overrides" JSONB NOT NULL DEFAULT', sql)
        self.assertIn(b"VALUES ('global', '{}'::jsonb, NOW());", sql)
        self.assertNotIn(b"DROP ", sql)
        self.assertNotIn(b"DELETE FROM ", sql)

        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            migration = root / "prisma/migrations" / name
            migration.mkdir(parents=True)
            (migration / "migration.sql").write_bytes(sql)
            with patch.object(control, "APP", root), patch.object(control, "psql", return_value=""):
                self.assertEqual(control.pending_migrations(), [name])

    def test_complete_plan_token_migration_matches_reviewed_checksum(self):
        name = "20261028090000_ai_complete_plan_tokens"
        migration = control.APP / "prisma/migrations" / name / "migration.sql"
        sql = migration.read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertTrue(sql.startswith(b"BEGIN;"))
        self.assertTrue(sql.endswith(b"COMMIT;\n"))
        self.assertIn(b'CHECK ("outputTokenLimit" BETWEEN 256 AND 32768)', sql)

    def test_bot_template_configuration_migration_is_additive_and_atomic(self):
        name = "20261030020000_bot_template_configuration"
        migration = control.APP / "prisma/migrations" / name / "migration.sql"
        sql = migration.read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertTrue(sql.startswith(b"BEGIN;\n"))
        self.assertTrue(sql.endswith(b"COMMIT;\n"))
        self.assertIn(b'ADD COLUMN "template" JSONB NOT NULL DEFAULT', sql)
        self.assertIn(b'CREATE TABLE "BotDefinitionVersion"', sql)
        self.assertIn(b'ON DELETE CASCADE', sql)
        self.assertNotIn(b'DROP ', sql)

    def test_project_research_sources_migration_is_reviewed_and_additive(self):
        name = "20261030100000_project_research_sources"
        migration = control.APP / "prisma/migrations" / name / "migration.sql"
        sql = migration.read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertTrue(sql.startswith(b"BEGIN;\n"))
        self.assertTrue(sql.endswith(b"COMMIT;\n"))
        self.assertIn(b'CREATE TABLE "ProjectResearchSource"', sql)
        self.assertIn(b'ON DELETE RESTRICT ON UPDATE CASCADE', sql)
        self.assertNotIn(b"DROP ", sql)

    def test_bot_quality_feedback_migration_is_reviewed_and_additive(self):
        name = "20261030200000_bot_quality_feedback"
        migration = control.APP / "prisma/migrations" / name / "migration.sql"
        sql = migration.read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertTrue(sql.startswith(b"BEGIN;\n"))
        self.assertTrue(sql.endswith(b"COMMIT;\n"))
        for table in ("BotProfileMetric", "BotTaskUsage", "BotTaskFeedback"):
            self.assertIn(f'CREATE TABLE "{table}"'.encode(), sql)
        self.assertIn(b'"taskKey" VARCHAR(64) NOT NULL', sql)
        self.assertNotIn(b"DROP ", sql)
        self.assertNotIn(b"DELETE FROM ", sql)
        self.assertNotIn(b"UPDATE ", sql.replace(b"ON UPDATE CASCADE", b""))

    def test_build_failure_does_not_stop_running_application(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            with patch.object(control, "BACKUPS", root), \
                    patch.object(control, "OPS", root), \
                    patch.object(control, "run") as run, \
                    patch.object(control, "wait_healthy"), \
                    patch.object(control, "pending_migrations", return_value=[]), \
                    patch.object(control, "current_images", return_value={
                        "api": "api:old", "worker": "worker:old"}), \
                    patch.object(control, "snapshot_sources", return_value=root / "source"), \
                    patch.object(control, "build", side_effect=RuntimeError("build failed")):
                with self.assertRaisesRegex(RuntimeError, "build failed"):
                    control.restart()
                self.assertFalse(any("stop" in call.args[0] for call in run.call_args_list))

    def test_per_action_limits_migration_matches_reviewed_checksum(self):
        name = "20261028170000_openai_per_action_limits"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertTrue(sql.startswith(b"BEGIN;"))
        self.assertTrue(sql.endswith(b"COMMIT;\n"))
        for field in ("chatActionLimitMicros", "pdfActionLimitMicros", "analysisActionLimitMicros"):
            self.assertIn(f'"{field}" BETWEEN 0 AND 10000000'.encode(), sql)
        self.assertIn(b'DROP COLUMN "monthlyBudgetMicros"', sql)
        self.assertIn(b'DROP COLUMN "monthlyCallLimit"', sql)

    def test_analysis_reservation_migration_only_relaxes_legacy_cap(self):
        name = "20261110220000_remove_legacy_analysis_reservation_cap"
        sql = (control.APP / "prisma/migrations" / name / "migration.sql").read_bytes()
        self.assertEqual(hashlib.sha256(sql).hexdigest(), control.APPROVED_MIGRATIONS[name])
        self.assertTrue(sql.startswith(b"BEGIN;\n"))
        self.assertTrue(sql.endswith(b"COMMIT;\n"))
        self.assertIn(b'DROP CONSTRAINT "AiAnalysis_limits_check"', sql)
        self.assertIn(b'ADD CONSTRAINT "AiAnalysis_limits_check" CHECK', sql)
        self.assertIn(b'"reservedCostMicros" >= 0', sql)
        self.assertIn(b'"estimatedCostMicros" BETWEEN 0 AND "reservedCostMicros"', sql)
        self.assertIn(b'"inputFingerprint" ~ \'^[a-f0-9]{64}$\'', sql)
        for forbidden in (b"10000000", b"DROP TABLE", b"DROP COLUMN", b"DELETE FROM", b"UPDATE "):
            self.assertNotIn(forbidden, sql)
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            migration = root / "prisma/migrations" / name
            migration.mkdir(parents=True)
            (migration / "migration.sql").write_bytes(sql)
            with patch.object(control, "APP", root), patch.object(control, "psql", return_value=""):
                self.assertEqual(control.pending_migrations(), [name])

    def test_stop_does_not_remove_containers_or_volumes(self):
        with tempfile.TemporaryDirectory() as temp, \
                patch.object(control, "OPS", Path(temp)), \
                patch.object(control, "run") as run, \
                patch.object(control, "task_runner") as worker, \
                patch.object(control, "inspect", return_value=[{"State": {"Running": False}}]):
            control.stop()
            self.assertTrue((Path(temp) / "intentionally-stopped").exists())
            worker.assert_called_once_with("stop")
            commands = [call.args[0] for call in run.call_args_list]
            self.assertEqual(commands[-1][-1], control.DB)
            self.assertTrue(all(command[:2] == ["docker", "stop"] for command in commands))
            self.assertFalse(any(control.PROXY in command for command in commands))

    def test_deployment_preserves_live_sdk_flag_instead_of_stale_env_file(self):
        for enabled in ("true", "false"):
            with self.subTest(enabled=enabled), patch.object(control, "inspect", return_value=[
                    {"Config": {"Env": ["SDK_TASK_EXECUTION_ENABLED=" + enabled]}}]):
                env = control.deployment_env({"api": "api:next", "worker": "worker:next"})
                self.assertEqual(env["CCC_SDK_TASK_EXECUTION_ENABLED"], enabled)

    def test_task_runner_lifecycle_is_optional_but_not_silently_ignored(self):
        with tempfile.TemporaryDirectory() as temp:
            unit = Path(temp) / "runner.service"
            with patch.object(control, "TASK_RUNNER_UNIT", unit), patch.object(control, "run") as run:
                control.task_runner("stop")
                run.assert_not_called()
                unit.touch()
                control.task_runner("stop")
                run.assert_called_once_with(["systemctl", "stop", control.TASK_RUNNER_SERVICE])
                run.side_effect = subprocess.CalledProcessError(1, ["systemctl"])
                with self.assertRaises(subprocess.CalledProcessError):
                    control.task_runner("start")

    def test_sdk_ready_wait_requires_fresh_compatible_heartbeat(self):
        with patch.object(control, "TASK_RUNNER_UNIT") as unit, \
                patch.object(control, "inspect", return_value=[
                    {"Config": {"Env": ["SDK_TASK_EXECUTION_ENABLED=true"]}}]), \
                patch.object(control, "run") as run, \
                patch.object(control, "psql", side_effect=["0\n", "1\n"]) as sql, \
                patch.object(control.time, "sleep"):
            unit.is_file.return_value = True
            control.wait_task_runner()
        self.assertEqual(run.call_count, 2)
        query = sql.call_args.args[0]
        self.assertIn("task-run:ready", query)
        self.assertIn("local-runtime-v2", query)
        self.assertIn("90 seconds", query)
        self.assertIn('">=', query.replace(" ", ""))

    def test_sdk_ready_wait_retries_while_service_is_restarting(self):
        with patch.object(control, "TASK_RUNNER_UNIT") as unit, \
                patch.object(control, "inspect", return_value=[
                    {"Config": {"Env": ["SDK_TASK_EXECUTION_ENABLED=true"]}}]), \
                patch.object(control, "run", side_effect=[
                    subprocess.CalledProcessError(3, ["systemctl"]),
                    None,
                    None,
                ]) as run, \
                patch.object(control, "psql", side_effect=["0\n", "1\n"]) as sql, \
                patch.object(control.time, "sleep"):
            unit.is_file.return_value = True
            control.wait_task_runner()
        self.assertEqual(run.call_count, 3)
        self.assertEqual(sql.call_count, 2)

    def test_restart_builds_snapshot_preserves_sdk_and_clears_old_hot_api(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            backups = root / "backups"
            backups.mkdir()
            state = root / "current-release.json"
            state.write_text(json.dumps({
                "release": "old-hot", "apiContainer": "old-hot-api",
                "apiUpstream": "old-hot-api:3000", "retiredApis": ["retired-api"],
                "migrationsApplied": ["existing-migration"],
                "sdkTaskRunnerService": control.TASK_RUNNER_SERVICE,
            }))
            control.select_api("old-hot-api")
            images = {"api": "api:new", "worker": "worker:new"}
            timeline = Mock()
            with patch.object(control, "BACKUPS", backups), \
                    patch.object(control, "OPS", root), \
                    patch.object(control, "run") as run, \
                    patch.object(control, "wait_healthy"), \
                    patch.object(control, "pending_migrations", return_value=[]) as pending, \
                    patch.object(control, "current_images", return_value={
                        "api": "api:old", "worker": "worker:old"}), \
                    patch.object(control, "snapshot_sources", return_value=root / "source"), \
                    patch.object(control, "build", return_value=(images, "migrator:new")) as build, \
                    patch.object(control, "database_backup") as backup, \
                    patch.object(control, "table_counts", return_value={"public.User": "3"}), \
                    patch.object(control, "expected_migration_counts", return_value={"public.User": "3"}), \
                    patch.object(control, "apply_images") as apply, \
                    patch.object(control, "normalize_proxy"), \
                    patch.object(control, "task_runner") as worker, \
                    patch.object(control, "wait_task_runner") as ready, \
                    patch.object(control, "verify") as verify, \
                    patch.object(control.time, "sleep"):
                for name, mock in (("worker", worker), ("backup", backup),
                                   ("apply", apply), ("ready", ready), ("verify", verify)):
                    timeline.attach_mock(mock, name)
                control.restart()
            self.assertEqual(build.call_args.args[2], root / "source")
            pending.assert_called_once_with(root / "source")
            self.assertEqual(worker.call_args_list[0].args, ("stop",))
            self.assertEqual(worker.call_args_list[1].args, ("start",))
            calls = [call[0] for call in timeline.mock_calls]
            self.assertEqual(calls, [
                "backup", "worker", "backup", "apply", "worker", "ready", "verify", "verify",
            ])
            commands = [call.args[0] for call in run.call_args_list]
            self.assertFalse(any(command[:2] == ["docker", "stop"] and
                                 control.PROXY in command for command in commands))
            deployed = json.loads(state.read_text())
            self.assertEqual(deployed["apiContainer"], control.DEFAULT_API)
            self.assertEqual(deployed["apiUpstream"], control.DEFAULT_UPSTREAM)
            self.assertEqual(deployed["retiredApis"], [])
            self.assertEqual(deployed["migrationsApplied"], ["existing-migration"])
            self.assertEqual(deployed["sdkTaskRunnerService"], control.TASK_RUNNER_SERVICE)

    def test_empty_or_invalid_dump_is_not_promoted(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            with patch.object(subprocess, "run", return_value=subprocess.CompletedProcess(
                    [], 0, stdout=b"")):
                with self.assertRaisesRegex(RuntimeError, "backup is empty"):
                    control.database_backup(directory)
            self.assertFalse((directory / "database.dump").exists())
            self.assertTrue((directory / "database.dump.partial").exists())

    def test_incomplete_flutter_bundle_never_reaches_docker_build(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            directory = root / "release"
            directory.mkdir()
            with patch.object(control, "APP", root), patch.object(control, "run") as run:
                with self.assertRaisesRegex(RuntimeError, "Flutter build is incomplete"):
                    control.build("test", directory)
                self.assertFalse(any("docker" in call.args[0] for call in run.call_args_list))
            flutter_commands = [
                call.args[0][2]
                for call in run.call_args_list
                if call.args[0][:2] == ["sh", "-c"]
            ]
            analyze = next(command for command in flutter_commands
                           if "flutter analyze" in command)
            tests = next(command for command in flutter_commands
                         if "flutter test" in command)
            self.assertIn("workspace_projects_page.dart", analyze)
            self.assertIn("test/live_workspace_projects_test.dart", analyze)
            self.assertIn("test/live_workspace_projects_test.dart", tests)

    def test_web_reload_builds_only_cached_api_image_and_preserves_flutter_cache(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            web = root / "mobile/build/web"
            web.mkdir(parents=True)
            flutter_cache = root / "mobile/.dart_tool/flutter_build"
            flutter_cache.mkdir(parents=True)
            cache_marker = flutter_cache / "keep"
            cache_marker.write_text("cached")
            directory = root / "release"
            directory.mkdir()

            def fake_run(args, **kwargs):
                if args[0] == "git":
                    output = b"commit\n" if args[1] == "rev-parse" else b""
                    return subprocess.CompletedProcess(args, 0, stdout=output)
                if kwargs.get("user"):
                    for resource in ("index.html", *control.WEB_RESOURCES):
                        path = web / resource
                        path.parent.mkdir(parents=True, exist_ok=True)
                        path.write_bytes(b"built")
                    return subprocess.CompletedProcess(args, 0, stdout=b"")
                return subprocess.CompletedProcess(args, 0, stdout=b"")

            with patch.object(control, "APP", root), \
                    patch.object(control, "run", side_effect=fake_run) as run:
                image = control.build_web_api("vps-web-test", directory)

            self.assertEqual(image, "copilot-control-center:vps-web-test")
            self.assertEqual(cache_marker.read_text(), "cached")
            calls = [call.args[0] for call in run.call_args_list]
            flutter = [call for call in run.call_args_list
                       if call.args[0][:2] == ["sh", "-c"]]
            self.assertEqual(len(flutter), 2)
            self.assertIn("flutter pub get --offline --enforce-lockfile", flutter[0].args[0][2])
            self.assertIn("flutter build web --release --no-pub", flutter[1].args[0][2])
            for call in flutter:
                self.assertTrue(call.kwargs["user"])
                self.assertEqual(call.kwargs["cwd"], root)
            docker_builds = [call for call in calls if call[:2] == ["docker", "build"]]
            self.assertEqual(len(docker_builds), 1)
            self.assertIn("runtime", docker_builds[0])
            self.assertFalse(any("sdk-worker" in call for call in calls))
            self.assertEqual(
                json.loads((web / "deployment.json").read_text())["release"],
                "vps-web-test")
            self.assertEqual(
                set(json.loads((directory / "asset-hashes.json").read_text())),
                set(control.WEB_RESOURCES))

    def test_reload_switches_ready_candidate_and_preserves_jobs_worker_and_migrations(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            backups = root / "backups/releases"
            backups.mkdir(parents=True)
            ops = root / "operations"
            ops.mkdir()
            release_state = ops / "current-release.json"
            release_state.write_text(json.dumps({
                "release": "previous",
                "api": "api:previous",
                "worker": "worker:unchanged",
                "migrationsApplied": ["reviewed-migration"],
            }))
            with patch.object(control, "BACKUPS", backups), \
                    patch.object(control, "OPS", ops), \
                    patch.object(control, "wait_healthy"), \
                    patch.object(control, "current_images", return_value={
                        "api": "api:previous", "worker": "worker:unchanged"}), \
                    patch.object(control, "snapshot_sources", return_value=root / "snapshot"), \
                    patch.object(control, "build_web_api", return_value="api:next"), \
                    patch.object(control, "validate_configuration"), \
                    patch.object(control, "validate_hot_schema"), \
                    patch.object(control, "run") as run, \
                    patch.object(control, "deployment_control", return_value={"paused": True}) as lifecycle, \
                    patch.object(control, "create_candidate") as create, \
                    patch.object(control, "wait_candidate") as ready, \
                    patch.object(control, "switch_proxy") as switch, \
                    patch.object(control, "retire_idle", return_value=[control.DEFAULT_API]), \
                    patch.object(control, "database_backup") as backup, \
                    patch.object(control, "migrate") as migrate, \
                    patch.object(control, "pending_migrations", return_value=[]) as migrations, \
                    patch.object(control, "verify") as verify:
                events = Mock()
                for name, mock in (("create", create), ("ready", ready), ("switch", switch),
                                   ("control", lifecycle), ("verify", verify)):
                    events.attach_mock(mock, name)
                control.reload()

            backup.assert_not_called()
            migrate.assert_not_called()
            migrations.assert_called_once_with(root / "snapshot")
            updated = json.loads(release_state.read_text())
            self.assertEqual(updated["api"], "api:next")
            self.assertEqual(updated["worker"], "worker:unchanged")
            self.assertEqual(updated["migrationsApplied"], ["reviewed-migration"])
            candidate = updated["apiContainer"]
            create.assert_called_once()
            ready.assert_called_once_with(candidate)
            switch.assert_called_once_with(control.DEFAULT_UPSTREAM, candidate + ":3000")
            self.assertEqual(lifecycle.call_args_list[-1].args, (candidate, "resume"))
            self.assertIn(control.DEFAULT_API, updated["retiredApis"])
            self.assertFalse(any("stop" in call.args[0] for call in run.call_args_list))
            names = [call[0] for call in events.mock_calls]
            self.assertLess(names.index("ready"), names.index("switch"))
            self.assertLess(names.index("switch"), names.index("verify"))
            self.assertLess(names.index("verify"), len(names) - 1)

    def test_scanner_config_refresh_reuses_active_image_and_preserves_release(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            backups = root / "backups"
            backups.mkdir()
            ops = root / "operations"
            ops.mkdir()
            state = ops / "current-release.json"
            current = {
                "release": "previous", "api": "api:previous", "worker": "worker:unchanged",
                "backup": "/existing/backup", "migrationsApplied": ["reviewed"],
            }
            state.write_text(json.dumps(current))
            with patch.object(control, "BACKUPS", backups), \
                    patch.object(control, "OPS", ops), \
                    patch.object(control, "wait_healthy"), \
                    patch.object(control, "current_images", return_value={"api": "api:previous", "worker": "worker:unchanged"}), \
                    patch.object(control, "snapshot_sources") as snapshot, \
                    patch.object(control, "build_web_api") as build, \
                    patch.object(control, "pending_migrations") as migrations, \
                    patch.object(control, "validate_configuration"), \
                    patch.object(control, "run"), \
                    patch.object(control, "deployment_control", return_value={"paused": True}), \
                    patch.object(control, "create_candidate") as create, \
                    patch.object(control, "wait_candidate"), \
                    patch.object(control, "switch_proxy"), \
                    patch.object(control, "retire_idle", return_value=[]), \
                    patch.object(control, "verify") as verify:
                control.reload(config_only=True)
            snapshot.assert_not_called()
            build.assert_not_called()
            migrations.assert_not_called()
            self.assertEqual(create.call_args.args[0], "api:previous")
            verify.assert_called_once_with("previous", candidate_ready=True)
            updated = json.loads(state.read_text())
            for key in ("release", "api", "worker", "backup", "migrationsApplied"):
                self.assertEqual(updated[key], current[key])
            self.assertNotEqual(updated["apiContainer"], control.DEFAULT_API)

    def test_reload_refuses_approved_pending_migrations_and_directs_to_restart(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            backups = root / "backups/releases"
            backups.mkdir(parents=True)
            ops = root / "operations"
            ops.mkdir()
            state = {
                "release": "previous",
                "api": "api:previous",
                "worker": "worker:previous",
                "migrationsApplied": [],
            }
            (ops / "current-release.json").write_text(json.dumps(state))
            migration = "20261104120000_community_messages"
            with patch.object(control, "BACKUPS", backups), \
                    patch.object(control, "OPS", ops), \
                    patch.object(control, "wait_healthy"), \
                    patch.object(control, "deployment_control", return_value={"paused": True}), \
                    patch.object(control, "current_images", return_value={
                        "api": "api:previous", "worker": "worker:previous"}), \
                    patch.object(control, "snapshot_sources", return_value=root / "snapshot"), \
                    patch.object(control, "pending_migrations", return_value=[migration]), \
                    patch.object(control, "build_web_api") as build, \
                    patch.object(control, "inspect_candidate", return_value=[]):
                with self.assertRaisesRegex(
                        RuntimeError,
                        "Hot Reload does not run schema migrations.*Restart"):
                    control.reload()
            build.assert_not_called()
            self.assertEqual(
                json.loads((ops / "current-release.json").read_text()), state)

    def test_reload_failure_restores_proxy_and_resumes_previous_without_killing_candidate_jobs(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            ops = root / "ops"
            ops.mkdir()
            state = {"release": "old", "api": "api:old", "worker": "worker:old"}
            control.atomic_json(ops / "current-release.json", state)
            with patch.object(control, "BACKUPS", root), \
                    patch.object(control, "OPS", ops), \
                    patch.object(control, "wait_healthy"), \
                    patch.object(control, "current_images", return_value=state), \
                    patch.object(control, "snapshot_sources", return_value=root), \
                    patch.object(control, "pending_migrations", return_value=[]), \
                    patch.object(control, "build_web_api", return_value="api:new"), \
                    patch.object(control, "validate_configuration"), \
                    patch.object(control, "validate_hot_schema"), \
                    patch.object(control, "run") as run, \
                    patch.object(control, "deployment_control", return_value={"paused": True}) as lifecycle, \
                    patch.object(control, "create_candidate"), \
                    patch.object(control, "wait_candidate"), \
                    patch.object(control, "switch_proxy") as switch, \
                    patch.object(control, "inspect_candidate", return_value=[{}]), \
                    patch.object(control, "inspect", return_value=[{"State": {"Running": True}}]), \
                    patch.object(control, "retire_idle", side_effect=lambda names: names), \
                    patch.object(control, "verify", side_effect=RuntimeError("verification failed")):
                with self.assertRaisesRegex(RuntimeError, "verification failed"):
                    control.reload()
            self.assertEqual(switch.call_count, 2)
            self.assertEqual(switch.call_args.args[1], control.DEFAULT_UPSTREAM)
            self.assertIn((control.DEFAULT_API, "resume"),
                          [call.args for call in lifecycle.call_args_list])
            self.assertEqual(control.API, control.DEFAULT_API)
            restored = json.loads((ops / "current-release.json").read_text())
            self.assertEqual(restored["release"], "old")
            self.assertEqual(len(restored["retiredApis"]), 1)
            self.assertFalse(any("stop" in call.args[0] for call in run.call_args_list))

    def test_retirement_never_stops_busy_generation(self):
        with patch.object(control, "inspect", return_value=[{"State": {"Running": True}}]), \
                patch.object(control, "deployment_control", side_effect=[
                    {"draining": True, "idle": False}, {"draining": True, "idle": True}]), \
                patch.object(control, "run") as run:
            self.assertEqual(control.retire_idle(["busy", "idle"]), ["busy"])
        commands = [call.args[0] for call in run.call_args_list]
        self.assertEqual(commands[-1], ["docker", "stop", "--timeout", "-1", "idle"])
        self.assertFalse(any("busy" in command for command in commands))

    def test_hot_reload_rejects_schema_drift_even_without_a_pending_migration(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "prisma").mkdir()
            (root / "prisma/schema.prisma").write_text("new schema")
            with patch.object(control, "run", return_value=subprocess.CompletedProcess(
                    [], 0, stdout=b"old schema")):
                with self.assertRaisesRegex(RuntimeError, "Prisma schema changed"):
                    control.validate_hot_schema(root)

    def test_legacy_api_is_not_stopped_or_built_by_reload(self):
        with patch.object(control, "wait_healthy"), \
                patch.object(control, "deployment_control", side_effect=RuntimeError("legacy API")), \
                patch.object(control, "snapshot_sources") as snapshot, \
                patch.object(control, "run") as run:
            with self.assertRaisesRegex(RuntimeError, "legacy API"):
                control.reload()
        snapshot.assert_not_called()
        run.assert_not_called()

    def test_candidate_keeps_secrets_private_and_starts_in_persistent_standby(self):
        active = {
            "Mounts": [],
            "NetworkSettings": {"Networks": {"ccc-staging_data": {}, "ccc-staging-edge": {}}},
            "Config": {"Image": "api:old", "Env": ["DATABASE_URL=private-url", "APP_ENCRYPTION_KEY=private-key"]},
        }
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            captured = {}

            def fake_run(args, **kwargs):
                if "config" in args:
                    return subprocess.CompletedProcess(args, 0, stdout=json.dumps({
                        "services": {"api": {"environment": {
                            "VIRUSTOTAL_API_KEY": "test-scanner-key",
                            "VIRUSTOTAL_REQUESTS_PER_MINUTE": "4",
                            "OPENROUTER_API_KEY": "synthetic-router-key",
                            "OPENROUTER_MANAGEMENT_KEY": "synthetic-management-key",
                            "AI_ENABLED": "true",
                        }}},
                    }).encode())
                if args[:2] == ["docker", "create"]:
                    env_file = Path(args[args.index("--env-file") + 1])
                    captured["environment"] = env_file.read_text()
                    captured["command"] = args
                return subprocess.CompletedProcess(args, 0, stdout=b"")

            with patch.object(control, "inspect", return_value=[active]), \
                    patch.object(control, "release_state", return_value={"worker": "worker:unchanged"}), \
                    patch.object(control, "run", side_effect=fake_run):
                control.create_candidate("api:test", "candidate", directory)
            self.assertFalse((directory / "candidate.env").exists())
            self.assertIn("DEPLOYMENT_STANDBY=true\n", captured["environment"])
            self.assertIn("VIRUSTOTAL_API_KEY=test-scanner-key\n", captured["environment"])
            self.assertIn("VIRUSTOTAL_REQUESTS_PER_MINUTE=4\n", captured["environment"])
            self.assertIn("OPENROUTER_API_KEY=synthetic-router-key\n", captured["environment"])
            self.assertIn("OPENROUTER_MANAGEMENT_KEY=synthetic-management-key\n", captured["environment"])
            self.assertIn("AI_ENABLED=true\n", captured["environment"])
            self.assertIn("DEPLOYMENT_STATE_FILE=/deployment/state\n", captured["environment"])
            self.assertNotIn("private-key", " ".join(map(str, captured["command"])))
            self.assertNotIn("synthetic-router-key", " ".join(map(str, captured["command"])))
            self.assertNotIn("synthetic-management-key", " ".join(map(str, captured["command"])))
            self.assertEqual((directory / "deployment/state").read_text(), "standby\n")

    def test_candidate_preserves_the_optional_scanner_network_before_starting(self):
        active = {
            "Mounts": [],
            "NetworkSettings": {"Networks": {
                "ccc-staging_data": {}, "ccc-staging-edge": {}, "ccc-staging_antivirus": {},
            }},
            "Config": {"Env": []},
        }
        config = json.dumps({"services": {"api": {"environment": {}}}}).encode()
        with tempfile.TemporaryDirectory() as temp, \
                patch.object(control, "inspect", return_value=[active]), \
                patch.object(control, "release_state", return_value={"worker": "worker:unchanged"}), \
                patch.object(control, "run", return_value=subprocess.CompletedProcess(
                    [], 0, stdout=config)) as run:
            control.create_candidate("api:test", "candidate", Path(temp))
        commands = [call.args[0] for call in run.call_args_list]
        self.assertEqual(commands[-3:], [
            ["docker", "network", "connect", "ccc-staging-edge", "candidate"],
            ["docker", "network", "connect", "ccc-staging_antivirus", "candidate"],
            ["docker", "start", "candidate"],
        ])

    def test_candidate_still_rejects_missing_or_unrecognized_networks(self):
        for networks in [
            {"ccc-staging_data": {}},
            {"ccc-staging-edge": {}, "ccc-staging_antivirus": {}},
            {"ccc-staging_data": {}, "ccc-staging-edge": {}, "ccc-production_data": {}},
        ]:
            with self.subTest(networks=networks), \
                    patch.object(control, "inspect", return_value=[{
                        "Mounts": [], "NetworkSettings": {"Networks": networks},
                    }]), patch.object(control, "run") as run:
                with self.assertRaisesRegex(RuntimeError, "Unexpected API networks"):
                    control.create_candidate("api:test", "candidate", Path("/unused"))
                run.assert_not_called()

    def test_candidate_refuses_onlyoffice_callbacks_to_a_retiring_api(self):
        active = {
            "Mounts": [],
            "NetworkSettings": {"Networks": {"ccc-staging_data": {}, "ccc-staging-edge": {}}},
            "Config": {"Env": ["ONLYOFFICE_APP_URL=http://control-center-staging-api:3000"]},
        }
        with patch.object(control, "inspect", return_value=[active]), \
                patch.object(control, "run") as run:
            with self.assertRaisesRegex(RuntimeError, "ONLYOFFICE_APP_URL"):
                control.create_candidate("api:test", "candidate", Path("/unused"))
        run.assert_not_called()

    def test_proxy_switch_preserves_bind_inode_and_all_auth_upstreams(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "Caddyfile"
            original = ("reverse_proxy control-center-staging-api:3000\n"
                        "forward_auth control-center-staging-api:3000\n")
            path.write_text(original)
            inode = path.stat().st_ino
            with patch.object(control, "proxy_file", return_value=path), \
                    patch.object(control, "proxy_config") as configure:
                control.switch_proxy(control.DEFAULT_UPSTREAM, "candidate:3000")
            self.assertEqual(path.stat().st_ino, inode)
            self.assertEqual(path.read_text().count("candidate:3000"), 2)
            self.assertEqual(configure.call_count, 2)

    def test_proxy_reload_failure_restores_original_configuration(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "Caddyfile"
            original = "reverse_proxy control-center-staging-api:3000\n"
            path.write_text(original)
            with patch.object(control, "proxy_file", return_value=path), \
                    patch.object(control, "proxy_config", side_effect=[
                        None, subprocess.CalledProcessError(1, ["caddy"]), None]) as configure:
                with self.assertRaises(subprocess.CalledProcessError):
                    control.switch_proxy(control.DEFAULT_UPSTREAM, "candidate:3000")
            self.assertEqual(path.read_text(), original)
            self.assertEqual(configure.call_args.args, (original,))

    def test_snapshot_is_isolated_and_removes_deleted_sources_without_deleting_cache(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            directory = root / "release"
            directory.mkdir()
            (root / "src").mkdir()
            (root / "src/test.ts").write_text("before")
            files = b"src/test.ts\0"

            def fake_run(args, **kwargs):
                if args[:2] == ["git", "ls-files"]:
                    output = files
                elif args[:2] == ["git", "rev-parse"]:
                    output = b"commit\n"
                else:
                    output = b""
                return subprocess.CompletedProcess(args, 0, stdout=output)

            with patch.object(control, "APP", root), \
                    patch.object(control, "run", side_effect=fake_run):
                source = control.snapshot_sources(directory)
                (root / "src/test.ts").write_text("after")
                self.assertEqual((source / "src/test.ts").read_text(), "before")
                cache = source / "mobile/.dart_tool/cache"
                cache.parent.mkdir(parents=True)
                cache.write_text("keep")
                (root / "src/test.ts").unlink()
                files = b""
                control.snapshot_sources(directory)
                self.assertFalse((source / "src/test.ts").exists())
                self.assertEqual(cache.read_text(), "keep")

    def test_snapshot_rejects_concurrent_changes_before_building(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            directory = root / "release"
            directory.mkdir()
            (root / "source.ts").write_text("before")
            reads = 0

            def fake_run(args, **kwargs):
                nonlocal reads
                if args[:2] == ["git", "ls-files"]:
                    reads += 1
                    if reads == 2:
                        (root / "source.ts").write_text("after")
                    output = b"source.ts\0"
                elif args[:2] == ["git", "rev-parse"]:
                    output = b"commit\n"
                else:
                    output = b""
                return subprocess.CompletedProcess(args, 0, stdout=output)

            with patch.object(control, "APP", root), \
                    patch.object(control, "run", side_effect=fake_run):
                with self.assertRaisesRegex(RuntimeError, "Sources changed during snapshot"):
                    control.snapshot_sources(directory)

    def test_editor_must_reject_anonymous_access(self):
        def response(url):
            if url.endswith("/health/ready"):
                return b'{"status":"ok","database":"connected"}'
            if url == control.PUBLIC + "/":
                return b"flutter_bootstrap.js"
            return b"resource"

        with patch.object(control, "wait_healthy"), patch.object(control, "get", side_effect=response):
            with self.assertRaisesRegex(RuntimeError, "accessible without authentication"):
                control.verify()

    def test_release_verification_does_not_depend_on_mutable_working_build(self):
        release = "release"

        def response(url):
            if url.endswith("/health/ready"):
                return b'{"status":"ok","database":"connected"}'
            if url == control.PUBLIC + "/":
                return b"flutter_bootstrap.js"
            if url.endswith("/deployment.json"):
                return json.dumps({"release": release}).encode()
            if url.endswith("/editor/"):
                raise control.urllib.error.HTTPError(url, 401, "Unauthorized", {}, None)
            return b"deployed resource"

        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / release).mkdir()
            (root / release / "asset-hashes.json").write_text(json.dumps({
                name: hashlib.sha256(b"deployed resource").hexdigest()
                for name in control.WEB_RESOURCES
            }))
            with patch.object(control, "BACKUPS", root), \
                    patch.object(control, "APP", root / "nonexistent-worktree"), \
                    patch.object(control, "wait_healthy"), \
                    patch.object(control, "get", side_effect=response), \
                    patch.object(control, "inspect", return_value=[{"RestartCount": 0}]):
                control.verify(release)


if __name__ == "__main__":
    unittest.main()
