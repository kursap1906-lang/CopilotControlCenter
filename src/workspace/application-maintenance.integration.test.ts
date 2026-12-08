import assert from "node:assert/strict";
import test from "node:test";
import { createHash, randomUUID } from "node:crypto";
import Fastify from "fastify";
import { PrismaPg } from "@prisma/adapter-pg";
import { PrismaClient } from "../generated/prisma/client.ts";
import { encryptSecret } from "../security/secrets.ts";
import { ApiError } from "../http/errors.ts";
import { registerApplicationMaintenance } from "./application-maintenance.ts";
import { applicationReportSchema } from "./application-control.ts";
import { executionDataSchema, roadmapSchema } from "./team-execution-state.ts";
import { registerTeamExecution } from "./team-execution.ts";
import { copilotCapabilities } from "../github/copilot-provider.ts";
import { maintenanceReason } from "./application-maintenance.ts";
import { coordinationWindowOpen } from "../ai/coordination.ts";

test("maintenance API, durable reporting, scheduler, priorities and exact-SHA verification", async (context) => {
  const url = process.env.APPLICATION_CONTROL_TEST_DATABASE_URL;
  if (
    !url ||
    new URL(url).hostname !== "127.0.0.1" ||
    new URL(url).pathname !== "/ccc_maintenance_test"
  ) {
    throw new Error(
      "Use only the disposable local ccc_maintenance_test database.",
    );
  }
  const prisma = new PrismaClient({
    adapter: new PrismaPg({ connectionString: url }),
  });
  const user = await prisma.user.create({
    data: { displayName: `maintenance-${randomUUID()}` },
  });
  const stranger = await prisma.user.create({
    data: { displayName: `stranger-${randomUUID()}` },
  });
  const encryptionKey = Buffer.alloc(32, 3).toString("base64url");
  const account = await prisma.gitHubAccount.create({
    data: {
      userId: user.id,
      githubUserId: randomUUID(),
      login: "fixture",
      encryptedAccessToken: encryptSecret("synthetic-token", encryptionKey),
      scopes: ["repo"],
    },
  });
  const project = await prisma.project.create({
    data: {
      userId: user.id,
      name: "Maintenance fixture",
      repository: "fixture/maintenance",
      mainGithubAccountId: account.id,
      defaultBranch: "main",
    },
  });
  const team = await prisma.team.create({
    data: {
      userId: user.id,
      projectId: project.id,
      name: `maintainers-${randomUUID()}`,
      leaderProvider: "OPENAI",
    },
  });
  const botData = {
    userId: user.id,
    projectId: project.id,
    repositoryId: "123",
    repository: project.repository!,
    defaultBranch: "main",
    systemPrompt: "Maintain tested code.",
  };
  const leader = await prisma.bot.create({
    data: { ...botData, name: "Leader" },
  });
  const worker = await prisma.bot.create({
    data: { ...botData, name: "Developer" },
  });
  const root = await prisma.teamBot.create({
    data: { teamId: team.id, botId: leader.id },
  });
  await prisma.teamBot.create({
    data: { teamId: team.id, botId: worker.id, parentId: root.id },
  });
  const baseSha = "a".repeat(40);
  const fixedSha = "b".repeat(40);
  const baselineSha = "c".repeat(40);
  let evidenceIncident = "";
  let baselineConclusion = "failure";
  let fixedConclusion = "success";
  let actualFixedSha = fixedSha;
  let currentOccurrences = 1;
  const file = (value: unknown) => ({
    encoding: "base64",
    content: Buffer.from(JSON.stringify(value)).toString("base64"),
  });
  const fetcher: typeof fetch = async (input) => {
    const url = new URL(String(input));
    const path = url.pathname.replace("/repos/fixture/maintenance", "");
    if (path.startsWith("/git/ref/heads/"))
      return Response.json({ object: { sha: fixedSha } });
    if (path === "/actions/runs")
      return Response.json({
        workflow_runs: [
          {
            id: 2,
            head_sha: actualFixedSha,
            status: "completed",
            conclusion: fixedConclusion,
            html_url: "https://github.com/fixture/maintenance/actions/runs/2",
            path: ".github/workflows/test.yml",
            created_at: "2026-11-09T15:00:00Z",
          },
        ],
      });
    if (path.startsWith("/contents/.ccc/"))
      return Response.json(
        file({
          incidentId: evidenceIncident,
          occurrences: currentOccurrences,
          baselineRunId: 1,
          scenario: "Open document and click Save",
          expected: "Document remains available",
          testPath: "tests/save.test.ts",
        }),
      );
    if (path.startsWith("/contents/"))
      return Response.json({ sha: "d".repeat(40) });
    if (path.startsWith("/compare/")) return Response.json({ status: "ahead" });
    if (path === "/actions/runs/1")
      return Response.json({
        id: 1,
        head_sha: baselineSha,
        status: "completed",
        conclusion: baselineConclusion,
        html_url: "https://github.com/fixture/maintenance/actions/runs/1",
        path: ".github/workflows/test.yml",
        created_at: "2026-11-09T14:00:00Z",
      });
    if (/^\/actions\/runs\/[12]\/jobs$/.test(path))
      return Response.json({
        jobs: [
          {
            name: `ccc-reproduction-${evidenceIncident}`,
            status: "completed",
            conclusion: path.includes("/1/")
              ? baselineConclusion
              : fixedConclusion,
          },
        ],
      });
    throw new Error(`Unexpected GitHub request: ${path}`);
  };
  const app = Fastify();
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError)
      return reply.status(error.statusCode).send({ code: error.code });
    return reply
      .status(500)
      .send({ code: "UNEXPECTED", message: String(error) });
  });
  const starts: string[] = [];
  const runner = registerApplicationMaintenance(app, {
    prisma,
    authenticate: async (request) =>
      request.headers["x-stranger"] ? stranger.id : user.id,
    encryptionKey: () => encryptionKey,
    fetcher,
    workerEnabled: false,
    canRun: () => true,
    preview: async () => {
      throw new Error("Unexpected preview");
    },
    repair: async () => {
      throw new Error("Unexpected repair");
    },
    start: async (teamId, _userId, milestoneId, maintenance) => {
      starts.push(maintenance.incidentId);
      const execution = await prisma.teamExecution.create({
        data: {
          teamId,
          state: "START",
          data: executionDataSchema.parse({
            repository: project.repository,
            accountId: account.id,
            baseBranch: "main",
            baseSha,
            testBranch: "ccc/test",
            leaderBotId: leader.id,
            leaderBranch: "ccc/maintenance",
            leaderProvider: "OPENAI",
            milestoneId,
            maintenance,
            phase: "START",
            items: [],
            events: [],
          }),
        },
      });
      await prisma.applicationIncident.update({
        where: { id: maintenance.incidentId },
        data: {
          executionId: execution.id,
          status: "VERIFYING",
        },
      });
      return execution.id;
    },
  });
  context.after(async () => {
    await app.close();
    await prisma.$disconnect();
  });
  const path = `/api/workspace/projects/${project.id}/maintenance`;
  const ingest = `/api/application-control/${project.id}/events`;
  let token = "";
  let warningId = "";
  let criticalId = "";
  let featureId = "";
  const report = (title: string, severity: "MEDIUM" | "CRITICAL") =>
    applicationReportSchema.parse({
      schemaVersion: 1,
      eventId: randomUUID(),
      occurredAt: new Date().toISOString(),
      kind: severity === "MEDIUM" ? "WARNING" : "ERROR",
      severity,
      title,
      source: "fixture.save",
      message: "token=private-value",
      environment: "production",
      release: baseSha,
      reproduction: {
        steps: ["Open document", "Press Save"],
        expected: "Saved",
        actual: "HTTP 500",
      },
    });
  await context.test(
    "configuration is owner-scoped and validates the interval",
    async () => {
      assert.equal(
        (
          await app.inject({
            method: "GET",
            url: path,
            headers: { "x-stranger": "yes" },
          })
        ).statusCode,
        404,
      );
      assert.equal(
        (
          await app.inject({
            method: "PUT",
            url: path,
            payload: { enabled: true, teamId: team.id, intervalMinutes: 0 },
          })
        ).statusCode,
        400,
      );
      const saved = await app.inject({
        method: "PUT",
        url: path,
        payload: { enabled: true, teamId: team.id, intervalMinutes: 1440 },
      });
      assert.equal(saved.statusCode, 200, saved.body);
      const result = await app.inject({ method: "POST", url: `${path}/token` });
      assert.equal(result.statusCode, 200);
      token = result.json().token;
      assert.notEqual(
        (
          await prisma.applicationControl.findUniqueOrThrow({
            where: { projectId: project.id },
          })
        ).tokenHash,
        token,
      );
      await prisma.applicationControl.update({
        where: { projectId: project.id },
        data: { nextReviewAt: new Date(Date.now() + 86400000) },
      });
    },
  );
  await context.test(
    "every event is durable and duplicate network delivery is idempotent under concurrency",
    async () => {
      const warning = report("Warning on save", "MEDIUM");
      assert.equal(
        (await app.inject({ method: "POST", url: ingest, payload: warning }))
          .statusCode,
        401,
      );
      const results = await Promise.all(
        Array.from({ length: 8 }, () =>
          app.inject({
            method: "POST",
            url: ingest,
            payload: warning,
            headers: { authorization: `Bearer ${token}` },
          }),
        ),
      );
      assert.ok(
        results.every((result) => result.statusCode === 202),
        results.map((result) => result.body).join("\n"),
      );
      assert.equal(
        (
          await app.inject({
            method: "POST",
            url: ingest,
            payload: { ...warning, title: "Conflicting event" },
            headers: { authorization: `Bearer ${token}` },
          })
        ).statusCode,
        409,
      );
      warningId = results[0]!.json().incidentId;
      assert.equal(
        await prisma.applicationEvent.count({
          where: { projectId: project.id },
        }),
        1,
      );
      assert.equal(
        (
          await prisma.applicationIncident.findUniqueOrThrow({
            where: { id: warningId },
          })
        ).occurrences,
        1,
      );
      const next = await app.inject({
        method: "POST",
        url: ingest,
        payload: { ...warning, eventId: randomUUID() },
        headers: { authorization: `Bearer ${token}` },
      });
      assert.equal(next.json().incidentId, warningId);
      assert.equal(
        (
          await prisma.applicationIncident.findUniqueOrThrow({
            where: { id: warningId },
          })
        ).occurrences,
        2,
      );
      const exported = await app.inject({
        method: "GET",
        url: `${path}/reports.json?limit=1`,
      });
      assert.equal(exported.json().events.length, 1);
      assert.doesNotMatch(exported.body, /private-value/);
      assert.ok(exported.json().nextCursor);
      assert.equal(
        (
          await app.inject({
            method: "GET",
            url: `${path}/reports.json?after=${exported.json().nextCursor}`,
          })
        ).json().events.length,
        1,
      );
    },
  );
  await context.test(
    "critical reports bypass daily polling; ordinary warnings wait",
    async () => {
      await runner.tick(project.id);
      assert.equal(starts.length, 0);
      const critical = await app.inject({
        method: "POST",
        url: ingest,
        payload: report("Critical save failure", "CRITICAL"),
        headers: { authorization: `Bearer ${token}` },
      });
      criticalId = critical.json().incidentId;
      await runner.tick(project.id);
      assert.deepEqual(starts, [criticalId]);
      assert.equal(
        (
          await prisma.applicationIncident.findUniqueOrThrow({
            where: { id: warningId },
          })
        ).status,
        "OPEN",
      );
      assert.equal(
        (
          await prisma.applicationIncident.findUniqueOrThrow({
            where: { id: criticalId },
          })
        ).status,
        "VERIFYING",
      );
      const maintenance = await app.inject({ method: "GET", url: path });
      const criticalIncident = maintenance
        .json()
        .incidents.find((item: { id: string }) => item.id === criticalId);
      assert.equal(criticalIncident.maintenanceProgress.phase, "START");
      assert.equal(
        criticalIncident.maintenanceProgress.executionState,
        "START",
      );
    },
  );
  await context.test(
    "feature requests append to the current roadmap and do not interrupt active work",
    async () => {
      const bytes = Buffer.from("feature acceptance fixture");
      const attachment = await prisma.workspaceFile.create({
        data: {
          userId: user.id,
          projectId: project.id,
          filename: "acceptance.txt",
          sizeBytes: bytes.length,
          contentHash: createHash("sha256").update(bytes).digest("hex"),
          encryptedContent: encryptSecret(
            bytes.toString("base64"),
            encryptionKey,
          ),
        },
      });
      const foreign = await prisma.workspaceFile.create({
        data: {
          userId: stranger.id,
          filename: "foreign.txt",
          sizeBytes: bytes.length,
          contentHash: createHash("sha256").update(bytes).digest("hex"),
          encryptedContent: encryptSecret(
            bytes.toString("base64"),
            encryptionKey,
          ),
        },
      });
      const payload = {
        requestId: randomUUID(),
        title: "Export documents",
        description:
          "Add a CSV export without changing existing document data.",
        expectedBehavior: "Users can download a correctly formatted CSV.",
        acceptanceCriteria: "The CSV includes every document exactly once.",
        constraints: "Do not change existing document records.",
        fileIds: [attachment.id],
      };
      const invalidAttachment = await app.inject({
        method: "POST",
        url: `${path}/features`,
        payload: { ...payload, requestId: randomUUID(), fileIds: [foreign.id] },
      });
      assert.equal(invalidAttachment.statusCode, 400);
      const response = await app.inject({
        method: "POST",
        url: `${path}/features`,
        payload,
      });
      assert.equal(response.statusCode, 202, response.body);
      featureId = response.json().incidentId;
      assert.equal(
        (
          await app.inject({ method: "POST", url: `${path}/features`, payload })
        ).json().incidentId,
        featureId,
      );
      const feature = await prisma.applicationIncident.findUniqueOrThrow({
        where: { id: featureId },
      });
      assert.deepEqual(
        (feature.report as { attachments: unknown[] }).attachments,
        [
          {
            id: attachment.id,
            filename: attachment.filename,
            sizeBytes: attachment.sizeBytes,
            contentHash: attachment.contentHash,
          },
        ],
      );
      assert.equal(
        (feature.report as { specification: { acceptanceCriteria: string } })
          .specification.acceptanceCriteria,
        payload.acceptanceCriteria,
      );
      await runner.tick(project.id);
      assert.equal(starts.length, 1);
      const roadmap = roadmapSchema.parse(
        (await prisma.team.findUniqueOrThrow({ where: { id: team.id } }))
          .roadmap,
      );
      assert.ok(!roadmap.some((step) =>
        ["repository-analysis", "application-control"].includes(step.id),
      ));
      assert.ok(roadmap.some((step) => step.fields.applicationIncidentId === featureId));
      await prisma.applicationControl.update({
        where: { projectId: project.id },
        data: { nextReviewAt: new Date(0) },
      });
      await runner.tick(project.id);
      assert.equal(
        (
          await prisma.applicationIncident.findUniqueOrThrow({
            where: { id: warningId },
          })
        ).status,
        "QUEUED",
      );
      const control = await prisma.applicationControl.findUniqueOrThrow({
        where: { projectId: project.id },
      });
      assert.ok(control.lastReviewAt);
      assert.ok(control.nextReviewAt > new Date());
    },
  );
  await context.test(
    "verification rejects false positives and stale SHA, then resolves only after owner release",
    async () => {
      evidenceIncident = criticalId;
      const data = executionDataSchema.parse({
        repository: project.repository,
        accountId: account.id,
        baseBranch: "main",
        baseSha,
        testBranch: "ccc/test",
        leaderBotId: leader.id,
        leaderBranch: "ccc/maintenance",
        phase: "READY",
        items: [],
        events: [],
        preview: {
          sha: fixedSha,
          baseSha,
          requestedAt: new Date().toISOString(),
          success: true,
        },
      });
      baselineConclusion = "success";
      await assert.rejects(
        runner.verifyRelease(project.id, user.id, data),
        /odtworzenia/,
      );
      baselineConclusion = "failure";
      actualFixedSha = baseSha;
      await assert.rejects(
        runner.verifyRelease(project.id, user.id, data),
        /aktualnym SHA/,
      );
      actualFixedSha = fixedSha;
      fixedConclusion = "skipped";
      await assert.rejects(
        runner.verifyRelease(project.id, user.id, data),
        /aktualnym SHA/,
      );
      fixedConclusion = "success";
      await runner.verifyRelease(project.id, user.id, data);
      assert.equal(
        (
          await prisma.applicationIncident.findUniqueOrThrow({
            where: { id: criticalId },
          })
        ).status,
        "AWAITING_RELEASE",
      );
      await runner.completeRelease(project.id, baseSha);
      assert.equal(
        (
          await prisma.applicationIncident.findUniqueOrThrow({
            where: { id: criticalId },
          })
        ).status,
        "AWAITING_RELEASE",
      );
      await runner.completeRelease(project.id, fixedSha);
      assert.equal(
        (
          await prisma.applicationIncident.findUniqueOrThrow({
            where: { id: criticalId },
          })
        ).status,
        "RESOLVED",
      );
    },
  );
  await context.test(
    "recurrence reopens a resolved incident; disabling maintenance stops new dispatches",
    async () => {
      const result = await app.inject({
        method: "POST",
        url: ingest,
        payload: report("Critical save failure", "CRITICAL"),
        headers: { authorization: `Bearer ${token}` },
      });
      assert.equal(result.json().incidentId, criticalId);
      assert.equal(
        (
          await prisma.applicationIncident.findUniqueOrThrow({
            where: { id: criticalId },
          })
        ).status,
        "OPEN",
      );
      const disabled = await app.inject({
        method: "PUT",
        url: path,
        payload: { enabled: false, teamId: team.id, intervalMinutes: 60 },
      });
      assert.equal(disabled.statusCode, 200, disabled.body);
      await runner.tick(project.id);
      assert.equal(starts.length, 1);
      const rotated = await app.inject({
        method: "POST",
        url: `${path}/token`,
      });
      assert.notEqual(rotated.json().token, token);
      assert.equal(
        (
          await app.inject({
            method: "POST",
            url: ingest,
            payload: report("Late report", "MEDIUM"),
            headers: { authorization: `Bearer ${token}` },
          })
        ).statusCode,
        401,
      );
    },
  );
  await context.test(
    "real coordinator starts maintenance atomically, persists JSON and applies leader assignments",
    async () => {
      await prisma.teamExecution.updateMany({
        where: { teamId: team.id },
        data: { state: "RELEASED" },
      });
      const roadmap = roadmapSchema.parse(
        (await prisma.team.findUniqueOrThrow({ where: { id: team.id } }))
          .roadmap,
      );
      for (const step of roadmap.slice(0, 2)) step.status = "APPROVED";
      roadmap.push(
        roadmapSchema.parse([
          { id: "maintenance-real", title: "Real coordinator maintenance" },
        ])[0]!,
      );
      await prisma.team.update({ where: { id: team.id }, data: { roadmap } });
      let incident = await prisma.applicationIncident.update({
        where: { id: criticalId },
        data: {
          status: "QUEUED",
          plannedOccurrences: 2,
          milestoneId: "maintenance-real",
          executionId: null,
        },
      });
      const attachmentBytes = Buffer.from("image and document fixture");
      const attachment = await prisma.workspaceFile.create({
        data: {
          userId: user.id,
          projectId: project.id,
          filename: "design image.png",
          sizeBytes: attachmentBytes.length,
          contentHash: createHash("sha256")
            .update(attachmentBytes)
            .digest("hex"),
          encryptedContent: encryptSecret(
            attachmentBytes.toString("base64"),
            encryptionKey,
          ),
        },
      });
      incident = await prisma.applicationIncident.update({
        where: { id: incident.id },
        data: {
          report: {
            schemaVersion: 1,
            title: incident.title,
            attachments: [
              {
                id: attachment.id,
                filename: attachment.filename,
                sizeBytes: attachment.sizeBytes,
                contentHash: attachment.contentHash,
              },
            ],
          },
        },
      });
      await prisma.applicationControl.update({
        where: { projectId: project.id },
        data: { enabled: true },
      });
      const snapshots: unknown[] = [];
      const copiedAttachments: string[] = [];
      const coordinatorApp = Fastify();
      const coordinator = registerTeamExecution(
        coordinatorApp,
        {
          prisma,
          authenticate: async () => user.id,
          encryptionKey: () => encryptionKey,
          openAiEnabled: () => true,
          assertStart: async () => {
            throw new ApiError(
              409,
              "OUTSIDE_WORK_WINDOW",
              "Closed fixture calendar",
            );
          },
          fetcher: async (input, init) => {
            const path = new URL(String(input)).pathname;
            if (path.includes("/git/ref/heads/"))
              return Response.json({ object: { sha: baseSha } });
            if (path.includes("/contents/.ccc/maintenance/")) {
              if (init?.method !== "PUT")
                return Response.json({}, { status: 404 });
              const payload = JSON.parse(String(init.body)) as {
                content: string;
              };
              const bytes = Buffer.from(payload.content, "base64");
              if (path.endsWith(".json"))
                snapshots.push(JSON.parse(bytes.toString("utf8")));
              else {
                assert.equal(
                  bytes.toString("utf8"),
                  attachmentBytes.toString("utf8"),
                );
                copiedAttachments.push(path);
              }
              return Response.json({ commit: { sha: fixedSha } });
            }
            throw new Error(`Unexpected real-coordinator request: ${path}`);
          },
          copilotProvider: {
            capabilities: copilotCapabilities,
            launchTask: async () => {
              throw new Error("No external paid task in integration tests");
            },
            getTask: async (input) => ({
              id: input.taskId,
              state: "completed",
            }),
          },
        },
        false,
      );
      try {
        const id = await coordinator.startMaintenance(
          team.id,
          user.id,
          incident.milestoneId!,
          {
            incidentId: incident.id,
            occurrences: 2,
            critical: true,
            reason: maintenanceReason(incident),
          },
        );
        assert.equal(
          (
            await prisma.applicationIncident.findUniqueOrThrow({
              where: { id: criticalId },
            })
          ).executionId,
          id,
        );
        await assert.rejects(
          coordinator.startMaintenance(
            team.id,
            user.id,
            incident.milestoneId!,
            {
              incidentId: incident.id,
              occurrences: 2,
              critical: true,
              reason: maintenanceReason(incident),
            },
          ),
        );
        await coordinator.tick(id);
        const data = executionDataSchema.parse(
          (await prisma.teamExecution.findUniqueOrThrow({ where: { id } }))
            .data,
        );
        assert.equal(data.phase, "WORK", data.error);
        assert.equal(snapshots.length, 1);
        assert.equal(copiedAttachments.length, 1);
        assert.match(
          copiedAttachments[0]!,
          /attachments\/.+-design_image\.png$/,
        );
        assert.equal(
          (snapshots[0] as { report: { attachments: { path: string }[] } })
            .report.attachments[0]!.path,
          `.ccc/maintenance/${incident.id}/attachments/${attachment.id}-design_image.png`,
        );
        assert.doesNotMatch(JSON.stringify(snapshots), /private-value/);
        await prisma.aiBudgetPeriod.upsert({
          where: { month: "2026-11" },
          create: { month: "2026-11" },
          update: {},
        });
        const analysis = await prisma.aiAnalysis.create({
          data: {
            userId: user.id,
            teamId: team.id,
            projectId: project.id,
            kind: "TEAM_COORDINATION",
            status: "COMPLETED",
            requestKey: data.ownerRevision!.requestKey,
            inputFingerprint: "0".repeat(64),
            inputContext: { executionId: id },
            model: "gpt-5.4-mini",
            budgetMonth: "2026-11",
            result: {
              action: "plan",
              summary:
                "Reproduce the save failure, fix it and independently verify the same scenario.",
              tasks: [
                {
                  key: "fix",
                  botId: worker.id,
                  title: "Reproduce and repair saving",
                  description:
                    "Reproduce the document save failure with a regression test, preserve the failed run, repair the implementation and verify data is preserved.",
                  dependsOn: [],
                  priority: "NORMAL",
                  estimatedMinutes: 30,
                  acceptanceCriteria: [
                    "The original scenario passes without data loss.",
                    "Existing documents remain readable after migration.",
                  ],
                  fileScopes: [],
                },
                {
                  key: "verify",
                  botId: worker.id,
                  title: "Verify regression",
                  description:
                    "Independently verify the unchanged regression test against the repaired implementation, and record the real workflow run and SHA.",
                  dependsOn: ["fix"],
                  priority: "NORMAL",
                  estimatedMinutes: 15,
                  acceptanceCriteria: [
                    "The exact same reproduction test passes.",
                    "The earlier failed run and current SHA are documented.",
                  ],
                  fileScopes: [],
                },
              ],
            },
          },
        });
        data.ownerRevision!.analysisId = analysis.id;
        await prisma.teamExecution.update({ where: { id }, data: { data } });
        assert.equal(
          await coordinationWindowOpen(prisma, analysis, new Date()),
          true,
        );
        await prisma.applicationControl.update({
          where: { projectId: project.id },
          data: { enabled: false },
        });
        assert.equal(
          await coordinationWindowOpen(prisma, analysis, new Date()),
          false,
        );
        await coordinator.tick(id);
        assert.equal(
          await prisma.projectTask.count({
            where: { teamId: team.id, milestoneId: incident.milestoneId },
          }),
          0,
        );
        await prisma.applicationControl.update({
          where: { projectId: project.id },
          data: { enabled: true },
        });
        await coordinator.tick(id);
        const tasks = await prisma.projectTask.findMany({
          where: { teamId: team.id, milestoneId: incident.milestoneId },
          include: { prerequisites: true },
          orderBy: { createdAt: "asc" },
        });
        const saved = executionDataSchema.parse(
          (await prisma.teamExecution.findUniqueOrThrow({ where: { id } }))
            .data,
        );
        assert.equal(tasks.length, 2, saved.error);
        assert.ok(tasks.every((task) => task.priority === "URGENT"));
        assert.equal(tasks[1]!.prerequisites[0]!.dependsOnTaskId, tasks[0]!.id);
        assert.equal(saved.items.length, 2);
        assert.equal(saved.ownerRevision, undefined);
      } finally {
        await coordinator.stop();
        await coordinatorApp.close();
      }
    },
  );
});
