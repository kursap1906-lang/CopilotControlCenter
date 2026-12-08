import { randomUUID } from "node:crypto";
import type { FastifyInstance, FastifyRequest } from "fastify";
import { z } from "zod";
import type {
  ApplicationIncident,
  Prisma,
  PrismaClient,
} from "../generated/prisma/client.ts";
import { ApiError, parseRequest } from "../http/errors.ts";
import { createRandomToken, hashToken } from "../security/secrets.ts";
import { workspaceGitHubClient } from "./github.ts";
import { applicationControlBundle } from "./application-control-bundle.ts";
import {
  applicationReportSchema,
  incidentFingerprint,
  maintenanceSafety,
  redactControlText,
  sanitizeReport,
  severityPriority,
} from "./application-control.ts";
import {
  executionDataSchema,
  lockActiveTeam,
  roadmapSchema,
  shaSchema,
} from "./team-execution-state.ts";
import { taskFileScopePattern } from "./team-execution-state.ts";
import { coordinationFingerprint } from "../ai/coordination.ts";

export type MaintenanceStart = {
  incidentId: string;
  occurrences: number;
  critical: boolean;
  reason: string;
};
type Options = {
  prisma: PrismaClient;
  authenticate: (request: FastifyRequest, mutation: boolean) => Promise<string>;
  fetcher: typeof fetch;
  encryptionKey: () => string;
  start: (
    teamId: string,
    userId: string,
    milestoneId: string,
    maintenance: MaintenanceStart,
  ) => Promise<string>;
  preview: (
    teamId: string,
    userId: string,
    executionId: string,
  ) => Promise<void>;
  repair: (
    teamId: string,
    userId: string,
    executionId: string,
    reason: string,
  ) => Promise<void>;
  workerEnabled: boolean;
  canRun: () => boolean;
};
const configSchema = z
  .object({
    enabled: z.boolean(),
    teamId: z.string().cuid().nullable(),
    intervalMinutes: z.number().int().min(5).max(10080).default(1440),
  })
  .strict();
const featureSchema = z
  .object({
    requestId: z.uuid(),
    title: z.string().trim().min(3).max(200),
    description: z.string().trim().min(10).max(8000),
    expectedBehavior: z.string().trim().max(4000).optional(),
    acceptanceCriteria: z.string().trim().max(4000).optional(),
    constraints: z.string().trim().max(4000).optional(),
    fileIds: z.array(z.string().cuid()).max(8).default([]),
  })
  .strict();
const verificationSchema = z
  .object({
    incidentId: z.string().cuid(),
    occurrences: z.number().int().positive(),
    baselineRunId: z.number().int().positive(),
    scenario: z.string().trim().min(10).max(2000),
    expected: z.string().trim().min(3).max(2000),
    testPath: z.string().min(1).max(500).regex(taskFileScopePattern),
  })
  .strict();
const runSchema = z.object({
  id: z.number().int(),
  head_sha: shaSchema,
  status: z.string(),
  conclusion: z.string().nullable(),
  html_url: z.url(),
  created_at: z.iso.datetime(),
  path: z.string(),
});
const jobsSchema = z.object({
  jobs: z.array(
    z.object({
      name: z.string(),
      status: z.string(),
      conclusion: z.string().nullable(),
    }),
  ),
});

export function reproductionJobPassed(
  jobs: z.infer<typeof jobsSchema>,
  name: string,
  conclusion: "success" | "failure",
) {
  const matching = jobs.jobs.filter((job) => job.name === name);
  return (
    matching.length === 1 &&
    matching[0]!.status === "completed" &&
    matching[0]!.conclusion === conclusion
  );
}

export async function ingestApplicationReport(
  tx: Prisma.TransactionClient,
  projectId: string,
  input: z.infer<typeof applicationReportSchema>,
) {
  const report = sanitizeReport(input);
  await tx.$queryRaw`SELECT "id" FROM "Project" WHERE "id" = ${projectId} FOR UPDATE`;
  const duplicate = await tx.applicationEvent.findUnique({
    where: { projectId_eventId: { projectId, eventId: report.eventId } },
  });
  if (duplicate) {
    if (
      coordinationFingerprint(
        z.record(z.string(), z.json()).parse(duplicate.report),
      ) !== coordinationFingerprint(report)
    ) {
      throw new ApiError(
        409,
        "CONTROL_EVENT_CONFLICT",
        "Identyfikator zdarzenia jest już przypisany do innego raportu.",
      );
    }
    return { incidentId: duplicate.incidentId, duplicate: true };
  }
  const fingerprint = incidentFingerprint(report);
  const existing = await tx.applicationIncident.findUnique({
    where: { projectId_fingerprint: { projectId, fingerprint } },
  });
  const priority = severityPriority[report.severity];
  const incident = existing
    ? await tx.applicationIncident.update({
        where: { id: existing.id },
        data: {
          occurrences: { increment: 1 },
          lastSeenAt: new Date(),
          report,
          title: report.title,
          ...(priority < existing.priority
            ? { priority, severity: report.severity }
            : {}),
          ...(existing.status === "RESOLVED"
            ? {
                status: "OPEN",
                resolvedAt: null,
                executionId: null,
                milestoneId: null,
                plannedOccurrences: null,
              }
            : {}),
        },
      })
    : await tx.applicationIncident.create({
        data: {
          projectId,
          fingerprint,
          report,
          title: report.title,
          kind: report.kind,
          severity: report.severity,
          priority,
        },
      });
  await tx.applicationEvent.create({
    data: {
      projectId,
      eventId: report.eventId,
      incidentId: incident.id,
      report,
    },
  });
  return { incidentId: incident.id, duplicate: false };
}

export function maintenanceReason(incident: ApplicationIncident) {
  return [
    `Utrzymanie aplikacji: ${incident.kind === "FEATURE" ? "nowa funkcja" : "naprawa zgłoszenia"} ${incident.id}.`,
    `Priorytet ${incident.severity}. Tytuł: ${incident.title}. Wystąpienia objęte planem: ${incident.plannedOccurrences}.`,
    `Pełny raport JSON został zapisany w .ccc/maintenance/${incident.id}.json. Najpierw go przeczytaj.`,
    "Lider analizuje przyczynę, dzieli zakres na małe zadania, przypisuje specjalistów i zależności; QA musi zależeć od implementacji.",
    incident.kind === "FEATURE"
      ? "Dodaj testy akceptacyjne nowej funkcji i regresji istniejących danych oraz zachowań."
      : `Odtwórz scenariusz na izolowanym środowisku PRZED poprawką. Uruchom w GitHub Actions dedykowany job ccc-reproduction-${incident.id}, który MUSI najpierw zakończyć się failure z powodu odtworzonego błędu. W tym samym zadaniu wykonawcy popraw kod i uzyskaj success tego samego joba; nie oddawaj czerwonego PR do scalenia. Zachowaj wcześniejszy run i SHA. Plik testu odtworzenia i workflow pozostają identyczne po poprawce. QA zależy od implementacji. Zapisz .ccc/maintenance/${incident.id}.verification.json: {"incidentId":"${incident.id}","occurrences":${incident.plannedOccurrences},"baselineRunId":123,"testPath":"tests/reproduction.test.js","scenario":"faktyczne kroki odtworzenia","expected":"sprawdzona asercja"}. baselineRunId jest rzeczywistym ID nieudanego runa sprzed poprawki. Brak odtworzenia nie oznacza naprawy. Nie osłabiaj testu, aby uzyskać zielony wynik.`,
    maintenanceSafety,
  ].join("\n");
}

export function registerApplicationMaintenance(
  app: FastifyInstance,
  options: Options,
) {
  const { prisma } = options;
  async function owned(request: FastifyRequest, mutation: boolean) {
    const userId = await options.authenticate(request, mutation);
    const { projectId } = parseRequest(
      z.object({ projectId: z.string().cuid() }),
      request.params,
    );
    const project = await prisma.project.findFirst({
      where: { id: projectId, userId, deletedAt: null },
    });
    if (!project)
      throw new ApiError(404, "PROJECT_NOT_FOUND", "Nie znaleziono projektu.");
    return project;
  }
  app.get("/api/application-control/bundle", async () =>
    applicationControlBundle(),
  );
  app.post(
    "/api/application-control/:projectId/events",
    {
      bodyLimit: 512 * 1024,
      config: { rateLimit: { max: 120, timeWindow: "1 minute" } },
    },
    async (request, reply) => {
      const { projectId } = parseRequest(
        z.object({ projectId: z.string().cuid() }),
        request.params,
      );
      const token = request.headers.authorization?.match(
        /^Bearer ([A-Za-z0-9_-]{32,200})$/,
      )?.[1];
      if (!token)
        throw new ApiError(
          401,
          "CONTROL_TOKEN_REQUIRED",
          "Wymagany token raportowania.",
        );
      const report = parseRequest(applicationReportSchema, request.body);
      const result = await prisma.$transaction(async (tx) => {
        await tx.$queryRaw`SELECT "projectId" FROM "ApplicationControl" WHERE "projectId" = ${projectId} FOR UPDATE`;
        const control = await tx.applicationControl.findFirst({
          where: {
            projectId,
            tokenHash: hashToken(token),
            project: { deletedAt: null, user: { lockedAt: null } },
          },
        });
        if (!control)
          throw new ApiError(
            401,
            "CONTROL_TOKEN_INVALID",
            "Nieprawidłowy token raportowania.",
          );
        return ingestApplicationReport(tx, projectId, report);
      });
      return reply.status(202).send(result);
    },
  );
  app.get("/api/workspace/projects/:projectId/maintenance", async (request) => {
    const project = await owned(request, false);
    const [control, incidents] = await Promise.all([
      prisma.applicationControl.findUnique({
        where: { projectId: project.id },
      }),
      prisma.applicationIncident.findMany({
        where: { projectId: project.id },
        orderBy: [{ priority: "asc" }, { lastSeenAt: "desc" }],
        take: 100,
      }),
    ]);
    const executionIds = incidents.flatMap((incident) =>
      incident.executionId ? [incident.executionId] : [],
    );
    const executions = executionIds.length
      ? await prisma.teamExecution.findMany({
          where: { id: { in: executionIds }, team: { projectId: project.id } },
          select: { id: true, teamId: true, state: true, data: true },
        })
      : [];
    const progress = new Map(
      executions.map((execution) => {
        const data = executionDataSchema.parse(execution.data);
        return [
          execution.id,
          {
            teamId: execution.teamId,
            executionState: execution.state,
            phase: data.phase,
            summary: data.events.at(-1)?.message ?? null,
            tasks: data.items.map((item) => ({
              title: item.title,
              botId: item.botId,
              state: item.state,
            })),
          },
        ] as const;
      }),
    );
    return {
      control: control
        ? {
            enabled: control.enabled,
            teamId: control.teamId,
            intervalMinutes: control.intervalMinutes,
            nextReviewAt: control.nextReviewAt,
            lastReviewAt: control.lastReviewAt,
            lastError: control.lastError,
            tokenConfigured: !!control.tokenHash,
          }
        : {
            enabled: false,
            teamId: null,
            intervalMinutes: 1440,
            tokenConfigured: false,
          },
      incidents: incidents.map((incident) => ({
        ...incident,
        maintenanceProgress: incident.executionId
          ? (progress.get(incident.executionId) ?? null)
          : null,
      })),
      releasePolicy: "OWNER_APPROVAL",
    };
  });
  app.put("/api/workspace/projects/:projectId/maintenance", async (request) => {
    const project = await owned(request, true);
    const input = parseRequest(configSchema, request.body);
    await prisma.$transaction(async (tx) => {
      if (input.teamId) {
        await lockActiveTeam(tx, input.teamId);
        const team = await tx.team.findFirst({
          where: {
            id: input.teamId,
            projectId: project.id,
            userId: project.userId,
            deletedAt: null,
          },
          include: { bots: true },
        });
        if (!team || !team.bots.some((bot) => bot.parentId !== null)) {
          throw new ApiError(
            409,
            "MAINTENANCE_TEAM_REQUIRED",
            "Wybierz zespół projektu z liderem i wykonawcami.",
          );
        }
      }
      if (
        input.enabled &&
        (!input.teamId || !project.repository || !project.mainGithubAccountId)
      ) {
        throw new ApiError(
          409,
          "MAINTENANCE_CONFIGURATION_REQUIRED",
          "Utrzymanie wymaga repozytorium, konta GitHub i zespołu.",
        );
      }
      const prior = await tx.applicationControl.findUnique({
        where: { projectId: project.id },
      });
      if (
        prior?.teamId !== input.teamId &&
        (await tx.applicationIncident.count({
          where: {
            projectId: project.id,
            status: { in: ["QUEUED", "VERIFYING", "AWAITING_RELEASE"] },
          },
        }))
      )
        throw new ApiError(
          409,
          "MAINTENANCE_ACTIVE",
          "Najpierw zakończ otwarte naprawy przed zmianą zespołu.",
        );
      await tx.applicationControl.upsert({
        where: { projectId: project.id },
        create: { projectId: project.id, ...input },
        update: { ...input, nextReviewAt: new Date(), lastError: null },
      });
      await tx.auditEvent.create({
        data: {
          userId: project.userId,
          action: "APPLICATION_MAINTENANCE_CONFIGURED",
          targetType: "Project",
          targetId: project.id,
          details: input,
        },
      });
    });
    return { ok: true };
  });
  app.post(
    "/api/workspace/projects/:projectId/maintenance/token",
    async (request, reply) => {
      const project = await owned(request, true);
      const token = createRandomToken();
      await prisma.applicationControl.upsert({
        where: { projectId: project.id },
        create: { projectId: project.id, tokenHash: hashToken(token) },
        update: { tokenHash: hashToken(token) },
      });
      return reply
        .header("cache-control", "no-store")
        .send({
          token,
          endpoint: `/api/application-control/${project.id}/events`,
        });
    },
  );
  app.post(
    "/api/workspace/projects/:projectId/maintenance/features",
    async (request, reply) => {
      const project = await owned(request, true);
      const input = parseRequest(featureSchema, request.body);
      const control = await prisma.applicationControl.findUnique({
        where: { projectId: project.id },
      });
      if (!control?.teamId)
        throw new ApiError(
          409,
          "MAINTENANCE_TEAM_REQUIRED",
          "Najpierw przypisz zespół utrzymania.",
        );
      if (new Set(input.fileIds).size !== input.fileIds.length) {
        throw new ApiError(
          400,
          "MAINTENANCE_ATTACHMENTS_INVALID",
          "Lista załączników zawiera powtórzone pliki.",
        );
      }
      const files = input.fileIds.length
        ? await prisma.workspaceFile.findMany({
            where: {
              id: { in: input.fileIds },
              projectId: project.id,
              userId: project.userId,
            },
            select: {
              id: true,
              filename: true,
              sizeBytes: true,
              contentHash: true,
            },
          })
        : [];
      if (
        files.length !== input.fileIds.length ||
        files.reduce((total, file) => total + file.sizeBytes, 0) >
          30 * 1024 * 1024
      ) {
        throw new ApiError(
          400,
          "MAINTENANCE_ATTACHMENTS_INVALID",
          "Załączniki muszą należeć do tego projektu i nie mogą przekroczyć 30 MB łącznie.",
        );
      }
      const clean = (value: string | undefined) =>
        value ? redactControlText(value) : "";
      const incident = await prisma.applicationIncident.upsert({
        where: {
          projectId_fingerprint: {
            projectId: project.id,
            fingerprint: `feature:${input.requestId}`,
          },
        },
        create: {
          projectId: project.id,
          fingerprint: `feature:${input.requestId}`,
          kind: "FEATURE",
          severity: "MEDIUM",
          priority: 2,
          title: redactControlText(input.title),
          report: {
            schemaVersion: 1,
            title: redactControlText(input.title),
            description: redactControlText(input.description),
            specification: {
              problemOrGoal: redactControlText(input.description),
              expectedBehavior: clean(input.expectedBehavior),
              acceptanceCriteria: clean(input.acceptanceCriteria),
              constraints: clean(input.constraints),
            },
            attachments: files.map((file) => ({
              id: file.id,
              filename: file.filename,
              sizeBytes: file.sizeBytes,
              contentHash: file.contentHash,
            })),
          },
        },
        update: {},
      });
      return reply.status(202).send({ incidentId: incident.id });
    },
  );
  app.get(
    "/api/workspace/projects/:projectId/maintenance/reports.json",
    async (request, reply) => {
      const project = await owned(request, false);
      const input = parseRequest(
        z.object({
          after: z.string().cuid().optional(),
          limit: z.coerce.number().int().min(1).max(100).default(100),
        }),
        request.query,
      );
      const cursor = input.after
        ? await prisma.applicationEvent.findFirst({
            where: { id: input.after, projectId: project.id },
          })
        : null;
      if (input.after && !cursor)
        throw new ApiError(
          400,
          "CONTROL_CURSOR_INVALID",
          "Nieprawidłowy kursor raportów.",
        );
      const events = await prisma.applicationEvent.findMany({
        where: {
          projectId: project.id,
          ...(cursor
            ? {
                OR: [
                  { receivedAt: { gt: cursor.receivedAt } },
                  { receivedAt: cursor.receivedAt, id: { gt: cursor.id } },
                ],
              }
            : {}),
        },
        orderBy: [{ receivedAt: "asc" }, { id: "asc" }],
        take: input.limit + 1,
      });
      return reply
        .header(
          "content-disposition",
          'attachment; filename="application-control-reports.json"',
        )
        .send({
          schemaVersion: 1,
          projectId: project.id,
          events: events.slice(0, input.limit),
          nextCursor:
            events.length > input.limit ? events[input.limit - 1]!.id : null,
        });
    },
  );

  async function queueReports(projectId: string, teamId: string, due: boolean) {
    await prisma.$transaction(async (tx) => {
      await lockActiveTeam(tx, teamId);
      const team = await tx.team.findFirst({
        where: { id: teamId, projectId, deletedAt: null },
      });
      if (!team)
        throw new ApiError(
          409,
          "MAINTENANCE_TEAM_REQUIRED",
          "Zespół utrzymania został usunięty lub przeniesiony.",
        );
      const incidents = await tx.applicationIncident.findMany({
        where: {
          projectId,
          status: "OPEN",
          ...(!due
            ? { OR: [{ severity: "CRITICAL" }, { kind: "FEATURE" }] }
            : {}),
        },
        orderBy: [{ priority: "asc" }, { firstSeenAt: "asc" }],
        take: 50,
      });
      const roadmap = roadmapSchema.parse(team.roadmap);
      for (const incident of incidents) {
        if (roadmap.length >= 200)
          throw new ApiError(
            409,
            "MAINTENANCE_ROADMAP_FULL",
            "Road Map osiągnęła limit 200 etapów. Zarchiwizuj zakończone etapy.",
          );
        const milestoneId = `maintenance-${randomUUID().slice(0, 8)}-${incident.id.slice(-12)}`;
        roadmap.push(
          roadmapSchema.element.parse({
            id: milestoneId,
            title: `[${incident.severity}] ${incident.title}`.slice(0, 200),
            description: maintenanceReason({
              ...incident,
              plannedOccurrences: incident.occurrences,
            }),
            dependsOn: roadmap.some((step) => step.id === "application-control")
              ? ["application-control"]
              : [],
            fields: {
              applicationIncidentId: incident.id,
              severity: incident.severity,
            },
          }),
        );
        await tx.applicationIncident.update({
          where: { id: incident.id },
          data: {
            status: "QUEUED",
            milestoneId,
            plannedOccurrences: incident.occurrences,
            executionId: null,
          },
        });
      }
      if (incidents.length)
        await tx.team.update({
          where: { id: teamId },
          data: { roadmap: roadmapSchema.parse(roadmap) },
        });
    });
  }
  async function verify(
    incident: ApplicationIncident,
    execution: z.infer<typeof executionDataSchema>,
    userId: string,
  ) {
    const github = await workspaceGitHubClient(
      options,
      userId,
      execution.accountId,
      execution.repository,
    );
    const branch = execution.milestoneApproved
      ? execution.testBranch
      : execution.leaderBranch;
    const sha = (
      await github(
        `/git/ref/heads/${branch}`,
        z.object({ object: z.object({ sha: shaSchema }) }),
      )
    ).data.object.sha;
    const runs = await github(
      `/actions/runs?head_sha=${sha}&per_page=100`,
      z.object({ workflow_runs: z.array(runSchema) }),
    );
    if (runs.hasNext)
      throw new ApiError(
        409,
        "MAINTENANCE_CHECKS_INCOMPLETE",
        "Niepełna lista wyników testów.",
      );
    const latestRuns = [
      ...new Map(
        [...runs.data.workflow_runs]
          .sort((a, b) => a.id - b.id)
          .map((run) => [run.path, run] as const),
      ).values(),
    ];
    if (incident.kind === "FEATURE") {
      if (
        !execution.items.length ||
        execution.items.some((item) => item.state !== "COMPLETED") ||
        !execution.preview?.success ||
        execution.preview.sha !== sha ||
        Object.values(execution.preview.verification ?? {}).length < 3 ||
        Object.values(execution.preview.verification ?? {}).some(
          (value) => value !== "passed",
        )
      ) {
        throw new ApiError(
          409,
          "MAINTENANCE_TESTS_REQUIRED",
          "Funkcja wymaga ukończonych zadań oraz zielonego build/test/runtime dla końcowego SHA.",
        );
      }
      return {
        sha,
        occurrences: incident.plannedOccurrences!,
        verifiedAt: new Date().toISOString(),
        kind: "FEATURE",
      };
    }
    const file = (
      await github(
        `/contents/.ccc/maintenance/${incident.id}.verification.json?ref=${sha}`,
        z.object({
          encoding: z.literal("base64"),
          content: z.string().max(20000),
        }),
      )
    ).data;
    const evidence = verificationSchema.parse(
      JSON.parse(Buffer.from(file.content, "base64").toString("utf8")),
    );
    if (
      evidence.incidentId !== incident.id ||
      evidence.occurrences !== incident.plannedOccurrences
    ) {
      throw new ApiError(
        409,
        "MAINTENANCE_EVIDENCE_STALE",
        "Dowód odtworzenia dotyczy innego zgłoszenia lub jego wcześniejszej wersji.",
      );
    }
    const baseline = (
      await github(`/actions/runs/${evidence.baselineRunId}`, runSchema)
    ).data;
    if (!/^\.github\/workflows\/[a-zA-Z0-9_.-]+\.ya?ml$/.test(baseline.path)) {
      throw new ApiError(
        409,
        "MAINTENANCE_BASELINE_REQUIRED",
        "Nieprawidłowy workflow odtworzenia.",
      );
    }
    const baselineJobs = await github(
      `/actions/runs/${baseline.id}/jobs?per_page=100`,
      jobsSchema,
    );
    const name = `ccc-reproduction-${incident.id}`;
    if (
      baseline.status !== "completed" ||
      baseline.conclusion !== "failure" ||
      baseline.head_sha === sha ||
      baselineJobs.hasNext ||
      !reproductionJobPassed(baselineJobs.data, name, "failure")
    ) {
      throw new ApiError(
        409,
        "MAINTENANCE_BASELINE_REQUIRED",
        "Brak potwierdzonego odtworzenia błędu przed poprawką.",
      );
    }
    const fixed = latestRuns.find(
      (run) =>
        run.path === baseline.path &&
        run.head_sha === sha &&
        run.status === "completed" &&
        run.conclusion === "success" &&
        Date.parse(run.created_at) > Date.parse(baseline.created_at),
    );
    if (!fixed) {
      if (
        latestRuns.some(
          (run) => run.path === baseline.path && run.status !== "completed",
        )
      ) {
        throw new ApiError(
          409,
          "MAINTENANCE_CHECKS_PENDING",
          "Test odtworzenia jest w toku.",
        );
      }
      throw new ApiError(
        409,
        "MAINTENANCE_REPRODUCTION_REQUIRED",
        "Brak zielonego testu odtworzenia na aktualnym SHA.",
      );
    }
    const fixedJobs = await github(
      `/actions/runs/${fixed.id}/jobs?per_page=100`,
      jobsSchema,
    );
    if (
      fixedJobs.hasNext ||
      !reproductionJobPassed(fixedJobs.data, name, "success")
    ) {
      throw new ApiError(
        409,
        "MAINTENANCE_REPRODUCTION_REQUIRED",
        "Test odtworzenia nie potwierdził naprawy.",
      );
    }
    const comparison = await github(
      `/compare/${baseline.head_sha}...${sha}`,
      z.object({ status: z.string() }),
    );
    if (comparison.data.status !== "ahead")
      throw new ApiError(
        409,
        "MAINTENANCE_BASELINE_REQUIRED",
        "Poprawka nie zawiera historii odtworzenia błędu.",
      );
    for (const path of [evidence.testPath, baseline.path]) {
      const encoded = path.split("/").map(encodeURIComponent).join("/");
      const [before, after] = await Promise.all([
        github(
          `/contents/${encoded}?ref=${baseline.head_sha}`,
          z.object({ sha: shaSchema }),
        ),
        github(`/contents/${encoded}?ref=${sha}`, z.object({ sha: shaSchema })),
      ]);
      if (before.data.sha !== after.data.sha) {
        throw new ApiError(
          409,
          "MAINTENANCE_REPRODUCTION_REQUIRED",
          "Po odtworzeniu zmieniono test lub workflow; nie potwierdzono naprawy tym samym testem.",
        );
      }
    }
    return {
      ...evidence,
      sha,
      baselineSha: baseline.head_sha,
      fixedRunId: fixed.id,
      verifiedAt: new Date().toISOString(),
    };
  }
  async function reviewRunning(projectId: string, userId: string) {
    const incidents = await prisma.applicationIncident.findMany({
      where: { projectId, status: { in: ["VERIFYING", "AWAITING_RELEASE"] } },
      take: 20,
    });
    for (const incident of incidents) {
      const run =
        incident.executionId &&
        (await prisma.teamExecution.findUnique({
          where: { id: incident.executionId },
        }));
      if (!run)
        throw new ApiError(
          409,
          "MAINTENANCE_EXECUTION_MISSING",
          "Brak wykonania przypisanego do zgłoszenia.",
        );
      const data = executionDataSchema.parse(run.data);
      if (
        data.phase === "ERROR" &&
        !data.uncertain &&
        /^(PREVIEW_BUILD_FAILED|PREVIEW_VERIFICATION_REQUIRED):/.test(
          data.error ?? "",
        )
      ) {
        await options.repair(run.teamId, userId, run.id, data.error!);
        continue;
      }
      if (
        data.phase === "ERROR" ||
        (data.phase === "STOPPED" && !data.milestoneApproved)
      ) {
        throw new ApiError(
          409,
          "MAINTENANCE_EXECUTION_BLOCKED",
          data.error ??
            "Wykonanie zatrzymano; sprawdź panel zespołu przed wznowieniem.",
        );
      }
      if (data.phase === "READY") {
        if (!data.preview && !data.milestoneApproved) {
          await options.preview(run.teamId, userId, run.id);
          continue;
        }
        try {
          const verification = await verify(incident, data, userId);
          await prisma.applicationIncident.update({
            where: { id: incident.id },
            data: { status: "AWAITING_RELEASE", verification },
          });
        } catch (error) {
          if (
            (error instanceof ApiError &&
              [
                "MAINTENANCE_REPRODUCTION_REQUIRED",
                "MAINTENANCE_BASELINE_REQUIRED",
                "MAINTENANCE_TESTS_REQUIRED",
                "MAINTENANCE_EVIDENCE_STALE",
                "GITHUB_NOT_FOUND",
              ].includes(error.code)) ||
            error instanceof SyntaxError ||
            error instanceof z.ZodError
          ) {
            await options.repair(
              run.teamId,
              userId,
              run.id,
              error instanceof ApiError
                ? error.message
                : "Raport weryfikacyjny ma nieprawidłowy format JSON.",
            );
            continue;
          }
          throw error;
        }
      }
      if (data.phase === "RELEASED") {
        const proof = z
          .object({ sha: shaSchema, occurrences: z.number().int() })
          .safeParse(incident.verification);
        if (
          !proof.success ||
          !data.preview?.success ||
          proof.data.sha !== data.preview.sha
        ) {
          throw new ApiError(
            409,
            "MAINTENANCE_RELEASE_UNVERIFIED",
            "Publikacja nie ma dowodu weryfikacji dokładnie tego SHA.",
          );
        }
        await prisma.$transaction(async (tx) => {
          await tx.$queryRaw`SELECT "id" FROM "Project" WHERE "id" = ${projectId} FOR UPDATE`;
          const current = await tx.applicationIncident.findUniqueOrThrow({
            where: { id: incident.id },
          });
          const unchanged = current.occurrences === proof.data.occurrences;
          await tx.applicationIncident.update({
            where: { id: incident.id },
            data: unchanged
              ? { status: "RESOLVED", resolvedAt: new Date() }
              : {
                  status: "OPEN",
                  executionId: null,
                  milestoneId: null,
                  plannedOccurrences: null,
                },
          });
        });
      }
    }
  }
  async function completeRelease(projectId: string, sha: string) {
    await prisma.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT "id" FROM "Project" WHERE "id" = ${projectId} FOR UPDATE`;
      const incidents = await tx.applicationIncident.findMany({
        where: { projectId, status: "AWAITING_RELEASE" },
      });
      for (const incident of incidents) {
        const proof = z
          .object({ sha: shaSchema, occurrences: z.number().int() })
          .parse(incident.verification);
        if (proof.sha !== sha) continue;
        await tx.applicationIncident.update({
          where: { id: incident.id },
          data:
            incident.occurrences === proof.occurrences
              ? { status: "RESOLVED", resolvedAt: new Date() }
              : {
                  status: "OPEN",
                  executionId: null,
                  milestoneId: null,
                  plannedOccurrences: null,
                },
        });
      }
    });
  }
  async function verifyRelease(
    projectId: string,
    userId: string,
    data: z.infer<typeof executionDataSchema>,
  ) {
    const incidents = await prisma.applicationIncident.findMany({
      where: { projectId, status: { in: ["VERIFYING", "AWAITING_RELEASE"] } },
    });
    for (const incident of incidents) {
      const verification = await verify(
        incident,
        { ...data, milestoneApproved: true },
        userId,
      );
      await prisma.applicationIncident.update({
        where: { id: incident.id },
        data: { status: "AWAITING_RELEASE", verification },
      });
    }
  }
  async function tick(projectId: string) {
    const now = new Date();
    const lease = new Date(now.getTime() + 10 * 60_000);
    const claimed = await prisma.applicationControl.updateMany({
      where: {
        projectId,
        enabled: true,
        OR: [{ leaseUntil: null }, { leaseUntil: { lt: now } }],
      },
      data: { leaseUntil: lease },
    });
    if (!claimed.count) return;
    try {
      const control = await prisma.applicationControl.findUniqueOrThrow({
        where: { projectId },
        include: {
          project: { include: { user: { select: { lockedAt: true } } } },
        },
      });
      if (
        !control.teamId ||
        control.project.deletedAt ||
        control.project.user.lockedAt
      ) {
        throw new ApiError(
          409,
          "MAINTENANCE_PROJECT_UNAVAILABLE",
          "Projekt, właściciel lub zespół utrzymania nie jest dostępny.",
        );
      }
      const due = control.nextReviewAt <= now;
      const released = await prisma.teamExecution.findFirst({
        where: { team: { projectId }, state: "RELEASED" },
        orderBy: { updatedAt: "desc" },
      });
      if (released) {
        const data = executionDataSchema.parse(released.data);
        if (data.preview?.sha)
          await completeRelease(projectId, data.preview.sha);
      }
      await queueReports(projectId, control.teamId, due);
      await reviewRunning(projectId, control.project.userId);
      if (due) {
        const remaining = await prisma.applicationIncident.count({
          where: { projectId, status: "OPEN" },
        });
        await prisma.applicationControl.update({
          where: { projectId },
          data: {
            lastReviewAt: now,
            nextReviewAt: remaining
              ? now
              : new Date(now.getTime() + control.intervalMinutes * 60_000),
          },
        });
      }
      const active = await prisma.teamExecution.findFirst({
        where: {
          team: { projectId },
          state: { notIn: ["STOPPED", "RELEASED"] },
        },
      });
      if (!active && options.canRun()) {
        const incident = await prisma.applicationIncident.findFirst({
          where: { projectId, status: "QUEUED" },
          orderBy: [{ priority: "asc" }, { firstSeenAt: "asc" }],
        });
        if (incident) {
          await options.start(
            control.teamId,
            control.project.userId,
            incident.milestoneId!,
            {
              incidentId: incident.id,
              occurrences: incident.plannedOccurrences!,
              critical: incident.severity === "CRITICAL",
              reason: maintenanceReason(incident),
            },
          );
        }
      }
      await prisma.applicationControl.update({
        where: { projectId },
        data: { lastError: null },
      });
    } catch (error) {
      app.log.error(
        { err: error, projectId },
        "Application maintenance needs attention",
      );
      await prisma.applicationControl.update({
        where: { projectId },
        data: {
          lastError:
            error instanceof ApiError
              ? `${error.code}: ${error.message}`
              : "Nie udało się przetworzyć utrzymania. Sprawdź logi serwera i wyniki testów.",
        },
      });
    } finally {
      await prisma.applicationControl.updateMany({
        where: { projectId, leaseUntil: lease },
        data: { leaseUntil: null },
      });
    }
  }
  let current: Promise<void> | undefined;
  let timer: ReturnType<typeof setInterval> | undefined;
  async function poll() {
    const controls = await prisma.applicationControl.findMany({
      where: {
        enabled: true,
        project: { deletedAt: null },
        OR: [
          { nextReviewAt: { lte: new Date() } },
          {
            project: {
              applicationIncidents: {
                some: {
                  OR: [
                    {
                      status: {
                        in: ["QUEUED", "VERIFYING", "AWAITING_RELEASE"],
                      },
                    },
                    { status: "OPEN", severity: "CRITICAL" },
                    { status: "OPEN", kind: "FEATURE" },
                  ],
                },
              },
            },
          },
        ],
      },
      orderBy: { updatedAt: "asc" },
      take: 20,
    });
    for (const control of controls) {
      if (!options.canRun()) break;
      await tick(control.projectId);
    }
  }
  app.addHook("onReady", async () => {
    if (!options.workerEnabled) return;
    timer = setInterval(() => {
      if (!current && options.canRun())
        current = poll()
          .catch((error) => {
            app.log.error(
              { err: error },
              "Application maintenance polling failed",
            );
          })
          .finally(() => {
            current = undefined;
          });
    }, 15_000);
    timer.unref();
  });
  return {
    tick,
    verifyRelease,
    completeRelease,
    idle: () => !current,
    stop: async () => {
      if (timer) clearInterval(timer);
      await current;
    },
  };
}
