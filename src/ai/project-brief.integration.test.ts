import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";
import test from "node:test";
import { z } from "zod";
import Fastify from "fastify";
import { PrismaPg } from "@prisma/adapter-pg";
import { PrismaClient } from "../generated/prisma/client.ts";
import { PDFDocument } from "pdf-lib";
import { createApp } from "../app.ts";
import { parseConfig } from "../config.ts";
import { decryptSecret, encryptSecret } from "../security/secrets.ts";
import {
  analysisModel,
  maximumPolicyOutputTokens,
  projectBriefArtworkCostMicros,
} from "./openai.ts";
import {
  advancedAnalysisModel,
  economyAnalysisModel,
  modelCostMicros,
  modelLabel,
  premiumAnalysisModel,
} from "./models.ts";
import { resetUnavailableModels } from "./model-router.ts";
import { analysisDto, registerAnalysisRoutes } from "./routes.ts";
import {
  claimAiAnalysis,
  compactUncertainProjectBriefReservation,
  markAiGenerationStarted,
  reserveAiAnalysis,
  settleAiAnalysis,
} from "./budget.ts";
import { closeBriefTokenPools } from "./project-brief-token-pool.ts";
import { roundTokenMicrosUp } from "./tokens.ts";
import { attachTokenQuoteContext } from "./token-quotes.ts";
import { ApiError } from "../http/errors.ts";
import {
  prepareProjectBriefOperation,
  projectBriefFingerprint,
  projectBriefPlanSchema,
  projectBriefSurveySchema,
  projectBriefEditorResultSchema,
  estimateProjectBriefPlanTokens,
} from "./project-brief.ts";
import { processNextAiAnalysis } from "./worker.ts";
import { processProjectBriefBackground } from "./project-brief-background.ts";
import { projectBriefReferencesSchema } from "./project-brief-references.ts";
import { projectBriefUsageSummary } from "./project-brief-usage.ts";

async function withAnsweredQuestions(
  prisma: PrismaClient,
  projectId: string,
  survey: z.infer<typeof projectBriefSurveySchema>,
) {
  const project = await prisma.project.findUniqueOrThrow({ where: { id: projectId } });
  const questions = [
    { id: "technology", question: "Jaki stos technologiczny?", options: ["A", "B"] },
    { id: "hosting", question: "Gdzie wdrożyć projekt?", options: ["A", "B"] },
  ];
  const event = await prisma.auditEvent.create({
    data: { userId: project.userId, action: "AI_PROJECT_BRIEF_SURVEY", targetType: "ProjectBriefSurvey", targetId: randomUUID(), details: {} },
  });
  await prisma.auditEvent.update({
    where: { id: event.id },
    data: { details: { status: "COMPLETED", response: {
      questionSetId: event.id,
      fingerprint: projectBriefFingerprint(project, survey),
      questions,
    } } },
  });
  return projectBriefSurveySchema.parse({
    ...survey,
    adaptiveQuestions: {
      questionSetId: event.id,
      questions: questions.map((question) => ({ ...question, answer: "A" })),
    },
  });
}

for (const splitReview of [false, true]) test(`calculated plan pricing and quality repair with ${splitReview ? "split" : "whole"} reviews`, async (context) => {
  const databaseUrl = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (
    !databaseUrl ||
    new URL(databaseUrl).hostname !== "127.0.0.1" ||
    new URL(databaseUrl).pathname !== "/project_brief_integration"
  )
    throw new Error("Disposable database required.");
  const prisma = new PrismaClient({
    adapter: new PrismaPg({ connectionString: databaseUrl }),
  });
  context.after(() => prisma.$disconnect());
  const key = Buffer.alloc(32, 9).toString("base64url");
  const owner = await prisma.user.create({
    data: { tokenWallet: { create: { balanceMicros: 100_000_000 } } },
  });
  const project = await prisma.project.create({
    data: { userId: owner.id, name: "Repair coverage", isDraft: true },
  });
  const survey = await withAnsweredQuestions(prisma, project.id, projectBriefSurveySchema.parse({
    projectType: "application",
    platforms: ["web"],
    languages: ["polish"],
    monetization: "free",
    audience: "Operators",
    objective: "Process tasks reliably.",
    shortDescription: "A workflow application for operators.",
    keyFeatures: ["Task processing"],
  }));
  const plan = projectBriefPlanSchema.parse({
    summary: "Workflow application.",
    designSystem: "Clear consistent interface.",
    technicalOverview: {
      platforms: "Web", engine: "None", client: "Web client", backend: "API",
      database: "Relational database", hosting: "Cloud",
      decisionStatus: "recommended", rationale: "Simple workflow deployment.",
    },
    sections: Array.from({ length: 5 }, (_, index) => ({
      id: `module-${index}`,
      name: `Module ${index}`,
      scope: "Independent task workflow.",
      dependencies: [],
    })),
    assumptions: [],
    decisions: [],
    artworks: [
      {
        kind: "environment",
        title: "World",
        description: "Project environment.",
        prompt: "Project environment.",
      },
    ],
  });
  const repaired = new Set<string>();
  let providerCalls = 0;
  const fetcher: typeof fetch = async (resource, init) => {
    providerCalls++;
    const url = String(resource);
    if (url.endsWith("/input_tokens")) {
      const request = JSON.parse(String(init?.body));
      const oversized = splitReview && request.text.format.name === "project_brief_quality" &&
        JSON.parse(request.input[0].content[0].text).chapters.length > 2;
      return Response.json({
        object: "response.input_tokens",
        input_tokens: oversized ? 273000 : 2000,
      });
    }
    if (url.endsWith("/images/generations") || url.endsWith("/images/edits"))
      return Response.json({
        data: [
          {
            b64_json:
              "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/pWQAAAAASUVORK5CYII=",
          },
        ],
      });
    assert.equal(url, "https://api.openai.com/v1/responses");
    const body = JSON.parse(String(init?.body));
    const name = body.text.format.name;
    const input = JSON.parse(body.input[0].content[0].text);
    let result: unknown;
    if (name === "project_brief") {
      assert.equal(body.reasoning.effort, "medium");
      assert.ok(
        body.text.format.schema.properties.specification.properties.sections.items.required.includes(
          "implementationChapters",
        ),
      );
      result = {
        specification: {
          ...plan,
          additionalDocuments: [],
          sections: [plan.sections.slice(0, 3), plan.sections.slice(3)].map(
            (chapters, index) => ({
              id: `group-${index}`,
              name: `Area ${index}`,
              scope: "Independent task workflows.",
              dependencies: [],
              implementationChapters: chapters,
            }),
          ),
        },
        estimatedGenerationTokens: 88000,
      };
    } else if (name === "project_brief_triage")
      result = {
        skin: "clean",
        devices: ["browser"],
        additionalArtworks: [],
        chapters: plan.sections.map((section) => ({
          id: section.id,
          complexity: 2,
          tableHints: [],
          visualCounts: { diagrams: 0, mockups: 0, charts: 0, tables: 0 },
        })),
      };
    else if (
      name === "project_brief_chapter" ||
      name === "project_brief_chapter_repair"
    ) {
      assert.equal(body.max_output_tokens, 16384);
      assert.equal(body.reasoning.effort, "medium");
      const outline =
        name === "project_brief_chapter"
          ? input.module
          : plan.sections.find(
              (section) => section.name === input.targetChapter.name,
            );
      if (name === "project_brief_chapter_repair") repaired.add(outline.id);
      result = {
        name: outline.name,
        purpose: "Process tasks.",
        userExperience: "Select and process the task.",
        interfaceDescription: "A task list and action button.",
        components: [
          {
            name: "Task service",
            description: "Checks and persists the task state.",
          },
        ],
        steps: [
          {
            title: "Implement transition",
            details: "Persist the state atomically.",
          },
        ],
        risks: ["Duplicate operations."],
        tests: ["Repeated actions have one effect."],
      };
    } else if (name === "project_brief_visual_inventory") {
      result = {
        sections: plan.sections.map((section, index) => ({
          sectionId: section.id,
          assets: index === 0 ? [{
            kind: "interface", name: "Task list", description: "The task list screen.", variants: [],
          }] : [],
        })),
      };
    } else if (name === "project_brief_quality") {
      result =
        repaired.size === plan.sections.length
          ? {
              status: "passed",
              findings: [],
              unresolvedRisks: [],
              affectedSectionIds: [],
            }
          : {
              status: "needs_review",
              findings: ["Describe validation for every task transition."],
              unresolvedRisks: [],
              affectedSectionIds: plan.sections.map((section) => section.id),
            };
    } else if (name === "project_brief_artwork_review") {
      assert.ok(
        input.allPlannedArtworks.some(
          (artwork: { kind: string }) => artwork.kind === "interface",
        ),
      );
      assert.ok(
        body.input[0].content.some(
          (part: { type: string }) => part.type === "input_image",
        ),
      );
      assert.match(body.instructions, /zakładki\/nawigacja/);
      result = {
        status: "needs_review",
        findings: ["Doprecyzuj pokrycie ekranów nawigacji."],
        unresolvedRisks: [],
      };
    } else if (name === "developer_pdf_text_edit") {
      result = { text: "Poprawiony tekst przez AI tylko w dokumencie UI." };
    } else if (name === "project_brief_visuals")
      result = { diagrams: [], mockups: [], charts: [], tables: [] };
    else assert.fail(`Unexpected synthetic stage: ${name}`);
    return Response.json({
      id: randomUUID(),
      model: body.model,
      status: "completed",
      usage: {
        input_tokens: 2000,
        output_tokens: 200,
        input_tokens_details: { cached_tokens: 0 },
      },
      output: [
        {
          type: "message",
          role: "assistant",
          status: "completed",
          content: [
            {
              type: "output_text",
              text: JSON.stringify(result),
              annotations: [],
            },
          ],
        },
      ],
    });
  };
  const app = Fastify();
  context.after(() => app.close());
  registerAnalysisRoutes(app, {
    prisma,
    enabled: () => true,
    authenticate: async () => owner.id,
    encryptionKey: () => key,
    fetcher,
  });
  const endpoint = `/api/workspace/projects/${project.id}/brief-generations`;
  if (!splitReview) {
    const { adaptiveQuestions, ...withoutQuestions } = survey;
    const invalid = [
      withoutQuestions,
      { ...survey, objective: "Zmieniony cel projektu po przygotowaniu pytań." },
      {
        ...survey,
        adaptiveQuestions: {
          ...adaptiveQuestions!,
          questions: adaptiveQuestions!.questions.map((question, index) =>
            index === 0 ? { ...question, question: "Podmienione pytanie?" } : question),
        },
      },
    ];
    for (const invalidSurvey of invalid) {
      const response = await app.inject({
        method: "POST",
        url: endpoint,
        payload: { requestKey: randomUUID(), mode: "extended", survey: invalidSurvey, generationStage: "specification", tokenConsent: "survey_analysis" },
      });
      assert.ok([400, 409].includes(response.statusCode), response.body);
    }
  }
  if (splitReview) {
    const settings = await app.inject({
      method: "PUT",
      url: `/api/workspace/projects/${project.id}/brief-background-settings`,
      payload: {
        automaticApproval: true,
        incrementTokens: 500,
        resumeInterrupted: true,
        notifications: true,
      },
    });
    assert.equal(settings.statusCode, 200, settings.body);
  }
  const analyze = await app.inject({
    method: "POST",
    url: endpoint,
    payload: {
      requestKey: randomUUID(),
      mode: "extended",
      survey,
      generationStage: "specification",
      tokenConsent: "survey_analysis",
    },
  });
  assert.equal(analyze.statusCode, 202, analyze.body);
  const processJob = () =>
    processNextAiAnalysis({
      prisma,
      key: "synthetic",
      encryptionKey: () => key,
      fetcher,
      logError: (code, _id, error) =>
        assert.fail(error instanceof Error ? error.stack : code),
    });
  await processJob();
  const specification = await prisma.aiAnalysis.findUniqueOrThrow({
    where: { id: analyze.json().analysis.id },
  });
  assert.equal(specification.status, "COMPLETED");
  assert.equal(
    z
      .object({
        projectBriefDraft: z.object({
          specification: z.object({ sections: z.array(z.unknown()) }),
        }),
      })
      .parse(specification.result).projectBriefDraft.specification.sections
      .length,
    5,
  );
  const estimate = z
    .object({
      projectBriefDraft: z.object({ estimatedGenerationTokens: z.number() }),
    })
    .parse(specification.result).projectBriefDraft.estimatedGenerationTokens;
  assert.equal(
    estimate,
    estimateProjectBriefPlanTokens({
      projectName: project.name,
      survey,
      mode: "extended",
      plan,
    }),
  );
  assert.ok(estimate < 8800);
  let generationId: string;
  if (splitReview) {
    const key = { analysisId_checkpointKey: { analysisId: specification.id, checkpointKey: "background-handoff" } };
    for (let i = 0; i < 20 && !await prisma.projectBriefCheckpoint.findUnique({ where: key }); i++) {
      assert.equal(await processProjectBriefBackground(prisma), true);
    }
    const handoff = await prisma.projectBriefCheckpoint.findUniqueOrThrow({ where: key });
    generationId = z.object({ status: z.literal("queued"), nextAnalysisId: z.string() }).parse(handoff.result).nextAnalysisId;
  } else {
    const start = await app.inject({
      method: "POST",
      url: endpoint,
      payload: {
        requestKey: randomUUID(),
        mode: "extended",
        survey,
        generationStage: "generate",
        tokenConsent: "workflow",
        approvedSpecificationId: specification.id,
        workflowBudgetTokens: 10000,
      },
    });
    assert.equal(start.statusCode, 202, start.body);
    generationId = start.json().analysis.id;
  }
  await processJob();
  let completed = await prisma.aiAnalysis.findUniqueOrThrow({
    where: { id: generationId },
  });
  let continuations = 0;
  while (splitReview && completed.status === "PAUSED" &&
      ["PROJECT_BRIEF_CONTINUATION_REQUIRED", "PROJECT_BRIEF_WALLET_REQUIRED"].includes(completed.errorCode ?? "") &&
      continuations < 20) {
    const key = { analysisId_checkpointKey: { analysisId: completed.id, checkpointKey: "background-handoff" } };
    for (let i = 0; i < 20 && !await prisma.projectBriefCheckpoint.findUnique({ where: key }); i++) {
      assert.equal(await processProjectBriefBackground(prisma), true);
    }
    const handoff = await prisma.projectBriefCheckpoint.findUniqueOrThrow({ where: key });
    generationId = z.object({ status: z.literal("queued"), nextAnalysisId: z.string() }).parse(handoff.result).nextAnalysisId;
    await processJob();
    completed = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: generationId } });
    continuations++;
  }
  assert.equal(completed.status, "COMPLETED", completed.errorCode ?? "");
  if (splitReview) {
    assert.ok(continuations > 0);
    for (let i = 0; i < 20 && !await prisma.notification.findFirst({
      where: { userId: owner.id, type: "PROJECT_BRIEF_COMPLETED" },
    }); i++) assert.equal(await processProjectBriefBackground(prisma), true);
    assert.ok(await prisma.notification.findFirst({
      where: { userId: owner.id, type: "PROJECT_BRIEF_COMPLETED" },
    }));
  }
  const document = projectBriefEditorResultSchema.parse(completed.result);
  assert.deepEqual(
    [...repaired],
    plan.sections.map((section) => section.id),
  );
  assert.equal(document.quality?.repairs?.length, 5);
  assert.equal(document.quality?.status, splitReview ? "needs_review" : "passed");
  assert.equal(document.artworkReview?.status, "needs_review");
  assert.equal(
    document.artworkReview?.reviewedArtworkCount,
    document.document.artworks.length,
  );
  assert.deepEqual(document.artworkReview?.findings, [
    "Doprecyzuj pokrycie ekranów nawigacji.",
  ]);
  if (splitReview) {
    assert.ok(document.quality?.unresolvedRisks.some((risk) => risk.includes("partiami")));
    const parts = await prisma.projectBriefCheckpoint.findMany({
      where: { analysisId: completed.id, checkpointKey: { contains: ":part:" } },
    });
    assert.ok(parts.length >= 12, "Each review batch must be checkpointed.");
  }
  assert.ok(document.document.artworks.some((artwork) => artwork.title === "Task list"));
  const uiFile = document.developerFiles?.find((file) => file.suffix === "ui-input-dostepnosc");
  assert.ok(uiFile);
  assert.ok(uiFile.snapshot);
  assert.equal(uiFile.snapshot.suffix, uiFile.suffix);
  assert.ok(uiFile.snapshot.chapters.length > 0);
  assert.ok(uiFile.snapshot.artworks.length > 0);
  for (const artwork of uiFile.snapshot.artworks) {
    assert.ok(artwork.fileId);
    const savedArtwork = await prisma.workspaceFile.findFirst({
      where: { id: artwork.fileId, projectId: project.id, userId: owner.id },
    });
    assert.ok(savedArtwork);
  }
  const savedUiFile = await prisma.workspaceFile.findUniqueOrThrow({ where: { id: uiFile.id } });
  const uiPdf = Buffer.from(decryptSecret(savedUiFile.encryptedContent, key), "base64");
  assert.ok((await PDFDocument.load(uiPdf)).getPageCount() > 0);
  assert.ok(uiPdf.includes(Buffer.from("/Subtype /Image")), "The saved UI PDF must embed its concept art.");
  const editorUrl = `/api/workspace/projects/${project.id}/brief-editor/developer`;
  const opened = await app.inject({ method: "GET", url: `${editorUrl}?document=ui-input-dostepnosc` });
  assert.equal(opened.statusCode, 200, opened.body);
  const editor = opened.json();
  const block = editor.blocks.blocks.find((item: { kind: string; aiTarget: boolean }) =>
    item.kind === "paragraph" && item.aiTarget);
  assert.ok(block);
  const originalArt = await prisma.workspaceFile.findUniqueOrThrow({
    where: { id: uiFile.snapshot!.artworks[0]!.fileId },
  });
  const inserted = await prisma.workspaceFile.create({ data: {
    userId: owner.id, projectId: project.id, filename: "inserted.png",
    encryptedContent: originalArt.encryptedContent, contentHash: originalArt.contentHash, sizeBytes: originalArt.sizeBytes,
  } });
  const images = [{ fileId: inserted.id, after: block.id, name: "inserted.png" }];
  const saveInput = {
    document: "ui-input-dostepnosc",
    sourceAnalysisId: editor.analysisId,
    sourceUpdatedAt: editor.projectUpdatedAt,
    version: editor.version,
    layout: { ...editor.layout, text: { ...editor.layout.text, [block.id]: "Poprawiony tekst tylko w UI." } },
    images,
  };
  const badAnchor = await app.inject({ method: "POST", url: editorUrl,
    payload: { ...saveInput, images: [{ ...images[0], after: "chapter-999" }], preview: true } });
  assert.equal(badAnchor.statusCode, 400, badAnchor.body);
  const wrongFile = await app.inject({ method: "POST", url: editorUrl,
    payload: { ...saveInput, images: [{ ...images[0], fileId: uiFile.id }], preview: true } });
  assert.equal(wrongFile.statusCode, 400, wrongFile.body);
  const preview = await app.inject({ method: "POST", url: editorUrl, payload: { ...saveInput, preview: true } });
  assert.equal(preview.statusCode, 200, preview.body);
  assert.ok(preview.json().blocks.blocks.some((item: { id: string }) => item.id === `image-${inserted.id}`));
  const saved = await app.inject({ method: "POST", url: editorUrl, payload: saveInput });
  assert.equal(saved.statusCode, 200, saved.body);
  assert.equal(saved.json().version, uiFile.version + 1);
  const revised = projectBriefEditorResultSchema.parse(
    (await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: completed.id } })).result,
  );
  assert.deepEqual(revised.document, document.document);
  assert.deepEqual(revised.file, document.file);
  assert.deepEqual(revised.developerFiles?.filter((item) => item.suffix !== uiFile.suffix),
    document.developerFiles?.filter((item) => item.suffix !== uiFile.suffix));
  assert.equal(revised.developerFiles?.find((item) => item.suffix === uiFile.suffix)?.snapshot?.layout.text[block.id],
    "Poprawiony tekst tylko w UI.");
  assert.deepEqual(revised.developerFiles?.find((item) => item.suffix === uiFile.suffix)?.snapshot?.images, images);
  const reopened = await app.inject({ method: "GET", url: `${editorUrl}?document=ui-input-dostepnosc` });
  assert.equal(reopened.statusCode, 200, reopened.body);
  assert.deepEqual(reopened.json().images, images);
  assert.ok(reopened.json().blocks.blocks.some((item: { id: string }) => item.id === `image-${inserted.id}`));
  const stale = await app.inject({ method: "POST", url: editorUrl, payload: saveInput });
  assert.equal(stale.statusCode, 409, stale.body);
  const versions = await prisma.documentVersion.findMany({ where: { documentId: uiFile.documentId }, orderBy: { version: "asc" } });
  assert.deepEqual(versions.map((item) => item.version), [uiFile.version, uiFile.version + 1]);
  const legacy = {
    ...revised,
    developerFiles: revised.developerFiles?.map((item) => {
      if (item.suffix !== uiFile.suffix) return item;
      const { snapshot: _snapshot, ...rest } = item;
      return rest;
    }),
  };
  await prisma.aiAnalysis.update({
    where: { id: completed.id }, data: { result: z.record(z.string(), z.json()).parse(legacy) },
  });
  const oldSnapshot = await app.inject({ method: "GET", url: `${editorUrl}?document=ui-input-dostepnosc` });
  assert.equal(oldSnapshot.statusCode, 409, oldSnapshot.body);
  await prisma.aiAnalysis.update({
    where: { id: completed.id }, data: { result: z.record(z.string(), z.json()).parse(revised) },
  });
  await prisma.document.update({ where: { id: uiFile.documentId }, data: { currentVersion: uiFile.version + 2 } });
  const externalVersion = await app.inject({ method: "GET", url: `${editorUrl}?document=ui-input-dostepnosc` });
  assert.equal(externalVersion.statusCode, 409, externalVersion.body);
  await prisma.document.update({ where: { id: uiFile.documentId }, data: { currentVersion: uiFile.version + 1 } });
  const beforeAi = await app.inject({ method: "GET", url: `${editorUrl}?document=ui-input-dostepnosc` });
  assert.equal(beforeAi.statusCode, 200, beforeAi.body);
  const aiEditor = beforeAi.json();
  const aiBlock = aiEditor.blocks.blocks.find((item: { id: string }) => item.id === block.id);
  const aiInput = {
    requestKey: randomUUID(), sourceAnalysisId: aiEditor.analysisId,
    sourceUpdatedAt: aiEditor.projectUpdatedAt, message: "Doprecyzuj ten tekst.",
    developer: { document: "ui-input-dostepnosc", version: aiEditor.version, id: block.id, content: aiBlock.text },
  };
  for (const developer of [
    { ...aiInput.developer, content: `${aiBlock.text} changed` },
    { ...aiInput.developer, version: aiEditor.version + 1 },
  ]) {
    const invalid = await app.inject({ method: "POST", url: `${editorUrl}/edits`,
      payload: { ...aiInput, requestKey: randomUUID(), developer } });
    assert.equal(invalid.statusCode, 409, invalid.body);
  }
  const walletBefore = await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: owner.id } });
  const queuedAi = await app.inject({ method: "POST", url: `${editorUrl}/edits`, payload: aiInput });
  assert.equal(queuedAi.statusCode, 202, queuedAi.body);
  const duplicateAi = await app.inject({ method: "POST", url: `${editorUrl}/edits`, payload: aiInput });
  assert.equal(duplicateAi.statusCode, 200, duplicateAi.body);
  assert.equal(duplicateAi.json().analysis.id, queuedAi.json().analysis.id);
  const conflictAi = await app.inject({ method: "POST", url: `${editorUrl}/edits`,
    payload: { ...aiInput, message: "Zupełnie inna poprawka." } });
  assert.equal(conflictAi.statusCode, 409, conflictAi.body);
  const queuedList = await app.inject({ method: "GET", url: `${editorUrl}/edits?document=ui-input-dostepnosc` });
  assert.equal(queuedList.statusCode, 200, queuedList.body);
  assert.deepEqual(queuedList.json().edits.map((item: { id: string; status: string }) => [item.id, item.status]),
    [[queuedAi.json().analysis.id, "QUEUED"]]);
  const otherList = await app.inject({ method: "GET", url: `${editorUrl}/edits?document=gdd-gameplay` });
  assert.equal(otherList.statusCode, 200, otherList.body);
  assert.deepEqual(otherList.json().edits, []);
  await processNextAiAnalysis({ prisma, key: "synthetic", encryptionKey: () => key, fetcher, logError: () => {} });
  const aiJob = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: queuedAi.json().analysis.id } });
  assert.equal(aiJob.status, "COMPLETED", aiJob.errorMessage ?? undefined);
  const completedList = await app.inject({ method: "GET", url: `${editorUrl}/edits?document=ui-input-dostepnosc` });
  assert.equal(completedList.statusCode, 200, completedList.body);
  assert.equal(completedList.json().edits[0].status, "COMPLETED");
  const entries = await prisma.tokenEntry.findMany({ where: { userId: owner.id, analysisId: aiJob.id } });
  assert.equal(entries.filter((entry) => entry.kind === "RESERVATION").length, 1);
  assert.equal(entries.filter((entry) => entry.key === `settle:${aiJob.id}`).length, 1);
  const walletAfter = await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: owner.id } });
  assert.ok(walletAfter.balanceMicros < walletBefore.balanceMicros);
  assert.equal(walletAfter.reservedMicros, walletBefore.reservedMicros);
  const aiResult = projectBriefEditorResultSchema.parse(aiJob.result);
  assert.deepEqual(aiResult.document, revised.document);
  assert.deepEqual(aiResult.file, revised.file);
  assert.deepEqual(aiResult.developerFiles?.filter((item) => item.suffix !== uiFile.suffix),
    revised.developerFiles?.filter((item) => item.suffix !== uiFile.suffix));
  const editedUi = aiResult.developerFiles?.find((item) => item.suffix === uiFile.suffix);
  assert.equal(editedUi?.version, uiFile.version + 2);
  assert.equal(editedUi?.snapshot?.layout.text[block.id], "Poprawiony tekst przez AI tylko w dokumencie UI.");
  assert.deepEqual(editedUi?.snapshot?.images, images);
  const staleAi = await app.inject({ method: "POST", url: `${editorUrl}/edits`,
    payload: { ...aiInput, requestKey: randomUUID() } });
  assert.equal(staleAi.statusCode, 409, staleAi.body);
  const latestEditor = await app.inject({ method: "GET", url: `${editorUrl}?document=ui-input-dostepnosc` });
  assert.equal(latestEditor.statusCode, 200, latestEditor.body);
  const current = latestEditor.json();
  const currentBlock = current.blocks.blocks.find((item: { id: string }) => item.id === block.id);
  const queuedStale = await app.inject({ method: "POST", url: `${editorUrl}/edits`, payload: {
    requestKey: randomUUID(), sourceAnalysisId: current.analysisId, sourceUpdatedAt: current.projectUpdatedAt,
    message: "Doprecyzuj ponownie.", developer: { ...aiInput.developer, version: current.version, content: currentBlock.text },
  } });
  assert.equal(queuedStale.statusCode, 202, queuedStale.body);
  await prisma.document.update({ where: { id: uiFile.documentId }, data: { currentVersion: current.version + 1 } });
  const callsBeforeStale = providerCalls;
  await processNextAiAnalysis({ prisma, key: "synthetic", encryptionKey: () => key, fetcher, logError: () => {} });
  const staleJob = await prisma.aiAnalysis.findUniqueOrThrow({ where: { id: queuedStale.json().analysis.id } });
  assert.equal(staleJob.status, "FAILED");
  assert.equal(staleJob.errorCode, "DOCUMENT_VERSION_CONFLICT");
  assert.equal(providerCalls, callsBeforeStale, "A stale PDF must be rejected before any provider request.");
  assert.equal((await prisma.tokenWallet.findUniqueOrThrow({ where: { userId: owner.id } })).reservedMicros,
    walletAfter.reservedMicros);
  await prisma.document.update({ where: { id: uiFile.documentId }, data: { currentVersion: current.version } });
});

test("document pool survives pauses, refunds exactly once and rolls back insufficient funding", async (context) => {
  const databaseUrl = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (
    !databaseUrl ||
    new URL(databaseUrl).hostname !== "127.0.0.1" ||
    new URL(databaseUrl).pathname !== "/project_brief_integration"
  )
    throw new Error("Disposable database required.");
  const prisma = new PrismaClient({
    adapter: new PrismaPg({ connectionString: databaseUrl }),
  });
  context.after(() => prisma.$disconnect());
  const owner = await prisma.user.create({
    data: {
      tokenWallet: { create: { balanceMicros: 1_000_000 } },
    },
  });
  const project = await prisma.project.create({
    data: { userId: owner.id, name: "Pool lifecycle" },
  });
  context.after(async () => {
    await prisma.aiAnalysis.deleteMany({ where: { userId: owner.id } });
    await prisma.projectBriefTokenPool.deleteMany({
      where: { userId: owner.id },
    });
    await prisma.tokenEntry.deleteMany({ where: { userId: owner.id } });
    await prisma.tokenWallet.delete({ where: { userId: owner.id } });
    await prisma.project.delete({ where: { id: project.id } });
    await prisma.auditEvent.deleteMany({ where: { userId: owner.id } });
    await prisma.user.delete({ where: { id: owner.id } });
  });
  const month = new Date().toISOString().slice(0, 7);
  await prisma.aiBudgetPeriod.upsert({
    where: { month },
    create: { month },
    update: {},
  });
  const specification = await prisma.aiAnalysis.create({
    data: {
      userId: owner.id,
      projectId: project.id,
      kind: "PROJECT_BRIEF_SPECIFICATION",
      status: "COMPLETED",
      model: analysisModel,
      budgetMonth: month,
      requestKey: randomUUID(),
      inputFingerprint: "a".repeat(64),
      reservedCostMicros: 100000,
      estimatedCostMicros: 10000,
    },
  });
  const enqueue = (approved = 500) =>
    reserveAiAnalysis(prisma, {
      userId: owner.id,
      projectId: project.id,
      teamId: null,
      kind: "PROJECT_BRIEF",
      requestKey: randomUUID(),
      inputFingerprint: "b".repeat(64),
      inputContext: {
        approvedSpecificationId: specification.id,
        workflowBudgetTokens: approved,
        tokenConsent: "workflow",
      },
    });
  const wallet = () =>
    prisma.tokenWallet.findUniqueOrThrow({ where: { userId: owner.id } });
  let first = await enqueue();
  assert.equal(first.reservedCostMicros, 490000);
  assert.equal((await wallet()).reservedMicros, 490000n);
  const claim = await claimAiAnalysis(prisma);
  assert.equal(claim?.id, first.id);
  assert.ok(claim?.leaseToken);
  await markAiGenerationStarted(prisma, first.id, claim.leaseToken);
  const usage = {
    inputTokens: 1000,
    outputTokens: 100,
    cachedTokens: 0,
    costMicros: 1200,
  };
  first = await settleAiAnalysis(prisma, first.id, claim.leaseToken, {
    status: "PAUSED",
    billing: { kind: "usage", usage },
    errorCode: "SYNTHETIC_PAUSE",
    errorMessage: "Pause",
  });
  assert.equal((await wallet()).balanceMicros, 998000n);
  assert.equal(
    (await wallet()).reservedMicros,
    0n,
    "Unused tokens return to the account when paused.",
  );
  const resumed = await enqueue();
  assert.equal(
    resumed.reservedCostMicros,
    488000,
    "The new total pool funds only the unused amount.",
  );
  assert.equal((await wallet()).reservedMicros, 488000n);
  const resumedClaim = await claimAiAnalysis(prisma);
  assert.ok(resumedClaim?.leaseToken);
  await markAiGenerationStarted(prisma, resumed.id, resumedClaim.leaseToken);
  await prisma.aiAnalysis.update({
    where: { id: resumed.id },
    data: {
      result: {
        projectBriefProgress: {
          costMicros: 1200,
          uncertainReserveMicros: 101200,
        },
      },
    },
  });
  const unknown = await settleAiAnalysis(
    prisma,
    resumed.id,
    resumedClaim.leaseToken,
    {
      status: "UNKNOWN",
      errorCode: "SYNTHETIC_500",
      errorMessage: "Unconfirmed",
    },
  );
  assert.equal(
    unknown.reservedCostMicros,
    resumed.reservedCostMicros,
    "The historical cost ceiling remains intact for database settlement checks.",
  );
  assert.equal(
    unknown.estimatedCostMicros,
    1200,
    "Confirmed usage is accounted while the unknown request stays uncertain.",
  );
  assert.equal(
    (await wallet()).reservedMicros,
    0n,
    "Unused tokens return immediately after an uncertain interruption.",
  );
  assert.equal(
    (
      await prisma.projectBriefTokenPool.findUniqueOrThrow({
        where: { id: specification.id },
      })
    ).closedAt !== null,
    true,
    "An interrupted document pool is closed and can be reapproved with a new total.",
  );
  await prisma.$transaction((tx) =>
    closeBriefTokenPools(tx, owner.id, project.id),
  );
  assert.equal((await wallet()).reservedMicros, 0n);
  await prisma.$transaction((tx) =>
    closeBriefTokenPools(tx, owner.id, project.id),
  );
  assert.equal(
    (await wallet()).reservedMicros,
    0n,
    "Repeating a refund cannot double-credit the wallet.",
  );
  assert.equal(
    (await wallet()).balanceMicros,
    996000n,
    "Confirmed calls are charged; the uncertain portion is not.",
  );
  await assert.rejects(
    enqueue(5000),
    (error: unknown) =>
      error instanceof ApiError && error.code === "TOKENS_INSUFFICIENT",
  );
  assert.equal(
    (await wallet()).reservedMicros,
    0n,
    "Insufficient funding is fully atomic.",
  );
  const completedJob = await enqueue(600);
  const completedClaim = await claimAiAnalysis(prisma);
  assert.ok(completedClaim?.leaseToken);
  await markAiGenerationStarted(
    prisma,
    completedJob.id,
    completedClaim.leaseToken,
  );
  await settleAiAnalysis(prisma, completedJob.id, completedClaim.leaseToken, {
    status: "COMPLETED",
    usage,
    providerResponseId: "synthetic",
    apply: async () => ({ summary: "Synthetic document" }),
  });
  assert.equal((await wallet()).balanceMicros, 994000n);
  assert.equal(
    (await wallet()).reservedMicros,
    0n,
    "Completion releases the entire remaining pool.",
  );
  assert.equal(
    await prisma.projectBriefTokenPool.count({
      where: { userId: owner.id, closedAt: null },
    }),
    0,
  );

  const app = Fastify();
  context.after(() => app.close());
  await prisma.projectBriefCheckpoint.create({
    data: {
      analysisId: unknown.id,
      checkpointKey: "provider:latest",
      phase: "provider",
      inputHash: "c".repeat(64),
      result: {},
      costMicros: 2200,
    },
  });
  registerAnalysisRoutes(app, {
    prisma,
    enabled: () => true,
    authenticate: async () => owner.id,
    fetcher: async () => {
      throw new Error("Resetting a pool must not contact the provider.");
    },
  });
  for (const action of ["reset", "survey"] as const) {
    const waiting = await enqueue(600);
    const waitingClaim = await claimAiAnalysis(prisma);
    assert.ok(waitingClaim?.leaseToken);
    await settleAiAnalysis(prisma, waiting.id, waitingClaim.leaseToken, {
      status: "PAUSED",
      billing: { kind: "not_charged" },
      errorCode: "SYNTHETIC_PAUSE",
      errorMessage: "Pause",
    });
    const before = await wallet();
    assert.equal(
      before.reservedMicros,
      0n,
      "A paused document returns every unused token to the wallet.",
    );
    const request = {
      method: action === "reset" ? ("POST" as const) : ("DELETE" as const),
      url: `/api/workspace/projects/${project.id}/${action === "reset" ? "brief-generations/reset" : "brief-survey"}`,
    };
    const response = await app.inject(request);
    assert.equal(response.statusCode, 200, response.body);
    assert.equal((await wallet()).reservedMicros, 0n);
    assert.equal((await wallet()).balanceMicros, before.balanceMicros);
    assert.equal((await app.inject(request)).statusCode, 200);
    assert.equal(
      (await wallet()).reservedMicros,
      0n,
      "Repeated reset cannot return funds twice.",
    );
    const savedUnknown = await prisma.aiAnalysis.findUniqueOrThrow({
      where: { id: unknown.id },
    });
    assert.equal(
      z
        .object({ projectBriefProgress: z.object({ costMicros: z.number() }) })
        .parse(savedUnknown.result).projectBriefProgress.costMicros,
      2200,
      "Reset preserves the newest confirmed usage before deleting provider checkpoints.",
    );
  }
  const legacy = await prisma.aiAnalysis.create({
    data: {
      userId: owner.id,
      projectId: project.id,
      kind: "PROJECT_BRIEF",
      status: "UNKNOWN",
      model: analysisModel,
      budgetMonth: month,
      requestKey: randomUUID(),
      inputFingerprint: "d".repeat(64),
      reservedCostMicros: 0,
      walletReservation: true,
      result: {
        projectBriefProgress: {
          costMicros: 2000,
          uncertainReserveMicros: 52000,
        },
      },
    },
  });
  const periodBefore = await prisma.aiBudgetPeriod.findUniqueOrThrow({
    where: { month },
  });
  await prisma.$transaction((tx) =>
    compactUncertainProjectBriefReservation(tx, legacy.id),
  );
  assert.equal(
    (await wallet()).reservedMicros,
    0n,
    "A historical zero hold no longer blocks resuming.",
  );
  assert.equal(
    (await prisma.aiBudgetPeriod.findUniqueOrThrow({ where: { month } }))
      .reservedMicros,
    periodBefore.reservedMicros,
  );
  const repaired = await prisma.aiAnalysis.findUniqueOrThrow({
    where: { id: legacy.id },
  });
  await prisma.$transaction((tx) =>
    compactUncertainProjectBriefReservation(tx, repaired.id),
  );
  assert.equal(
    (await wallet()).reservedMicros,
    0n,
    "Releasing a legacy hold is idempotent.",
  );
  const ledger = await prisma.tokenEntry.aggregate({
    where: { userId: owner.id },
    _sum: { reservedDelta: true, amountMicros: true },
  });
  assert.equal(ledger._sum.reservedDelta, (await wallet()).reservedMicros);
  assert.equal(
    1_000_000n + ledger._sum.amountMicros!,
    (await wallet()).balanceMicros,
  );
});

test("brief draft retains large multi-document chat histories", async (context) => {
  const databaseUrl = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== "127.0.0.1" ||
      new URL(databaseUrl).pathname !== "/project_brief_integration")
    throw new Error("Disposable database required.");
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const owner = await prisma.user.create({ data: {} });
  const project = await prisma.project.create({ data: { userId: owner.id, name: "Chat history" } });
  context.after(async () => {
    await prisma.project.delete({ where: { id: project.id } });
    await prisma.user.delete({ where: { id: owner.id } });
  });
  const app = Fastify();
  context.after(() => app.close());
  registerAnalysisRoutes(app, {
    prisma,
    enabled: () => true,
    authenticate: async () => owner.id,
    fetcher: async () => { throw new Error("No provider call expected."); },
  });
  const draft = {
    mode: "basic",
    step: 1,
    survey: { audience: "Ankieta" },
    referenceImages: [],
    assistantConversation: {
      activeTopicId: "pdf-24",
      messages: [{ question: "Aktywne", answer: "Zapisane" }],
      topics: Array.from({ length: 25 }, (_, topic) => ({
        id: `pdf-${topic}`,
        title: `PDF ${topic}`,
        document: { projectId: project.id, documentKey: `document-${topic}` },
        messages: Array.from({ length: 110 }, (_, index) => ({
          question: `Pytanie ${topic}/${index}`,
          answer: `Odpowiedź ${topic}/${index}: ${"szczegóły ".repeat(12)}`,
        })),
        state: {},
      })),
    },
  };
  assert.ok(Buffer.byteLength(JSON.stringify(draft)) > 128 * 1024);
  const endpoint = `/api/workspace/projects/${project.id}/brief-survey`;
  const saved = await app.inject({ method: "PUT", url: endpoint, payload: draft });
  assert.equal(saved.statusCode, 200, saved.body);
  const restored = await app.inject({ method: "GET", url: endpoint });
  assert.equal(restored.statusCode, 200, restored.body);
  assert.deepEqual(restored.json().draft, draft);
  const tooLarge = {
    ...draft,
    assistantConversation: {
      ...draft.assistantConversation,
      topics: [{
        ...draft.assistantConversation.topics[0],
        messages: Array.from({ length: 360 }, () => ({
          question: "Pytanie",
          answer: "x".repeat(12_000),
        })),
      }],
    },
  };
  assert.ok(Buffer.byteLength(JSON.stringify(tooLarge)) > 4 * 1024 * 1024);
  const refused = await app.inject({ method: "PUT", url: endpoint, payload: tooLarge });
  assert.equal(refused.statusCode, 413, refused.body);
  const afterRefusal = await app.inject({ method: "GET", url: endpoint });
  assert.deepEqual(afterRefusal.json().draft, draft);
});

test("active brief discovery restores only the latest own live-project attempt without starting generation", async (context) => {
  const databaseUrl = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (!databaseUrl) throw new Error("Disposable database required.");
  const url = new URL(databaseUrl);
  if (
    url.hostname !== "127.0.0.1" ||
    url.pathname !== "/project_brief_integration"
  ) {
    throw new Error("Refusing to use a non-disposable project brief database.");
  }
  const prisma = new PrismaClient({
    adapter: new PrismaPg({ connectionString: databaseUrl }),
  });
  context.after(() => prisma.$disconnect());
  const owner = await prisma.user.create({ data: {} });
  const stranger = await prisma.user.create({ data: {} });
  context.after(async () => {
    const userId = { in: [owner.id, stranger.id] };
    await prisma.auditEvent.deleteMany({ where: { userId } });
    await prisma.aiAnalysis.deleteMany({ where: { userId } });
    await prisma.project.deleteMany({ where: { userId } });
    await prisma.user.deleteMany({ where: { id: userId } });
  });
  const project = await prisma.project.create({
    data: { userId: owner.id, name: "Recovery" },
  });
  const otherProject = await prisma.project.create({
    data: { userId: stranger.id, name: "Private" },
  });
  const archived = await prisma.project.create({
    data: { userId: owner.id, name: "Archived", deletedAt: new Date() },
  });
  const survey = projectBriefSurveySchema.parse({
    projectType: "application",
    platforms: ["web"],
    languages: ["polish"],
    monetization: "free",
    audience: "Operators",
    objective: "Manage project work reliably.",
    shortDescription: "A project workflow application.",
    keyFeatures: ["Task management"],
  });
  const month = new Date().toISOString().slice(0, 7);
  await prisma.aiBudgetPeriod.upsert({
    where: { month },
    create: { month },
    update: {},
  });
  let timestamp = Date.now();
  const create = (
    userId: string,
    projectId: string,
    status: "QUEUED" | "RUNNING" | "PAUSED" | "UNKNOWN" | "COMPLETED",
    edit = false,
  ) =>
    prisma.aiAnalysis.create({
      data: {
        userId,
        projectId,
        kind: "PROJECT_BRIEF",
        status,
        model: analysisModel,
        requestKey: randomUUID(),
        budgetMonth: month,
        inputFingerprint: createHash("sha256")
          .update(randomUUID())
          .digest("hex"),
        reservedCostMicros: 123000,
        estimatedCostMicros: 123000,
        createdAt: new Date(timestamp++),
        inputContext: {
          survey,
          documentMode: "complete",
          generationStage: "generate",
          ...(edit ? { mode: "edit" } : {}),
        },
      },
    });
  const app = Fastify();
  context.after(() => app.close());
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError)
      return reply.code(error.statusCode).send({ error: { code: error.code } });
    return reply.code(500).send(error);
  });
  registerAnalysisRoutes(app, {
    prisma,
    enabled: () => true,
    authenticate: async (request, mutation) => {
      assert.equal(mutation, false);
      if (request.headers.authorization !== "Bearer owner")
        throw new ApiError(401, "UNAUTHORIZED", "Unauthorized");
      return owner.id;
    },
    fetcher: async () => {
      throw new Error("Discovery must never call a paid provider.");
    },
  });
  const discover = () =>
    app.inject({
      method: "GET",
      url: "/api/workspace/project-brief/active",
      headers: { authorization: "Bearer owner" },
    });
  assert.equal(
    (
      await app.inject({
        method: "GET",
        url: "/api/workspace/project-brief/active",
      })
    ).statusCode,
    401,
  );
  assert.deepEqual((await discover()).json(), {
    analysis: null,
    recovery: null,
  });
  await create(stranger.id, otherProject.id, "QUEUED");
  for (const status of ["QUEUED", "RUNNING", "PAUSED", "UNKNOWN"] as const) {
    const job = await create(owner.id, project.id, status);
    await create(owner.id, archived.id, "PAUSED");
    const before = await prisma.aiAnalysis.count();
    const response = await discover();
    assert.equal(response.statusCode, 200);
    assert.equal(response.headers["cache-control"], "private, no-store");
    const body = response.json();
    assert.equal(body.analysis.id, job.id);
    assert.equal(body.analysis.projectId, project.id);
    assert.equal(body.analysis.status, status);
    assert.equal("adminCostUsd" in body.analysis, false);
    assert.deepEqual(body.recovery.survey, survey);
    assert.equal(body.recovery.documentMode, "complete");
    assert.equal(body.recovery.generationStage, "generate");
    assert.equal(await prisma.aiAnalysis.count(), before);
    await prisma.aiAnalysis.update({
      where: { id: job.id },
      data: { status: "COMPLETED" },
    });
  }
  await create(owner.id, project.id, "PAUSED");
  await create(owner.id, project.id, "COMPLETED");
  assert.deepEqual((await discover()).json(), {
    analysis: null,
    recovery: null,
  });
  const edit = await create(owner.id, project.id, "RUNNING", true);
  assert.deepEqual((await discover()).json(), {
    analysis: null,
    recovery: null,
  });
  await prisma.aiAnalysis.update({
    where: { id: edit.id },
    data: { status: "COMPLETED" },
  });
  const specification = await create(owner.id, project.id, "QUEUED");
  await prisma.aiAnalysis.update({
    where: { id: specification.id },
    data: {
      kind: "PROJECT_BRIEF_SPECIFICATION",
      inputContext: { survey, documentMode: "extended" },
    },
  });
  await prisma.user.update({
    where: { id: owner.id },
    data: { role: "ADMIN" },
  });
  const restored = (await discover()).json();
  assert.equal(restored.analysis.id, specification.id);
  assert.equal(restored.recovery.generationStage, "specification");
  assert.equal(restored.recovery.documentMode, "extended");
  assert.equal("adminCostUsd" in restored.analysis, false);
  await prisma.aiAnalysis.update({
    where: { id: specification.id },
    data: { status: "COMPLETED" },
  });
  const completedGeneration = await create(
    owner.id,
    project.id,
    "COMPLETED",
  );
  const recoveredSurvey = await app.inject({
    method: "GET",
    url: `/api/workspace/projects/${project.id}/brief-survey`,
    headers: { authorization: "Bearer owner" },
  });
  assert.equal(recoveredSurvey.statusCode, 200, recoveredSurvey.body);
  assert.deepEqual(recoveredSurvey.json().draft, {
    mode: "complete",
    survey,
    referenceImages: [],
    step: 3,
    analysisId: completedGeneration.id,
    generationStage: "generate",
    approvedSpecificationId: null,
    resumeAnalysisId: null,
    workflowBudgetTokens: null,
  });
  const restart = await prisma.auditEvent.create({
    data: {
      userId: owner.id,
      action: "PROJECT_BRIEF_RESTARTED",
      targetType: "Project",
      targetId: project.id,
    },
  });
  const retainedSurvey = {
    mode: "complete",
    survey,
    referenceImages: [],
    step: 3,
  };
  await prisma.project.update({
    where: { id: project.id },
    data: { briefSurveyDraft: retainedSurvey },
  });
  const afterRestart = await app.inject({
    method: "GET",
    url: `/api/workspace/projects/${project.id}/brief-survey`,
    headers: { authorization: "Bearer owner" },
  });
  assert.deepEqual(afterRestart.json().draft, retainedSurvey);
  const newGeneration = await create(owner.id, project.id, "COMPLETED");
  await prisma.$executeRaw`
    UPDATE "AiAnalysis" SET "createdAt" = (
      SELECT "createdAt" + interval '1 microsecond' FROM "AuditEvent"
      WHERE "id" = ${restart.id}
    ) WHERE "id" = ${newGeneration.id}
  `;
  const afterNewGeneration = await app.inject({
    method: "GET",
    url: `/api/workspace/projects/${project.id}/brief-survey`,
    headers: { authorization: "Bearer owner" },
  });
  assert.equal(afterNewGeneration.json().draft.analysisId, newGeneration.id);
  const deletedProjectJob = await create(owner.id, archived.id, "PAUSED");
  const deletedProjectRecovery = (await discover()).json();
  assert.equal(deletedProjectRecovery.analysis.id, deletedProjectJob.id);
  assert.equal(deletedProjectRecovery.analysis.projectId, archived.id);
});

test("pending project list excludes completed, deleted and reset projects", async (context) => {
  const databaseUrl = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (!databaseUrl || new URL(databaseUrl).hostname !== "127.0.0.1" ||
      new URL(databaseUrl).pathname !== "/project_brief_integration") throw new Error("Disposable database required.");
  const prisma = new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  context.after(() => prisma.$disconnect());
  const owner = await prisma.user.create({ data: {} });
  const stranger = await prisma.user.create({ data: {} });
  context.after(async () => {
    const userId = { in: [owner.id, stranger.id] };
    await prisma.auditEvent.deleteMany({ where: { userId } });
    await prisma.aiAnalysis.deleteMany({ where: { userId } });
    await prisma.project.deleteMany({ where: { userId } });
    await prisma.user.deleteMany({ where: { id: userId } });
  });
  const month = new Date().toISOString().slice(0, 7);
  await prisma.aiBudgetPeriod.upsert({ where: { month }, create: { month }, update: {} });
  const project = (userId: string, name: string, deletedAt?: Date) =>
    prisma.project.create({ data: { userId, name, deletedAt } });
  const first = await project(owner.id, "First");
  const second = await project(owner.id, "Second");
  const deleted = await project(owner.id, "Deleted", new Date());
  const other = await project(stranger.id, "Other");
  let time = Date.now() - 10_000;
  const job = (userId: string, projectId: string, status: "PAUSED" | "COMPLETED", specification = false) =>
    prisma.aiAnalysis.create({ data: {
      userId, projectId, status,
      kind: specification ? "PROJECT_BRIEF_SPECIFICATION" : "PROJECT_BRIEF",
      model: analysisModel, requestKey: randomUUID(), budgetMonth: month,
      inputFingerprint: createHash("sha256").update(randomUUID()).digest("hex"),
      reservedCostMicros: 1000, estimatedCostMicros: 1000, createdAt: new Date(time++),
      inputContext: { survey: { shortDescription: "Survey" },
        generationStage: specification ? "specification" : "generate" },
    } });
  const firstJob = await job(owner.id, first.id, "PAUSED");
  const secondJob = await job(owner.id, second.id, "COMPLETED", true);
  await job(owner.id, deleted.id, "PAUSED");
  await job(stranger.id, other.id, "PAUSED");
  const app = Fastify();
  context.after(() => app.close());
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.code(error.statusCode).send({ error: { code: error.code } });
    return reply.code(500).send(error);
  });
  registerAnalysisRoutes(app, {
    prisma, enabled: () => true,
    authenticate: async request => {
      if (request.headers.authorization !== "Bearer owner") throw new ApiError(401, "UNAUTHORIZED", "Unauthorized");
      return owner.id;
    },
    fetcher: async () => { throw new Error("Discovery must not call a provider."); },
  });
  assert.equal((await app.inject({ method: "GET", url: "/api/workspace/project-brief/pending" })).statusCode, 401);
  const pending = async () => {
    const response = await app.inject({
      method: "GET", url: "/api/workspace/project-brief/pending", headers: { authorization: "Bearer owner" },
    });
    assert.equal(response.statusCode, 200, response.body);
    assert.equal(response.headers["cache-control"], "private, no-store");
    return response.json().generations as Array<{ analysis: { id: string; projectId: string }; recovery: { generationStage: string } }>;
  };
  let result = await pending();
  assert.deepEqual(new Set(result.map(item => item.analysis.id)), new Set([firstJob.id, secondJob.id]));
  assert.equal(result.find(item => item.analysis.id === secondJob.id)?.recovery.generationStage, "specification");
  await job(owner.id, first.id, "COMPLETED");
  result = await pending();
  assert.deepEqual(result.map(item => item.analysis.id), [secondJob.id]);
  await prisma.auditEvent.create({ data: {
    userId: owner.id, action: "PROJECT_BRIEF_RESTARTED", targetType: "Project", targetId: second.id,
  } });
  assert.deepEqual(await pending(), []);
  const resumed = await job(owner.id, second.id, "PAUSED");
  await prisma.$executeRaw`
    UPDATE "AiAnalysis" SET "createdAt" = (
      SELECT "createdAt" + interval '1 microsecond' FROM "AuditEvent"
      WHERE "userId" = ${owner.id} AND "targetId" = ${second.id}
        AND "action" = 'PROJECT_BRIEF_RESTARTED'
    ) WHERE "id" = ${resumed.id}
  `;
  assert.equal((await pending()).length, 1);
  await prisma.project.update({ where: { id: second.id }, data: { deletedAt: new Date() } });
  assert.deepEqual(await pending(), []);
});

test("restarting a project brief removes generated state but keeps survey references and token history", async (context) => {
  const databaseUrl = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (
    !databaseUrl ||
    new URL(databaseUrl).hostname !== "127.0.0.1" ||
    new URL(databaseUrl).pathname !== "/project_brief_integration"
  )
    throw new Error("Disposable database required.");
  const prisma = new PrismaClient({
    adapter: new PrismaPg({ connectionString: databaseUrl }),
  });
  context.after(() => prisma.$disconnect());
  const owner = await prisma.user.create({ data: {} });
  const stranger = await prisma.user.create({ data: {} });
  context.after(async () => {
    const userIds = { in: [owner.id, stranger.id] };
    await prisma.documentVersion.deleteMany({
      where: { document: { project: { userId: userIds } } },
    });
    await prisma.document.deleteMany({
      where: { project: { userId: userIds } },
    });
    await prisma.workspaceFile.deleteMany({ where: { userId: userIds } });
    await prisma.aiAnalysis.deleteMany({ where: { userId: userIds } });
    await prisma.project.deleteMany({ where: { userId: userIds } });
    await prisma.auditEvent.deleteMany({ where: { userId: userIds } });
    await prisma.user.deleteMany({ where: { id: userIds } });
  });
  const project = await prisma.project.create({
    data: { userId: owner.id, name: "Restart brief" },
  });
  const foreignProject = await prisma.project.create({
    data: { userId: stranger.id, name: "Private brief" },
  });
  const month = new Date().toISOString().slice(0, 7);
  await prisma.aiBudgetPeriod.upsert({
    where: { month },
    create: { month },
    update: {},
  });
  const createAttempt = (
    userId: string,
    projectId: string,
    status: "PAUSED" | "RUNNING",
  ) =>
    prisma.aiAnalysis.create({
      data: {
        userId,
        projectId,
        kind: "PROJECT_BRIEF",
        status,
        model: analysisModel,
        budgetMonth: month,
        requestKey: randomUUID(),
        reservedCostMicros: 123000,
        estimatedCostMicros: 40000,
        inputTokens: 12,
        outputTokens: 5,
        cachedTokens: 0,
        inputFingerprint: createHash("sha256")
          .update(randomUUID())
          .digest("hex"),
        inputContext: {
          survey: { shortDescription: "Keep survey" },
          generationStage: "generate",
        },
        result: {},
      },
    });
  const savedAttempt = await createAttempt(owner.id, project.id, "PAUSED");
  const activeAttempt = await createAttempt(owner.id, project.id, "RUNNING");
  const referenceImage = await prisma.workspaceFile.create({
    data: {
      userId: owner.id,
      projectId: project.id,
      filename: "reference.png",
      sizeBytes: 3,
      contentHash: createHash("sha256").update("reference").digest("hex"),
      encryptedContent: "encrypted-reference",
      isProjectBriefReferenceImage: true,
    },
  });
  const generatedPdf = await prisma.workspaceFile.create({
    data: {
      userId: owner.id,
      projectId: project.id,
      filename: "generated.pdf",
      sizeBytes: 3,
      contentHash: createHash("sha256").update("pdf").digest("hex"),
      encryptedContent: "encrypted-pdf",
    },
  });
  const generatedDocument = await prisma.document.create({
    data: {
      projectId: project.id,
      filename: generatedPdf.filename,
      versions: {
        create: {
          uploadedById: owner.id,
          version: 1,
          contentHash: generatedPdf.contentHash,
          sizeBytes: generatedPdf.sizeBytes,
          pageCount: 1,
          encryptedContent: "encrypted-pdf",
          extractedText: "Generated result",
        },
      },
    },
  });
  await prisma.project.update({
    where: { id: project.id },
    data: {
      description: "Generated result",
      brief: "Generated result",
      briefSurveyDraft: {
        mode: "complete",
        step: 3,
        survey: {
          shortDescription: "Keep survey",
          referenceImageIds: [referenceImage.id],
        },
        referenceImages: [
          { id: referenceImage.id, filename: referenceImage.filename },
        ],
        analysisId: savedAttempt.id,
        generationStage: "generate",
        workflowBudgetTokens: 900,
      },
    },
  });
  await prisma.aiAnalysis.update({
    where: { id: savedAttempt.id },
    data: {
      result: {
        file: {
          id: generatedPdf.id,
          filename: generatedPdf.filename,
          sizeBytes: generatedPdf.sizeBytes,
        },
        artworkFiles: [],
        summary: "Generated result",
      },
    },
  });
  await prisma.projectBriefCheckpoint.create({
    data: {
      analysisId: savedAttempt.id,
      checkpointKey: "chapter:one",
      phase: "chapter",
      inputHash: createHash("sha256").update("checkpoint").digest("hex"),
      result: { text: "Saved chapter" },
    },
  });
  await prisma.projectBriefQueuedEdit.create({
    data: {
      userId: owner.id,
      projectId: project.id,
      analysisId: savedAttempt.id,
      requestKey: randomUUID(),
      targetKind: "chapter",
      targetId: "one",
      message: "Revise this chapter",
    },
  });

  const app = Fastify();
  context.after(() => app.close());
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError)
      return reply.code(error.statusCode).send({ error: { code: error.code } });
    return reply.code(500).send(error);
  });
  registerAnalysisRoutes(app, {
    prisma,
    enabled: () => true,
    authenticate: async (request, mutation) => {
      assert.equal(mutation, true);
      if (request.headers.authorization !== "******")
        throw new ApiError(401, "UNAUTHORIZED", "Unauthorized");
      return owner.id;
    },
    fetcher: async () => {
      throw new Error("Reset must never call a paid provider.");
    },
  });
  const reset = (projectId: string) =>
    app.inject({
      method: "POST",
      url: `/api/workspace/projects/${projectId}/brief-generations/reset`,
      headers: { authorization: "******" },
    });
  const blocked = await reset(project.id);
  assert.equal(blocked.statusCode, 409);
  assert.equal(blocked.json().error.code, "PROJECT_BRIEF_RESET_ACTIVE");
  assert.equal(
    await prisma.projectBriefCheckpoint.count({
      where: { analysisId: savedAttempt.id },
    }),
    1,
  );
  await prisma.aiAnalysis.update({
    where: { id: activeAttempt.id },
    data: { status: "PAUSED" },
  });
  const response = await reset(project.id);
  assert.equal(response.statusCode, 200, response.body);
  assert.equal(
    await prisma.projectBriefCheckpoint.count({
      where: { analysisId: savedAttempt.id },
    }),
    0,
  );
  assert.equal(
    await prisma.projectBriefQueuedEdit.count({
      where: { projectId: project.id },
    }),
    0,
  );
  assert.equal(
    await prisma.workspaceFile.findUnique({ where: { id: generatedPdf.id } }),
    null,
  );
  assert.equal(
    await prisma.document.findUnique({ where: { id: generatedDocument.id } }),
    null,
  );
  assert.ok(
    await prisma.workspaceFile.findUnique({ where: { id: referenceImage.id } }),
  );
  const clearedAttempt = await prisma.aiAnalysis.findUniqueOrThrow({
    where: { id: savedAttempt.id },
  });
  assert.equal(clearedAttempt.result, null);
  assert.equal(clearedAttempt.status, "PAUSED");
  assert.equal(clearedAttempt.inputTokens, 12);
  assert.equal(clearedAttempt.estimatedCostMicros, 40000);
  const clearedProject = await prisma.project.findUniqueOrThrow({
    where: { id: project.id },
  });
  assert.equal(clearedProject.description, "");
  assert.equal(clearedProject.brief, "");
  const clearedDraft = clearedProject.briefSurveyDraft;
  assert.deepEqual(clearedDraft, {
    mode: "complete",
    step: 3,
    survey: {
      shortDescription: "Keep survey",
      referenceImageIds: [referenceImage.id],
    },
    referenceImages: [
      { id: referenceImage.id, filename: referenceImage.filename },
    ],
  });
  assert.equal((await reset(foreignProject.id)).statusCode, 404);
});

test("brief token totals survive multiple resumptions, reload and unknown outcomes without charging twice", async (context) => {
  const databaseUrl = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (
    !databaseUrl ||
    new URL(databaseUrl).hostname !== "127.0.0.1" ||
    new URL(databaseUrl).pathname !== "/project_brief_integration"
  )
    throw new Error("Disposable database required.");
  const prisma = new PrismaClient({
    adapter: new PrismaPg({ connectionString: databaseUrl }),
  });
  context.after(() => prisma.$disconnect());
  const owner = await prisma.user.create({ data: {} });
  const stranger = await prisma.user.create({ data: {} });
  context.after(async () => {
    const userId = { in: [owner.id, stranger.id] };
    await prisma.aiAnalysis.deleteMany({ where: { userId } });
    await prisma.project.deleteMany({ where: { userId } });
    await prisma.user.deleteMany({ where: { id: userId } });
  });
  const project = await prisma.project.create({
    data: { userId: owner.id, name: "Token continuity" },
  });
  const month = new Date().toISOString().slice(0, 7);
  await prisma.aiBudgetPeriod.upsert({
    where: { month },
    create: { month },
    update: {},
  });
  const survey = { shortDescription: "One unchanged questionnaire." };
  const create = (data: {
    kind: "PROJECT_BRIEF" | "PROJECT_BRIEF_SPECIFICATION";
    status: "QUEUED" | "PAUSED" | "COMPLETED" | "UNKNOWN";
    cost: number | null;
    parent?: string;
    specification?: string;
    userId?: string;
  }) =>
    prisma.aiAnalysis.create({
      data: {
        userId: data.userId ?? owner.id,
        projectId: project.id,
        kind: data.kind,
        status: data.status,
        model: analysisModel,
        budgetMonth: month,
        requestKey: randomUUID(),
        reservedCostMicros: data.status === "UNKNOWN" ? 50000 : 100000,
        estimatedCostMicros: data.cost,
        inputTokens: data.cost === null ? 0 : 1000,
        outputTokens: data.cost === null ? 0 : 100,
        cachedTokens: 0,
        inputFingerprint: createHash("sha256")
          .update(randomUUID())
          .digest("hex"),
        inputContext: {
          survey,
          documentMode: "basic",
          generationStage:
            data.kind === "PROJECT_BRIEF" ? "generate" : "specification",
          ...(data.parent ? { resumeAnalysisId: data.parent } : {}),
          ...(data.specification
            ? { approvedSpecificationId: data.specification }
            : {}),
        },
      },
    });
  const specification = await create({
    kind: "PROJECT_BRIEF_SPECIFICATION",
    status: "COMPLETED",
    cost: 10000,
  });
  const first = await create({
    kind: "PROJECT_BRIEF",
    status: "PAUSED",
    cost: 20000,
    specification: specification.id,
  });
  const unknown = await create({
    kind: "PROJECT_BRIEF",
    status: "UNKNOWN",
    cost: null,
    parent: first.id,
    specification: specification.id,
  });
  await prisma.aiAnalysis.update({
    where: { id: unknown.id },
    data: {
      result: {
        projectBriefProgress: {
          costMicros: 25000,
          inputTokens: 2000,
          outputTokens: 200,
        },
      },
    },
  });
  await prisma.projectBriefCheckpoint.create({
    data: {
      analysisId: unknown.id,
      checkpointKey: "provider:chapter:latest",
      phase: "provider_response_saved",
      inputHash: unknown.inputFingerprint,
      costMicros: 30000,
      result: { encrypted: "synthetic" },
    },
  });
  let latest = await create({
    kind: "PROJECT_BRIEF",
    status: "QUEUED",
    cost: null,
    parent: unknown.id,
    specification: specification.id,
  });
  const queued = await projectBriefUsageSummary(prisma, latest);
  assert.deepEqual(queued, {
    currentCostMicros: 0,
    previousAttemptsCostMicros: 50000,
    specificationCostMicros: 10000,
    totalCostMicros: 60000,
    unresolvedReservationMicros: 0,
    inputTokens: 4000,
    outputTokens: 400,
    cachedTokens: 0,
  });
  latest = await prisma.aiAnalysis.update({
    where: { id: latest.id },
    data: {
      status: "RUNNING",
      result: {
        projectBriefProgress: { phase: "chapter_started", costMicros: 5000 },
      },
    },
  });
  const running = await projectBriefUsageSummary(prisma, latest);
  assert.equal(running!.totalCostMicros, 65000);
  assert.equal(running!.currentCostMicros, 5000);
  // A reused domain checkpoint belongs to a prior charge, not another charge in this attempt.
  await prisma.projectBriefCheckpoint.create({
    data: {
      analysisId: latest.id,
      checkpointKey: "chapter:reused",
      phase: "chapter_reused",
      inputHash: latest.inputFingerprint,
      costMicros: 20000,
      result: {},
    },
  });
  const app = Fastify();
  context.after(() => app.close());
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError)
      return reply.code(error.statusCode).send({ error: { code: error.code } });
    return reply.code(500).send(error);
  });
  registerAnalysisRoutes(app, {
    prisma,
    enabled: () => true,
    authenticate: async () => owner.id,
    fetcher: async () => {
      throw new Error("Usage reads must never call a paid provider.");
    },
  });
  const read = async (url: string) => {
    const response = await app.inject({ method: "GET", url });
    assert.equal(response.statusCode, 200, response.body);
    return response.json().analysis;
  };
  for (const url of [
    `/api/workspace/analyses/${latest.id}`,
    "/api/workspace/project-brief/active",
    `/api/workspace/projects/${project.id}/brief-generations/requests/${latest.requestKey}`,
    `/api/workspace/analyses/${latest.id}`,
  ]) {
    const dto = await read(url);
    assert.deepEqual(dto.projectBriefUsage, running);
    assert.equal(dto.chargedTokens, null);
    assert.equal("adminCostUsd" in dto, false);
  }
  const unknownDto = await read(`/api/workspace/analyses/${unknown.id}`);
  assert.equal(unknownDto.reservedTokens, 0);
  assert.equal(unknownDto.reservationHeldMicros, 0);
  latest = await prisma.aiAnalysis.update({
    where: { id: latest.id },
    data: {
      status: "PAUSED",
      estimatedCostMicros: 7000,
    },
  });
  const resumed = await create({
    kind: "PROJECT_BRIEF",
    status: "QUEUED",
    cost: null,
    parent: latest.id,
    specification: specification.id,
  });
  const resumedDto = await read(`/api/workspace/analyses/${resumed.id}`);
  assert.equal(resumedDto.projectBriefUsage.totalCostMicros, 67000);
  assert.equal(resumedDto.projectBriefUsage.previousAttemptsCostMicros, 57000);
  assert.equal(resumedDto.projectBriefUsage.specificationCostMicros, 10000);
  assert.equal(resumedDto.projectBriefUsage.currentCostMicros, 0);
  assert.equal(resumedDto.projectBriefUsage.unresolvedReservationMicros, 0);
  assert.equal(
    await prisma.tokenEntry.count({ where: { userId: owner.id } }),
    0,
  );
  await prisma.aiAnalysis.update({
    where: { id: resumed.id },
    data: { status: "PAUSED", estimatedCostMicros: 0 },
  });
  const privateParent = await create({
    kind: "PROJECT_BRIEF",
    status: "PAUSED",
    cost: 99999,
    userId: stranger.id,
  });
  const invalid = await create({
    kind: "PROJECT_BRIEF",
    status: "QUEUED",
    cost: null,
    parent: privateParent.id,
  });
  assert.equal(
    (
      await app.inject({
        method: "GET",
        url: `/api/workspace/analyses/${invalid.id}`,
      })
    ).statusCode,
    409,
  );
  const cycle = await prisma.aiAnalysis.update({
    where: { id: invalid.id },
    data: { inputContext: { survey, resumeAnalysisId: invalid.id } },
  });
  await assert.rejects(() => projectBriefUsageSummary(prisma, cycle), {
    code: "PROJECT_BRIEF_RESUME_CHAIN_INVALID",
  });
});

test("project questionnaire persists and generated PDFs remain staged until every item is approved", async (context) => {
  const databaseUrl = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
  if (!databaseUrl)
    throw new Error(
      "Set PROJECT_BRIEF_TEST_DATABASE_URL to a disposable database.",
    );
  const url = new URL(databaseUrl);
  if (
    url.hostname !== "127.0.0.1" ||
    url.pathname !== "/project_brief_integration"
  ) {
    throw new Error("Refusing to use a non-disposable project brief database.");
  }
  const prisma = new PrismaClient({
    adapter: new PrismaPg({ connectionString: databaseUrl }),
  });
  context.after(() => prisma.$disconnect());
  const encryptionKey = Buffer.alloc(32, 7).toString("base64url");
  const config = parseConfig({
    NODE_ENV: "test",
    DATABASE_URL: databaseUrl,
    APP_ORIGIN: "http://workspace.example.test",
    APP_ENCRYPTION_KEY: encryptionKey,
  });

  await context.test(
    "AI estimate follows analysis; a single consent covers saved chapters, wallet stops and resumptions",
    async (context) => {
      const databaseUrl = process.env.PROJECT_BRIEF_TEST_DATABASE_URL;
      if (
        !databaseUrl ||
        new URL(databaseUrl).hostname !== "127.0.0.1" ||
        new URL(databaseUrl).pathname !== "/project_brief_integration"
      )
        throw new Error("Disposable database required.");
      const prisma = new PrismaClient({
        adapter: new PrismaPg({ connectionString: databaseUrl }),
      });
      context.after(() => prisma.$disconnect());
      const key = Buffer.alloc(32, 9).toString("base64url");
      const detail =
        "Szczegółowy opis funkcji, odpowiedzialności i zachowania systemu. ";
      const sections = Array.from({ length: 12 }, (_, index) => ({
        name: `Moduł ${index}`,
        purpose: detail,
        userExperience: detail,
        interfaceDescription: detail,
        components: [
          { name: "Widok", description: detail },
          { name: "Usługa", description: detail },
        ],
        steps: Array.from({ length: 3 }, (_, step) => ({
          title: `Krok ${step}`,
          details: detail,
        })),
        risks: [detail],
        tests: [detail, detail],
      }));
      const plan = {
        summary: detail,
        designSystem: detail.repeat(2),
        sections: sections.map((section, index) => ({
          id: `module-${index}`,
          name: section.name,
          scope: section.purpose,
          dependencies: [],
        })),
        assumptions: [],
        decisions: [],
        artworks: [
          {
            kind: "environment",
            title: "Okładka / świat projektu",
            description: detail,
            prompt: detail,
          },
          ...Array.from({ length: 3 }, (_, index) => ({
            kind: "interface",
            title: `Widok ${index}`,
            description: detail,
            prompt: detail,
          })),
        ],
      };
      const survey = projectBriefSurveySchema.parse({
        projectType: "application",
        platforms: ["web"],
        languages: ["polish"],
        monetization: "free",
        audience: detail,
        objective: detail,
        shortDescription: detail,
        keyFeatures: [detail],
      });
      const png =
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/pWQAAAAASUVORK5CYII=";
      const visualReferences = projectBriefReferencesSchema.parse({
        images: [
          {
            imageIndex: 1,
            observations:
              "Izometryczna osada z przestrzennymi budynkami i drewniano-pergaminowym HUD.",
          },
        ],
        rendering: "Bryłowe budynki 3D-looking, nie płaskie ikony.",
        perspective: "Izometryczna osada i panoramiczna mapa świata.",
        paletteAndMaterials:
          "Drewno, pergamin, złoto, kamień i ciepłe ziemiste barwy.",
        interfaceLayout:
          "Zasoby u góry, nawigacja po lewej, kolejka budowy po prawej.",
        assetIdentity:
          "Średniowieczny ratusz, stajnia, kuźnia, kościół i palisada.",
        uncertainties: [
          "Technika renderingu 3D lub prerenderowane 2D wymaga potwierdzenia.",
        ],
      });
      const addReference = (userId: string, projectId: string) =>
        prisma.workspaceFile.create({
          data: {
            userId,
            projectId,
            filename: "reference.png",
            sizeBytes: Buffer.from(png, "base64").length,
            contentHash: createHash("sha256")
              .update(Buffer.from(png, "base64"))
              .digest("hex"),
            isProjectBriefReferenceImage: true,
            encryptedContent: encryptSecret(png, key),
          },
        });
      const chapterVisuals = (index: number) => ({
        diagrams: [
          {
            id: "main-flow",
            kind: "flow",
            title: `Przepływ główny modułu ${index}`,
            caption:
              "Najważniejsze kroki użytkownika w module oraz punkt decyzyjny.",
            direction: "LR",
            nodes: [
              {
                id: "start",
                label: "Start",
                detail: "",
                shape: "start",
                tone: "primary",
                group: "",
              },
              {
                id: "check",
                label: "Walidacja danych",
                detail: "Reguły i błędy",
                shape: "diamond",
                tone: "warning",
                group: "",
              },
              {
                id: "save",
                label: "Zapis wyniku",
                detail: "Baza danych",
                shape: "database",
                tone: "success",
                group: "",
              },
              {
                id: "finish",
                label: "Koniec",
                detail: "",
                shape: "end",
                tone: "neutral",
                group: "",
              },
            ],
            edges: [
              { from: "start", to: "check", label: "", style: "solid" },
              { from: "check", to: "save", label: "poprawne", style: "solid" },
              { from: "save", to: "finish", label: "", style: "solid" },
            ],
          },
        ],
        mockups: [
          {
            id: "main-screen",
            title: `Ekran modułu ${index}`,
            caption:
              "Układ głównego ekranu z polem wyszukiwania i akcją podstawową.",
            device: "browser",
            screenTitle: `Moduł ${index}`,
            elements: [
              {
                type: "heading",
                label: "Lista elementów",
                value: "",
                items: [],
                variant: "",
              },
              {
                type: "search",
                label: "Szukaj",
                value: "",
                items: [],
                variant: "",
              },
              {
                type: "button",
                label: "Dodaj",
                value: "",
                items: [],
                variant: "primary",
              },
            ],
          },
        ],
        charts: [
          {
            id: "load-chart",
            kind: "bar",
            title: `Obciążenie modułu ${index}`,
            caption:
              "Orientacyjny podział pracy pomiędzy etapy realizacji modułu.",
            unit: "dni",
            labels: ["Analiza", "Projekt", "Kod", "Testy"],
            series: [{ name: "Dni", values: [2, 3, 8, 4] }],
            illustrative: true,
          },
        ],
        tables: [
          {
            id: "rules-table",
            title: `Reguły modułu ${index}`,
            caption:
              "Najważniejsze reguły walidacji i oczekiwane zachowanie systemu.",
            columns: ["Reguła", "Zachowanie"],
            rows: [
              ["Pole wymagane", "Komunikat o błędzie"],
              ["Limit znaków", "Odrzucenie wartości"],
            ],
          },
        ],
      });
      // The assessment plans complexity, table hints and exact visual counts per chapter.
      const triageAnswer = (
        complexities: readonly number[],
        tableHints: Record<number, string[]> = {},
      ) => ({
        skin: "clean",
        devices: ["browser"],
        chapters: complexities.map((complexity, index) => ({
          id: `module-${index}`,
          complexity,
          tableHints: tableHints[index] ?? [],
          visualCounts: { diagrams: 1, mockups: 1, charts: 1, tables: 1 },
        })),
      });
      for (const stopReason of [
        "allowance",
        "reviews",
        "uncertain",
        "output",
        "image",
      ] as const) {
        const owner = await prisma.user.create({
          data: {
            tokenWallet: { create: { balanceMicros: 20_000_000 } },
          },
        });
        const project = await prisma.project.create({
          data: {
            userId: owner.id,
            name: "Workflow regression",
            isDraft: true,
          },
        });
        const withReference = stopReason === "image";
        const baseSurvey = withReference
          ? {
              ...survey,
              referenceImageIds: [
                (await addReference(owner.id, project.id)).id,
              ],
            }
          : survey;
        const inputSurvey = await withAnsweredQuestions(prisma, project.id, baseSurvey);
        const inputPlan = withReference ? { ...plan, visualReferences } : plan;
        let chapterCalls = 0;
        let repairCalls = 0;
        let reviewCalls = 0;
        let visualsCalls = 0;
        let triageCalls = 0;
        let imageCalls = 0;
        let generationCalls = 0;
        let quoteCalls = 0;
        let uncertaintyInjected = false;
        let outputLimitInjected = 0;
        let chapterRateLimitInjected = false;
        let imageRateLimitInjected = false;
        let imageInputRejected = false;
        let regenerationImageFailureAt: number | null = null;
        let queuedEditInjected = false;
        let spentMicros = 0;
        const modelsBySchema = new Map<string, Set<string>>();
        const fetcher: typeof fetch = async (resource, init) => {
          const url = String(resource);
          if (url.endsWith("/input_tokens"))
            return Response.json({
              object: "response.input_tokens",
              input_tokens: 30000,
            });
          if (
            url.endsWith("/images/generations") ||
            url.endsWith("/images/edits")
          ) {
            if (regenerationImageFailureAt === imageCalls) {
              regenerationImageFailureAt = null;
              return Response.json(
                { error: { code: "invalid_value", param: "images" } },
                { status: 400 },
              );
            }
            if (withReference) {
              const imageRequest = JSON.parse(String(init?.body));
              assert.equal(
                imageRequest.images[0].image_url,
                `data:image/png;base64,${png}`,
              );
              assert.match(imageRequest.prompt, /Bryłowe budynki 3D-looking/);
              assert.match(imageRequest.prompt, /primary visual references/);
            }
            if (
              stopReason === "image" &&
              imageCalls === 1 &&
              !imageInputRejected
            ) {
              imageInputRejected = true;
              return Response.json(
                { error: { code: "invalid_value", param: "images" } },
                { status: 400 },
              );
            }
            if (stopReason === "output" && !imageRateLimitInjected) {
              imageRateLimitInjected = true;
              return Response.json(
                { error: { code: "rate_limit_exceeded" } },
                { status: 429, headers: { "retry-after": "0" } },
              );
            }
            imageCalls++;
            return Response.json({ data: [{ b64_json: png }] });
          }
          assert.equal(url, "https://api.openai.com/v1/responses");
          generationCalls++;
          if (generationCalls === 1) {
            const running = await prisma.aiAnalysis.findFirstOrThrow({
              where: { userId: owner.id, status: "RUNNING" },
            });
            const status = analysisDto(running);
            assert.ok(status.workerHeartbeatAt);
            assert.ok(
              Math.abs(
                Date.parse(status.serverTime) -
                  Date.parse(status.workerHeartbeatAt),
              ) < 90000,
            );
          }
          const body = JSON.parse(String(init?.body));
          const name = body.text.format.name as string;
          const model = z.string().parse(body.model);
          const isPlan = name === "project_brief";
          const isTriage = name === "project_brief_triage";
          const isChapter = name === "project_brief_chapter";
          const isRepair = name === "project_brief_chapter_repair";
          const isVisuals = name === "project_brief_visuals";
          if (withReference) {
            if (isPlan) {
              assert.equal(
                body.input[0].content[1].image_url,
                `data:image/png;base64,${png}`,
              );
              assert.ok(
                body.text.format.schema.properties.specification.required.includes(
                  "visualReferences",
                ),
              );
            } else {
              const referenceData = body.input[0].content.find(
                (item: { type: string; text?: string }) =>
                  item.type === "input_text" &&
                  item.text?.startsWith('{"visualReferences":'),
              );
              assert.deepEqual(JSON.parse(referenceData.text), {
                visualReferences,
              });
            }
            if (
              stopReason === "image" &&
              isChapter &&
              chapterCalls === 1 &&
              !queuedEditInjected
            ) {
              queuedEditInjected = true;
              const running = await prisma.aiAnalysis.findFirstOrThrow({
                where: {
                  userId: owner.id,
                  projectId: project.id,
                  kind: "PROJECT_BRIEF",
                  status: "RUNNING",
                },
              });
              const tiles = await app.inject({
                method: "GET",
                url: `/api/workspace/analyses/${running.id}/project-brief-tiles`,
              });
              assert.equal(tiles.statusCode, 200, tiles.body);
              assert.equal(tiles.json().tiles.chapters[0].status, "ready");
              const queued = await app.inject({
                method: "POST",
                url: `/api/workspace/projects/${project.id}/brief-generations/${running.id}/edits`,
                payload: {
                  requestKey: randomUUID(),
                  targetKind: "chapter",
                  targetId: "module-0",
                  message: "Doprecyzuj kryteria akceptacji dla tej funkcji.",
                },
              });
              assert.equal(queued.statusCode, 202, queued.body);
            }
          }
          if (
            stopReason === "uncertain" &&
            isChapter &&
            chapterCalls === 1 &&
            !uncertaintyInjected
          ) {
            uncertaintyInjected = true;
            throw new TypeError("Synthetic interrupted provider connection.");
          }
          if (stopReason === "output" && isChapter && chapterCalls === 1) {
            if (!chapterRateLimitInjected) {
              chapterRateLimitInjected = true;
              return Response.json(
                { error: { code: "rate_limit_exceeded" } },
                { status: 429, headers: { "retry-after": "0" } },
              );
            }
            if (outputLimitInjected < 2) {
              const expectedLimit = 16384 * 2 ** outputLimitInjected++;
              assert.equal(body.max_output_tokens, expectedLimit);
              spentMicros += modelCostMicros(model, 30000, 0, expectedLimit);
              return Response.json({
                id: "synthetic-truncated-chapter",
                model,
                status: "incomplete",
                incomplete_details: { reason: "max_output_tokens" },
                usage: {
                  input_tokens: 30000,
                  output_tokens: expectedLimit,
                  input_tokens_details: { cached_tokens: 0 },
                },
                output: [],
              });
            }
            assert.equal(
              body.max_output_tokens,
              maximumPolicyOutputTokens,
              "Explicit resume must preserve the maximum attempted allowance rather than replay the incomplete output.",
            );
          }
          if (isTriage) triageCalls++;
          else if (!isPlan && !isChapter && !isRepair && !isVisuals)
            reviewCalls++;
          if (isRepair) repairCalls++;
          modelsBySchema.set(
            name,
            (modelsBySchema.get(name) ?? new Set<string>()).add(model),
          );
          const outputTokens = isPlan
            ? 5000
            : isChapter || isRepair
              ? 6000
              : isTriage
                ? 1200
                : 1500;
          assert.ok(
            body.max_output_tokens >= outputTokens,
            "Per-call output allowance must fit a complete stage.",
          );
          spentMicros += modelCostMicros(model, 30000, 0, outputTokens);
          const queuedChapterEdit =
            isChapter &&
            body.input.some((message: { content: { text?: string }[] }) =>
              message.content.some((item) =>
                item.text?.includes('"requestedChange"'),
              ),
            );
          const chapter = isChapter ? sections[chapterCalls++ % 12] : undefined;
          const result = isPlan
            ? {
                specification: {
                  ...inputPlan,
                  additionalDocuments: [],
                  sections: inputPlan.sections.map((section, index) => ({
                    ...section,
                    id: `group-${index}`,
                    dependencies: [],
                    implementationChapters: [section],
                  })),
                },
                estimatedGenerationTokens: 88000,
              }
            : isTriage
              ? triageAnswer(Array<number>(12).fill(2))
              : isChapter
                ? {
                    ...chapter!,
                    ...(queuedChapterEdit
                      ? { name: "Nazwa spoza zatwierdzonego planu" }
                      : {}),
                  }
                : isRepair
                  ? sections[0]
                  : isVisuals
                    ? chapterVisuals(++visualsCalls)
                    : stopReason === "image" && [1, 5].includes(reviewCalls)
                      ? {
                          status: "needs_review",
                          findings: [
                            "Rozdział wymaga doprecyzowania kryteriów akceptacji.",
                          ],
                          unresolvedRisks: [],
                          affectedSectionIds: ["module-0"],
                        }
                      : {
                          status: "passed",
                          findings: [],
                          unresolvedRisks: [],
                          affectedSectionIds: [],
                        };
          return Response.json({
            id: `synthetic-${generationCalls}`,
            model,
            status: "completed",
            usage: {
              input_tokens: 30000,
              output_tokens: outputTokens,
              input_tokens_details: { cached_tokens: 0 },
            },
            output: [
              {
                type: "message",
                role: "assistant",
                status: "completed",
                content: [
                  {
                    type: "output_text",
                    text: JSON.stringify(result),
                    annotations: isPlan
                      ? [
                          {
                            type: "url_citation",
                            title: "Source one",
                            url: "https://example.test/one",
                          },
                          {
                            type: "url_citation",
                            title: "Source two",
                            url: "https://example.test/two",
                          },
                        ]
                      : [],
                  },
                ],
              },
            ],
          });
        };
        const app = Fastify();
        context.after(() => app.close());
        app.setErrorHandler((error, _request, reply) => {
          if (error instanceof ApiError)
            return reply
              .code(error.statusCode)
              .send({ error: { code: error.code } });
          return reply.code(500).send(error);
        });
        attachTokenQuoteContext(app, {
          secret: () => key,
          prepare: async () => {
            quoteCalls++;
            throw new Error(
              "Explicit workflow consent must not request another quote.",
            );
          },
        });
        registerAnalysisRoutes(app, {
          prisma,
          enabled: () => true,
          authenticate: async () => owner.id,
          encryptionKey: () => key,
          fetcher,
        });
        const endpoint = `/api/workspace/projects/${project.id}/brief-generations`;
        const analyze = await app.inject({
          method: "POST",
          url: endpoint,
          payload: {
            requestKey: randomUUID(),
            mode: "extended",
            survey: inputSurvey,
            generationStage: "specification",
            tokenConsent: "survey_analysis",
          },
        });
        assert.equal(analyze.statusCode, 202, analyze.body);
        assert.equal(quoteCalls, 0);
        assert.equal(
          generationCalls,
          0,
          "Request only queues the consented analysis.",
        );
        await processNextAiAnalysis({
          prisma,
          key: "synthetic",
          encryptionKey: () => key,
          fetcher,
          logError: (code, _id, error) =>
            assert.fail(error instanceof Error ? error.stack : code),
        });
        const specification = await prisma.aiAnalysis.findUniqueOrThrow({
          where: { id: analyze.json().analysis.id },
        });
        assert.equal(specification.status, "COMPLETED");
        assert.deepEqual(
          [...(modelsBySchema.get("project_brief") ?? [])],
          [advancedAnalysisModel],
          "The extended specification runs on the model routed for it, not on the baseline.",
        );
        const draft = z
          .object({
            projectBriefDraft: z.object({
              estimatedGenerationTokens: z.number(),
              analysisTokens: z.number(),
              totalArtworks: z.number(),
            }),
          })
          .parse(specification.result).projectBriefDraft;
        assert.equal(
          draft.estimatedGenerationTokens,
          estimateProjectBriefPlanTokens({
            projectName: project.name,
            survey: projectBriefSurveySchema.parse(inputSurvey),
            mode: "extended",
            plan: projectBriefPlanSchema.parse(inputPlan),
          }),
          "The estimate must be calculated locally, not copied from the model.",
        );
        assert.equal(draft.totalArtworks, 4);
        assert.ok(draft.analysisTokens > 0);
        assert.equal(
          chapterCalls,
          0,
          "No PDF generation before post-analysis approval.",
        );
        const start = await app.inject({
          method: "POST",
          url: endpoint,
          payload: {
            requestKey: randomUUID(),
            mode: "extended",
            survey: inputSurvey,
            generationStage: "generate",
            tokenConsent: "workflow",
            approvedSpecificationId: specification.id,
            workflowBudgetTokens:
              stopReason === "reviews"
                ? 800
                : stopReason === "uncertain"
                  ? 10_000
                  : Math.ceil(draft.analysisTokens) +
                    (stopReason === "allowance" ? 80 : 2000),
          },
        });
        assert.equal(start.statusCode, 202, start.body);
        const reservationBeforeGeneration =
          await prisma.aiAnalysis.findUniqueOrThrow({
            where: { id: start.json().analysis.id },
            select: { reservedCostMicros: true },
          });
        await processNextAiAnalysis({
          prisma,
          key: "synthetic",
          encryptionKey: () => key,
          fetcher,
          logError: (code, _id, error) => {
            if (stopReason === "uncertain" && code === "OPENAI_UNAVAILABLE")
              return;
            if (stopReason === "output" && code === "OPENAI_OUTPUT_LIMIT")
              return;
            if (
              stopReason === "image" &&
              code === "OPENAI_IMAGE_INPUT_REJECTED"
            )
              return;
            assert.fail(error instanceof Error ? error.stack : code);
          },
        });
        const paused = await prisma.aiAnalysis.findUniqueOrThrow({
          where: { id: start.json().analysis.id },
        });
        assert.equal(
          paused.status,
          stopReason === "uncertain"
            ? "UNKNOWN"
            : ["output", "image"].includes(stopReason)
              ? "FAILED"
              : "PAUSED",
        );
        assert.equal(
          paused.errorCode,
          stopReason === "uncertain"
            ? "OPENAI_UNAVAILABLE"
            : stopReason === "output"
              ? "OPENAI_OUTPUT_LIMIT"
              : stopReason === "image"
                ? "OPENAI_IMAGE_INPUT_REJECTED"
                : "PROJECT_BRIEF_CONTINUATION_REQUIRED",
        );
        if (stopReason === "uncertain") {
          const progress = z
            .object({
              projectBriefProgress: z.object({
                uncertainReserveMicros: z.number().int().positive(),
              }),
            })
            .parse(paused.result).projectBriefProgress;
          assert.equal(
            paused.reservedCostMicros,
            reservationBeforeGeneration.reservedCostMicros,
            "The historical cost ceiling remains intact after releasing the wallet hold.",
          );
          assert.equal(
            (
              await prisma.tokenWallet.findUniqueOrThrow({
                where: { userId: owner.id },
              })
            ).reservedMicros,
            0n,
            "Unspent tokens return to the wallet even when the provider result is uncertain.",
          );
          assert.ok(progress.uncertainReserveMicros > 0);
        }
        const savedChapters = ["reviews", "image"].includes(stopReason)
          ? 12
          : 1;
        assert.equal(
          chapterCalls,
          savedChapters + Number(queuedEditInjected),
          "Only completed chapters and the explicitly queued edit may call the model.",
        );
        assert.equal(
          await prisma.projectBriefCheckpoint.count({
            where: {
              analysisId: paused.id,
              checkpointKey: { startsWith: "chapter:" },
            },
          }),
          savedChapters,
          "Completed chapters must survive the stop.",
        );
        let resumeAnalysisId = paused.id;
        if (stopReason === "image") {
          assert.equal(
            imageCalls,
            1,
            "An image rejection must preserve and charge only the already completed image.",
          );
          assert.equal(
            repairCalls,
            1,
            "The quality review must repair its affected chapter once.",
          );
          assert.equal(
            await prisma.projectBriefCheckpoint.count({
              where: {
                analysisId: paused.id,
                checkpointKey: { startsWith: "artwork:" },
              },
            }),
            1,
          );
          assert.match(paused.errorMessage ?? "", /Parametr: images/u);
        }
        if (stopReason === "output") {
          const events = z
            .object({
              projectBriefEvents: z.array(z.object({ phase: z.string() })),
            })
            .parse(paused.result);
          assert.ok(
            events.projectBriefEvents.some(
              (event) => event.phase === "provider_rate_limit_wait",
            ),
            "Rate-limit waiting must be visible in durable progress, not a silent retry.",
          );
          assert.equal(
            events.projectBriefEvents.filter(
              (event) => event.phase === "stage_output_retry",
            ).length,
            1,
            "Incomplete responses are retried with larger limits until the provider policy maximum.",
          );
          const replayFailureDto = analysisDto({
            ...paused,
            inputTokens: 0,
            outputTokens: 0,
          });
          assert.equal(
            replayFailureDto.errorCode,
            "OPENAI_OUTPUT_LIMIT",
            "Zero new usage while replaying an old incomplete response does not imply a schema rejection.",
          );
          assert.match(replayFailureDto.errorMessage ?? "", /brakujący etap/u);
          assert.ok(!replayFailureDto.errorMessage?.includes("format planu"));
          const replayAttempt = await prisma.aiAnalysis.create({
            data: {
              userId: owner.id,
              projectId: project.id,
              kind: "PROJECT_BRIEF",
              status: "FAILED",
              requestKey: randomUUID(),
              inputFingerprint: paused.inputFingerprint,
              inputContext: {
                ...z.record(z.string(), z.json()).parse(paused.inputContext),
                resumeAnalysisId: paused.id,
              },
              model: paused.model,
              budgetMonth: paused.budgetMonth,
              reservedCostMicros: 0,
              estimatedCostMicros: 0,
              inputTokens: 0,
              outputTokens: 0,
              errorCode: "OPENAI_OUTPUT_LIMIT",
              errorMessage: paused.errorMessage,
            },
          });
          for (const checkpoint of await prisma.projectBriefCheckpoint.findMany(
            { where: { analysisId: paused.id } },
          )) {
            await prisma.projectBriefCheckpoint.create({
              data: {
                analysisId: replayAttempt.id,
                checkpointKey: checkpoint.checkpointKey,
                phase: checkpoint.phase,
                version: checkpoint.version,
                inputHash: checkpoint.inputHash,
                result: z.record(z.string(), z.json()).parse(checkpoint.result),
                costMicros: checkpoint.checkpointKey.startsWith("provider:")
                  ? 0
                  : checkpoint.costMicros,
              },
            });
          }
          resumeAnalysisId = replayAttempt.id;
        }
        if (stopReason === "uncertain") {
          const recovery = await app.inject({
            method: "GET",
            url: `/api/workspace/projects/${project.id}/brief-generations/recoverable`,
          });
          assert.equal(recovery.statusCode, 200, recovery.body);
          assert.equal(recovery.json().attempts[0].analysisId, paused.id);
          assert.equal(recovery.json().attempts[0].completedSections, 1);
          assert.match(recovery.headers["cache-control"] ?? "", /no-store/);
          assert.equal("adminCostUsd" in recovery.json().attempts[0], false);
          const otherOwner = await prisma.user.create({ data: {} });
          const otherProject = await prisma.project.create({
            data: { userId: otherOwner.id, name: "Private recovery" },
          });
          const forbiddenRecovery = await app.inject({
            method: "GET",
            url: `/api/workspace/projects/${otherProject.id}/brief-generations/recoverable`,
          });
          assert.equal(
            forbiddenRecovery.statusCode,
            404,
            "Recovery must not disclose a different owner or their checkpoints.",
          );
          const freshRestart = await app.inject({
            method: "POST",
            url: endpoint,
            payload: {
              requestKey: randomUUID(),
              mode: "extended",
              survey: inputSurvey,
              generationStage: "generate",
              tokenConsent: "workflow",
              approvedSpecificationId: specification.id,
              workflowBudgetTokens: 5000,
            },
          });
          assert.equal(freshRestart.statusCode, 409);
          assert.equal(
            freshRestart.json().error.code,
            "PROJECT_BRIEF_SAVED_PROGRESS_AVAILABLE",
          );
          assert.equal(
            chapterCalls,
            1,
            "Listing recovery and blocking a fresh restart must not call the provider.",
          );
          const withoutConsent = await app.inject({
            method: "POST",
            url: endpoint,
            payload: {
              requestKey: randomUUID(),
              mode: "extended",
              survey: inputSurvey,
              generationStage: "generate",
              tokenConsent: "workflow",
              approvedSpecificationId: specification.id,
              resumeAnalysisId,
              workflowBudgetTokens: 5000,
            },
          });
          assert.equal(withoutConsent.statusCode, 409);
          assert.equal(
            withoutConsent.json().error.code,
            "PROJECT_BRIEF_UNCERTAIN_RETRY_CONSENT_REQUIRED",
          );
        }
        if (stopReason === "reviews") {
          await prisma.projectBriefCheckpoint.delete({
            where: {
              analysisId_checkpointKey: {
                analysisId: paused.id,
                checkpointKey: "chapter:module-11",
              },
            },
          });
          await prisma.project.update({
            where: { id: project.id },
            data: {
              description:
                "Projekt został uzupełniony po zatwierdzeniu dokumentacji.",
            },
          });
          assert.equal(reviewCalls, 4);
          assert.equal(
            visualsCalls,
            0,
            "Diagrams and mockups start only after every review is saved.",
          );
          assert.equal(imageCalls, 0);
          assert.equal(
            await prisma.projectBriefCheckpoint.count({
              where: {
                analysisId: paused.id,
                checkpointKey: { startsWith: "review:" },
              },
            }),
            4,
          );
          // Budgets are derived from what each saved attempt really cost, so the stops land on a known request.
          const visualMicros = modelCostMicros(analysisModel, 30000, 0, 1500);
          const visualWorstCaseMicros = modelCostMicros(
            analysisModel,
            30000,
            0,
            maximumPolicyOutputTokens,
          );
          const specificationMicros = specification.estimatedCostMicros!;
          const partialBudget = Math.ceil(
            (specificationMicros +
              paused.estimatedCostMicros! +
              4 * visualMicros +
              visualWorstCaseMicros) /
              1000,
          );
          const partialResume = await app.inject({
            method: "POST",
            url: endpoint,
            payload: {
              requestKey: randomUUID(),
              mode: "extended",
              survey: inputSurvey,
              generationStage: "generate",
              tokenConsent: "workflow",
              approvedSpecificationId: specification.id,
              resumeAnalysisId,
              workflowBudgetTokens: partialBudget,
            },
          });
          assert.equal(partialResume.statusCode, 202, partialResume.body);
          await processNextAiAnalysis({
            prisma,
            key: "synthetic",
            encryptionKey: () => key,
            fetcher,
            logError: (code, _id, error) =>
              assert.fail(error instanceof Error ? error.stack : code),
          });
          const pausedAgain = await prisma.aiAnalysis.findUniqueOrThrow({
            where: { id: partialResume.json().analysis.id },
          });
          assert.equal(pausedAgain.status, "PAUSED");
          assert.equal(
            pausedAgain.errorCode,
            "PROJECT_BRIEF_CONTINUATION_REQUIRED",
          );
          assert.equal(chapterCalls, 12, "All saved chapters must be reused.");
          assert.equal(
            reviewCalls,
            4,
            "Parsed review checkpoints must not be sent to the model again.",
          );
          assert.equal(
            visualsCalls,
            5,
            "Continue at the visuals stage after reusing all completed reviews.",
          );
          assert.equal(
            imageCalls,
            0,
            "Artwork waits until every chapter has its visuals.",
          );
          assert.equal(
            pausedAgain.estimatedCostMicros,
            5 * visualMicros,
            "Charge only the newly generated visuals.",
          );
          assert.equal(
            await prisma.projectBriefCheckpoint.count({
              where: {
                analysisId: pausedAgain.id,
                checkpointKey: { startsWith: "visuals:" },
              },
            }),
            5,
            "Completed visuals must survive the stop.",
          );
          await prisma.project.update({
            where: { id: project.id },
            data: {
              description:
                "Projekt został ponownie zapisany w trakcie kolejnej przerwy.",
            },
          });
          const artworkBudget = Math.ceil(
            (roundTokenMicrosUp(specificationMicros) +
              roundTokenMicrosUp(paused.estimatedCostMicros!) +
              roundTokenMicrosUp(pausedAgain.estimatedCostMicros!) +
              Math.max(
                7 * visualMicros + projectBriefArtworkCostMicros,
                6 * visualMicros + visualWorstCaseMicros,
              )) /
              1000,
          );
          const artworkResume = await app.inject({
            method: "POST",
            url: endpoint,
            payload: {
              requestKey: randomUUID(),
              mode: "extended",
              survey: inputSurvey,
              generationStage: "generate",
              tokenConsent: "workflow",
              approvedSpecificationId: specification.id,
              resumeAnalysisId: pausedAgain.id,
              workflowBudgetTokens: artworkBudget,
            },
          });
          assert.equal(artworkResume.statusCode, 202, artworkResume.body);
          await processNextAiAnalysis({
            prisma,
            key: "synthetic",
            encryptionKey: () => key,
            fetcher,
            logError: (code, _id, error) =>
              assert.fail(error instanceof Error ? error.stack : code),
          });
          const pausedAtArtwork = await prisma.aiAnalysis.findUniqueOrThrow({
            where: { id: artworkResume.json().analysis.id },
          });
          assert.equal(pausedAtArtwork.status, "PAUSED");
          assert.equal(
            pausedAtArtwork.errorCode,
            "PROJECT_BRIEF_CONTINUATION_REQUIRED",
          );
          const artworkEvents = z
            .object({
              projectBriefEvents: z.array(z.object({ phase: z.string() })),
            })
            .parse(pausedAtArtwork.result).projectBriefEvents;
          assert.ok(
            artworkEvents.some((event) => event.phase === "quality_reused"),
            "A completed quality checkpoint must be reused after interruption during visuals.",
          );
          assert.equal(
            visualsCalls,
            12,
            "Saved visuals must not be paid for twice.",
          );
          assert.equal(
            imageCalls,
            1,
            "Continue at artwork after reusing all completed visuals.",
          );
          assert.equal(
            pausedAtArtwork.estimatedCostMicros,
            7 * visualMicros + projectBriefArtworkCostMicros,
            "Charge only the remaining visuals and the newly generated image.",
          );
          resumeAnalysisId = pausedAtArtwork.id;
        }
        await prisma.tokenWallet.update({
          where: { userId: owner.id },
          data: {
            balanceMicros: 20_000_000,
          },
        });
        const spentBeforeFinal = spentMicros;
        const imagesBeforeFinal = imageCalls;
        const resumed = await app.inject({
          method: "POST",
          url: endpoint,
          payload: {
            requestKey: randomUUID(),
            mode: "extended",
            survey: inputSurvey,
            generationStage: "generate",
            tokenConsent: "workflow",
            approvedSpecificationId: specification.id,
            resumeAnalysisId,
            workflowBudgetTokens: ["output", "image"].includes(stopReason)
              ? 12187
              : stopReason === "uncertain"
                ? 10000
                : 2500,
            ...(stopReason === "uncertain"
              ? { acknowledgeUncertainRetry: true }
              : {}),
          },
        });
        assert.equal(resumed.statusCode, 202, resumed.body);
        if (stopReason === "uncertain") {
          const compactedParent = await prisma.aiAnalysis.findUniqueOrThrow({
            where: { id: paused.id },
          });
          assert.equal(
            compactedParent.reservedCostMicros,
            paused.reservedCostMicros,
            "Compacting a legacy hold does not erase the historical cost ceiling.",
          );
        }
        if (stopReason === "output") {
          const reserved = await prisma.aiAnalysis.findUniqueOrThrow({
            where: { id: resumed.json().analysis.id },
          });
          assert.equal(
            reserved.reservedCostMicros,
            12_187_000 -
              roundTokenMicrosUp(specification.estimatedCostMicros!) -
              roundTokenMicrosUp(paused.estimatedCostMicros!),
            "The database accepts the approved pool above 10,000 tokens and reserves only its unspent remainder.",
          );
          for (const data of [
            { reservedCostMicros: -1 },
            { estimatedCostMicros: reserved.reservedCostMicros + 1 },
            { inputFingerprint: "invalid" },
          ]) {
            await assert.rejects(
              prisma.aiAnalysis.update({ where: { id: reserved.id }, data }),
              /AiAnalysis_limits_check/u,
              "Removing the old cap must preserve nonnegative, settlement and fingerprint invariants.",
            );
          }
          const lookup = await app.inject({
            method: "GET",
            url: `${endpoint}/requests/${reserved.requestKey}`,
          });
          assert.equal(lookup.statusCode, 200);
          assert.equal(lookup.json().analysis.id, reserved.id);
          assert.equal(lookup.headers["cache-control"], "private, no-store");
          const duplicate = await app.inject({
            method: "POST",
            url: endpoint,
            payload: {
              requestKey: reserved.requestKey,
              mode: "extended",
              survey: inputSurvey,
              generationStage: "generate",
              tokenConsent: "workflow",
              approvedSpecificationId: specification.id,
              resumeAnalysisId,
              workflowBudgetTokens: 12187,
            },
          });
          assert.equal(duplicate.statusCode, 200, duplicate.body);
          assert.equal(
            duplicate.json().analysis.id,
            reserved.id,
            "Retry after losing a POST response must reuse the original reservation and job.",
          );
          assert.equal(
            await prisma.tokenEntry.count({
              where: { userId: owner.id, key: `reserve:${reserved.id}` },
            }),
            1,
            "Idempotent recovery must never reserve or charge twice.",
          );
        }
        await processNextAiAnalysis({
          prisma,
          key: "synthetic",
          encryptionKey: () => key,
          fetcher,
          logError: (code, _id, error) =>
            assert.fail(error instanceof Error ? error.stack : code),
        });
        const completed = await prisma.aiAnalysis.findUniqueOrThrow({
          where: { id: resumed.json().analysis.id },
        });
        assert.equal(
          completed.status,
          "COMPLETED",
          `${stopReason}: ${completed.errorCode ?? "no error code"} (cost ${completed.estimatedCostMicros}, limit ${completed.reservedCostMicros})`,
        );
        const completedResult = projectBriefEditorResultSchema.parse(
          completed.result,
        );
        assert.deepEqual(
          completedResult.document.sections.map((section) => section.name),
          inputPlan.sections.map((section) => section.name),
          "Generated chapter names always match the approved plan.",
        );
        if (stopReason === "output") {
          assert.equal(chapterRateLimitInjected, true);
          assert.equal(imageRateLimitInjected, true);
        }
        if (stopReason === "uncertain") {
          const original = await prisma.aiAnalysis.findUniqueOrThrow({
            where: { id: paused.id },
          });
          assert.equal(
            original.status,
            "UNKNOWN",
            "Resuming never silently resolves the earlier unknown provider charge.",
          );
          assert.ok(
            original.estimatedCostMicros !== null,
            "Compaction records the confirmed checkpoint cost without resolving the uncertain provider call.",
          );
          const wallet = await prisma.tokenWallet.findUniqueOrThrow({
            where: { userId: owner.id },
          });
          assert.equal(
            wallet.reservedMicros,
            0n,
            "The uncertain request does not keep any unused wallet tokens reserved.",
          );
        }
        assert.equal(
          triageCalls,
          1,
          "The assessment is paid once and restored on every continuation.",
        );
        assert.equal(
          chapterCalls,
          12 + Number(queuedEditInjected),
          "Resuming must reuse saved chapters; only the explicitly queued edit may add one chapter request.",
        );
        assert.equal(
          reviewCalls,
          stopReason === "image" ? 5 : 4,
          "Each specialist review and necessary recheck is paid for only once.",
        );
        if (stopReason === "image") {
          assert.equal(
            repairCalls,
            1,
            "Resuming after artwork failure must not repair the same chapter again.",
          );
        }
        assert.equal(
          visualsCalls,
          12,
          "Every chapter gets exactly one paid visuals request.",
        );
        assert.equal(
          imageCalls,
          4,
          "Saved artwork is reused across repeated continuations.",
        );
        if (queuedEditInjected) {
          assert.equal(
            await prisma.projectBriefQueuedEdit.count({
              where: { projectId: project.id, status: "COMPLETED" },
            }),
            1,
            "Queued tile edits are applied after the current stage and before final PDF assembly.",
          );
          const editedCheckpoint =
            await prisma.projectBriefCheckpoint.findFirstOrThrow({
              where: {
                analysisId: completed.id,
                checkpointKey: "chapter:module-0",
              },
            });
          assert.equal(
            z.object({ name: z.string() }).parse(editedCheckpoint.result).name,
            inputPlan.sections[0]!.name,
            "A queued edit cannot persist a model-generated name outside the approved plan.",
          );
        }
        assert.deepEqual(
          [...(modelsBySchema.get("project_brief_triage") ?? [])],
          [economyAnalysisModel],
          "The assessment runs on the cheapest model.",
        );
        for (const schema of [
          "project_brief_chapter",
          "project_brief_quality",
          "project_brief_visuals",
        ]) {
          assert.deepEqual(
            [...(modelsBySchema.get(schema) ?? [])],
            [analysisModel],
            `Moderate chapters keep ${schema} on the baseline model.`,
          );
        }
        if (!["reviews", "image"].includes(stopReason)) {
          assert.ok(completed.inputTokens! > 272000);
          assert.ok(completed.outputTokens! > 32768);
        }
        assert.equal(
          completed.estimatedCostMicros,
          spentMicros -
            spentBeforeFinal +
            (imageCalls - imagesBeforeFinal) * projectBriefArtworkCostMicros,
          "Each call is settled at the rate of the model that answered it.",
        );
        assert.equal(
          await prisma.document.count({ where: { projectId: project.id } }),
          1,
        );
        const editor = await app.inject({
          method: "GET",
          url: `/api/workspace/projects/${project.id}/brief-editor`,
        });
        assert.equal(editor.statusCode, 200, editor.body);
        const livePreview = await app.inject({
          method: "GET",
          url: `/api/workspace/analyses/${completed.id}/project-brief-preview`,
        });
        assert.equal(livePreview.statusCode, 200, livePreview.body);
        assert.match(livePreview.headers["content-type"]!, /application\/pdf/u);
        assert.equal(livePreview.headers["cache-control"], "private, no-store");
        assert.ok(
          (await PDFDocument.load(livePreview.rawPayload)).getPageCount() >= 12,
          "The live preview must include all 12 completed chapter checkpoints.",
        );
        await prisma.user.update({
          where: { id: owner.id },
          data: { role: "ADMIN" },
        });
        const adminStatus = await app.inject({
          method: "GET",
          url: `/api/workspace/analyses/${completed.id}`,
        });
        assert.equal(
          adminStatus.json().analysis.adminCostUsd,
          completed.estimatedCostMicros! / 1_000_000,
        );
        await prisma.user.update({
          where: { id: owner.id },
          data: { role: "USER" },
        });
        const userStatus = await app.inject({
          method: "GET",
          url: `/api/workspace/analyses/${completed.id}`,
        });
        assert.equal(
          Object.hasOwn(userStatus.json().analysis, "adminCostUsd"),
          false,
          "An effective non-admin identity must not receive account-cost data.",
        );
        assert.equal(
          quoteCalls,
          0,
          "No per-stage quote prompts within an approved workflow.",
        );
        const progress = z
          .object({
            projectBriefEvents: z.array(
              z.object({ phase: z.string() }).passthrough(),
            ),
          })
          .parse(completed.result);
        const artworkEvents = progress.projectBriefEvents.filter(
          (event) => event.phase === "concept_art_completed",
        );
        assert.equal(artworkEvents.length, imageCalls - imagesBeforeFinal);
        assert.ok(artworkEvents.every((event) => event.totalArtworks === 4));
        if (stopReason === "reviews") {
          const planReady = progress.projectBriefEvents.find(
            (event) => event.phase === "artwork_plan_ready",
          );
          assert.equal(
            planReady?.completedArtworks,
            1,
            "Previously generated artwork remains visible on resume.",
          );
          assert.equal(planReady?.totalSections, plan.sections.length);
        }
        assert.ok(
          progress.projectBriefEvents.some(
            (event) => event.phase === "pdf_assembly_started",
          ),
          "Layout starts before the settlement transaction and must be visible in saved progress.",
        );
        assert.ok(
          progress.projectBriefEvents.some(
            (event) =>
              event.phase ===
              (["reviews", "image"].includes(stopReason)
                ? "visuals_reused"
                : "visuals_completed"),
          ),
          "The live log must show when diagrams, mockups, charts and tables were produced or reused.",
        );
        assert.ok(
          progress.projectBriefEvents.some((event) =>
            ["reviews", "image"].includes(stopReason)
              ? ["quality_review_reused", "quality_reused"].includes(
                  event.phase,
                )
              : event.phase === "stage_request_started",
          ),
        );
        const saved = z
          .object({
            pageCount: z.number().int().positive(),
            visualsSectionCount: z.literal(12),
          })
          .passthrough()
          .parse(editor.json());
        assert.ok(
          saved.pageCount > 12,
          "Visuals must make the PDF visibly longer than the text alone.",
        );
        if (stopReason === "image") {
          let current = completed;
          const originalFileId = projectBriefEditorResultSchema.parse(
            completed.result,
          ).file.id;
          const legacyDraft = await app.inject({
            method: "PUT",
            url: `/api/workspace/projects/${project.id}/brief-survey`,
            payload: {
              mode: "extended",
              survey: inputSurvey,
              referenceImages: [],
              step: 3,
              analysisId: null,
              approvedSpecificationId: null,
              generationStage: "generate",
            },
          });
          assert.equal(legacyDraft.statusCode, 200);
          const recoveredDraft = await app.inject({
            method: "GET",
            url: `/api/workspace/projects/${project.id}/brief-survey`,
          });
          assert.equal(recoveredDraft.json().draft.analysisId, completed.id);
          assert.equal(
            recoveredDraft.json().draft.approvedSpecificationId,
            specification.id,
          );
          assert.equal(
            recoveredDraft.headers["cache-control"],
            "private, no-store",
          );
          for (const category of [
            "illustrations",
            "references",
            "descriptions",
          ] as const) {
            const before: {
              chapterCalls: number;
              reviewCalls: number;
              visualsCalls: number;
              imageCalls: number;
            } = { chapterCalls, reviewCalls, visualsCalls, imageCalls };
            const snapshot = projectBriefEditorResultSchema.parse(
              current.result,
            );
            const fileCountBefore = await prisma.workspaceFile.count({
              where: { projectId: project.id },
            });
            const payload = {
              requestKey: randomUUID(),
              mode: "extended",
              survey: inputSurvey,
              generationStage: "generate",
              tokenConsent: "workflow",
              approvedSpecificationId: specification.id,
              resumeAnalysisId: current.id,
              regenerateCategory: category,
              workflowBudgetTokens: 20000,
            };
            if (category === "references")
              regenerationImageFailureAt = imageCalls + 1;
            const regenerating = await app.inject({
              method: "POST",
              url: endpoint,
              payload,
            });
            assert.equal(regenerating.statusCode, 202, regenerating.body);
            const duplicate = await app.inject({
              method: "POST",
              url: endpoint,
              payload,
            });
            assert.equal(duplicate.statusCode, 200);
            assert.equal(
              duplicate.json().analysis.id,
              regenerating.json().analysis.id,
            );
            const conflict = await app.inject({
              method: "POST",
              url: endpoint,
              payload: {
                ...payload,
                regenerateCategory:
                  category === "illustrations" ? "references" : "illustrations",
              },
            });
            assert.equal(conflict.statusCode, 409);
            await processNextAiAnalysis({
              prisma,
              key: "synthetic",
              encryptionKey: () => key,
              fetcher,
              logError: (code, _id, error) => {
                if (
                  category === "references" &&
                  code === "OPENAI_IMAGE_INPUT_REJECTED"
                )
                  return;
                assert.fail(error instanceof Error ? error.stack : code);
              },
            });
            current = await prisma.aiAnalysis.findUniqueOrThrow({
              where: { id: regenerating.json().analysis.id },
            });
            if (category === "references") {
              assert.equal(current.status, "FAILED");
              assert.equal(imageCalls - before.imageCalls, 1);
              const retry = await app.inject({
                method: "POST",
                url: endpoint,
                payload: {
                  ...payload,
                  regenerateCategory: undefined,
                  requestKey: randomUUID(),
                  resumeAnalysisId: current.id,
                },
              });
              assert.equal(retry.statusCode, 202, retry.body);
              await processNextAiAnalysis({
                prisma,
                key: "synthetic",
                encryptionKey: () => key,
                fetcher,
                logError: (code, _id, error) =>
                  assert.fail(error instanceof Error ? error.stack : code),
              });
              current = await prisma.aiAnalysis.findUniqueOrThrow({
                where: { id: retry.json().analysis.id },
              });
            }
            assert.equal(
              current.status,
              "COMPLETED",
              current.errorMessage ?? "",
            );
            const regenerated = projectBriefEditorResultSchema.parse(
              current.result,
            );
            assert.notEqual(regenerated.file.id, snapshot.file.id);
            assert.ok(
              await prisma.workspaceFile.findUnique({
                where: { id: originalFileId },
              }),
              "The original PDF is never removed or overwritten.",
            );
            assert.equal(
              chapterCalls - before.chapterCalls,
              category === "descriptions" ? 12 : 0,
            );
            assert.equal(
              reviewCalls - before.reviewCalls,
              category === "descriptions" ? 4 : 0,
            );
            assert.equal(
              visualsCalls - before.visualsCalls,
              category === "references" ? 12 : 0,
            );
            assert.equal(
              imageCalls - before.imageCalls,
              category === "illustrations"
                ? 1
                : category === "references"
                  ? 3
                  : 0,
            );
            if (category !== "descriptions")
              assert.deepEqual(
                regenerated.document.sections,
                snapshot.document.sections,
              );
            if (category !== "references")
              assert.deepEqual(regenerated.visuals, snapshot.visuals);
            assert.equal(
              await prisma.workspaceFile.count({
                where: { projectId: project.id },
              }),
              fileCountBefore + 1,
              "Identical or unchanged artwork bytes reuse existing files rather than consume attachment space again.",
            );
            const total = await projectBriefUsageSummary(prisma, current);
            assert.equal(regenerated.totalCostMicros, total!.totalCostMicros);
          }
          const currentProject = await prisma.project.findUniqueOrThrow({
            where: { id: project.id },
          });
          const currentContext = z
            .record(z.string(), z.json())
            .parse(current.inputContext);
          const interrupted = await prisma.aiAnalysis.create({
            data: {
              userId: owner.id,
              projectId: project.id,
              kind: "PROJECT_BRIEF",
              status: "PAUSED",
              requestKey: randomUUID(),
              model: current.model,
              budgetMonth: current.budgetMonth,
              inputFingerprint: projectBriefFingerprint(
                currentProject,
                inputSurvey,
                "extended",
              ),
              estimatedCostMicros: 0,
              inputContext: {
                ...currentContext,
                sourceUpdatedAt: currentProject.updatedAt.toISOString(),
                resumeAnalysisId: current.id,
                regenerateCategory: undefined,
                invalidatedCheckpointKeys: [
                  "chapter:module-0",
                  "provider:chapter:module-0",
                  "artwork:0",
                ],
              },
            },
          });
          const beforePartial = { chapterCalls, imageCalls };
          const partial = await app.inject({
            method: "POST",
            url: endpoint,
            payload: {
              requestKey: randomUUID(),
              mode: "extended",
              survey: inputSurvey,
              generationStage: "generate",
              tokenConsent: "workflow",
              approvedSpecificationId: specification.id,
              resumeAnalysisId: interrupted.id,
              regenerateCategory: "references",
              workflowBudgetTokens: 20000,
            },
          });
          assert.equal(partial.statusCode, 202, partial.body);
          await processNextAiAnalysis({
            prisma,
            key: "synthetic",
            encryptionKey: () => key,
            fetcher,
            logError: (code, _id, error) =>
              assert.fail(error instanceof Error ? error.stack : code),
          });
          const partialJob = await prisma.aiAnalysis.findUniqueOrThrow({
            where: { id: partial.json().analysis.id },
          });
          assert.equal(partialJob.status, "PAUSED");
          assert.equal(
            partialJob.errorCode,
            "PROJECT_BRIEF_REGENERATION_PARTIAL",
          );
          assert.equal(
            chapterCalls,
            beforePartial.chapterCalls,
            "Regenerating references never writes a missing description.",
          );
          assert.equal(
            imageCalls - beforePartial.imageCalls,
            3,
            "Only UI images are recreated, not a missing environment.",
          );
          assert.ok(
            await prisma.workspaceFile.findUnique({
              where: { id: originalFileId },
            }),
          );
          const beforeFinish = { chapterCalls, imageCalls };
          const finish = await app.inject({
            method: "POST",
            url: endpoint,
            payload: {
              requestKey: randomUUID(),
              mode: "extended",
              survey: inputSurvey,
              generationStage: "generate",
              tokenConsent: "workflow",
              approvedSpecificationId: specification.id,
              resumeAnalysisId: partialJob.id,
              workflowBudgetTokens: 20000,
            },
          });
          assert.equal(finish.statusCode, 202, finish.body);
          await processNextAiAnalysis({
            prisma,
            key: "synthetic",
            encryptionKey: () => key,
            fetcher,
            logError: (code, _id, error) =>
              assert.fail(error instanceof Error ? error.stack : code),
          });
          const finished = await prisma.aiAnalysis.findUniqueOrThrow({
            where: { id: finish.json().analysis.id },
          });
          assert.equal(
            finished.status,
            "COMPLETED",
            finished.errorMessage ?? "",
          );
          assert.equal(
            chapterCalls - beforeFinish.chapterCalls,
            1,
            "Normal continuation writes only the missing chapter.",
          );
          assert.equal(
            imageCalls - beforeFinish.imageCalls,
            1,
            "New reference images survive the partial regeneration boundary.",
          );
        }
      }
      for (const recovery of ["artwork-plan", "provider-response"] as const) {
        await context.test(
          `legacy three-art plan upgrades once with ${recovery} recovery, keeping nine chapters and a paid image`,
          async () => {
            const owner = await prisma.user.create({
              data: { tokenWallet: { create: { balanceMicros: 10_000_000 } } },
            });
            const project = await prisma.project.create({
              data: {
                userId: owner.id,
                name: "Legacy plan upgrade",
                isDraft: true,
              },
            });
            const legacySurvey = {
              ...survey,
              referenceImageIds: [
                (await addReference(owner.id, project.id)).id,
              ],
            };
            const legacyPlan = projectBriefPlanSchema.parse({
              ...plan,
              artworks: plan.artworks.slice(1),
            });
            const sourceUpdatedAt = project.updatedAt.toISOString();
            const month = new Date().toISOString().slice(0, 7);
            const hash = (value: unknown) =>
              createHash("sha256").update(JSON.stringify(value)).digest("hex");
            const planHash = hash({
              version: 1,
              projectId: project.id,
              sourceUpdatedAt,
              mode: "extended",
              survey: legacySurvey,
            });
            const specification = await prisma.aiAnalysis.create({
              data: {
                userId: owner.id,
                projectId: project.id,
                kind: "PROJECT_BRIEF_SPECIFICATION",
                status: "COMPLETED",
                requestKey: randomUUID(),
                model: advancedAnalysisModel,
                budgetMonth: month,
                estimatedCostMicros: 6000,
                inputFingerprint: projectBriefFingerprint(
                  project,
                  legacySurvey,
                  "extended",
                ),
                inputContext: {
                  survey: legacySurvey,
                  sourceUpdatedAt,
                  documentMode: "extended",
                  generationStage: "specification",
                },
              },
            });
            await prisma.projectBriefCheckpoint.create({
              data: {
                analysisId: specification.id,
                checkpointKey: "specification",
                phase: "specification_approved_pending",
                inputHash: planHash,
                costMicros: 6000,
                result: {
                  plan: legacyPlan,
                  citations: [
                    { title: "Source one", url: "https://example.test/one" },
                    { title: "Source two", url: "https://example.test/two" },
                  ],
                },
              },
            });
            const parent = await prisma.aiAnalysis.create({
              data: {
                userId: owner.id,
                projectId: project.id,
                kind: "PROJECT_BRIEF",
                status: "PAUSED",
                requestKey: randomUUID(),
                model: analysisModel,
                budgetMonth: month,
                estimatedCostMicros: 200000,
                inputFingerprint: projectBriefFingerprint(
                  project,
                  legacySurvey,
                  "extended",
                ),
                inputContext: {
                  survey: legacySurvey,
                  sourceUpdatedAt,
                  documentMode: "extended",
                  generationStage: "generate",
                  approvedSpecificationId: specification.id,
                  tokenConsent: "workflow",
                  workflowBudgetTokens: 400,
                },
              },
            });
            const originalImageHash = hash({
              projectId: project.id,
              sourceUpdatedAt,
              artwork: legacyPlan.artworks[0],
              index: 0,
            });
            await prisma.projectBriefCheckpoint.createMany({
              data: [
                ...legacyPlan.sections.slice(0, 9).map((outline, index) => ({
                  analysisId: parent.id,
                  checkpointKey: `chapter:${outline.id}`,
                  phase: "chapter_checkpointed",
                  inputHash: hash({
                    projectId: project.id,
                    sourceUpdatedAt,
                    mode: "extended",
                    survey: legacySurvey,
                    plan: legacyPlan,
                    section: outline,
                  }),
                  result: sections[index]!,
                  costMicros: 10000,
                })),
                {
                  analysisId: parent.id,
                  checkpointKey: "artwork:0",
                  phase: "artwork_checkpointed",
                  inputHash: originalImageHash,
                  result: { encrypted: encryptSecret(png, key) },
                  costMicros: projectBriefArtworkCostMicros,
                },
              ],
            });
            const additions = [
              plan.artworks[0]!,
              ...Array.from({ length: 4 }, (_, index) => ({
                kind: "object",
                title: `Rekwizyt ${index}`,
                description: detail,
                prompt: `${detail} Front, back, left and right views of the same prop on one asset sheet.`,
              })),
            ];
            let replanCalls = 0;
            let chapterCalls = 0;
            let imageCalls = 0;
            let visualCalls = 0;
            let referenceCalls = 0;
            const fetcher: typeof fetch = async (resource, init) => {
              const url = String(resource);
              if (url.endsWith("/input_tokens"))
                return Response.json({
                  object: "response.input_tokens",
                  input_tokens: 1000,
                });
              if (
                url.endsWith("/images/edits") ||
                url.endsWith("/images/generations")
              ) {
                const imageRequest = JSON.parse(String(init?.body));
                assert.equal(
                  imageRequest.images[0].image_url,
                  `data:image/png;base64,${png}`,
                );
                assert.match(imageRequest.prompt, /Bryłowe budynki 3D-looking/);
                imageCalls++;
                return Response.json({ data: [{ b64_json: png }] });
              }
              assert.equal(url, "https://api.openai.com/v1/responses");
              const body = JSON.parse(String(init?.body));
              const schema = body.text.format.name;
              const isReplan = schema === "project_brief_artwork_plan";
              const isReferences = schema === "project_brief_visual_references";
              if (isReferences) {
                referenceCalls++;
                assert.equal(
                  body.input[0].content[1].image_url,
                  `data:image/png;base64,${png}`,
                );
              } else {
                const referenceData = body.input[0].content.find(
                  (item: { type: string; text?: string }) =>
                    item.type === "input_text" &&
                    item.text?.startsWith('{"visualReferences":'),
                );
                assert.deepEqual(JSON.parse(referenceData.text), {
                  visualReferences,
                });
              }
              const result = isReferences
                ? visualReferences
                : isReplan
                  ? (replanCalls++, { additionalArtworks: additions })
                  : schema === "project_brief_triage"
                    ? triageAnswer(Array<number>(12).fill(2))
                    : schema === "project_brief_chapter"
                      ? sections[9 + chapterCalls++]
                      : schema === "project_brief_visuals"
                        ? chapterVisuals(++visualCalls)
                        : {
                            status: "passed",
                            findings: [],
                            unresolvedRisks: [],
                            affectedSectionIds: [],
                          };
              assert.notEqual(
                schema,
                "project_brief",
                "Do not regenerate the approved specification.",
              );
              return Response.json({
                id: `legacy-${schema}-${chapterCalls}`,
                model: body.model,
                status: "completed",
                usage: {
                  input_tokens: 1000,
                  output_tokens: isReplan ? maximumPolicyOutputTokens : 1000,
                  input_tokens_details: { cached_tokens: 0 },
                },
                output: [
                  {
                    type: "message",
                    role: "assistant",
                    status: "completed",
                    content: [
                      { type: "output_text", text: JSON.stringify(result) },
                    ],
                  },
                ],
              });
            };
            const app = Fastify();
            context.after(() => app.close());
            app.setErrorHandler((error, _request, reply) => {
              if (error instanceof ApiError)
                return reply
                  .code(error.statusCode)
                  .send({ error: { code: error.code } });
              return reply.code(500).send(error);
            });
            attachTokenQuoteContext(app, {
              secret: () => key,
              prepare: async () => {
                assert.fail(
                  "Continuation under existing workflow consent must not request another quote.",
                );
              },
            });
            registerAnalysisRoutes(app, {
              prisma,
              enabled: () => true,
              authenticate: async () => owner.id,
              encryptionKey: () => key,
              fetcher,
            });
            const resume = async (
              resumeAnalysisId: string,
              workflowBudgetTokens: number,
            ) => {
              const response = await app.inject({
                method: "POST",
                url: `/api/workspace/projects/${project.id}/brief-generations`,
                payload: {
                  requestKey: randomUUID(),
                  mode: "extended",
                  survey: legacySurvey,
                  generationStage: "generate",
                  tokenConsent: "workflow",
                  approvedSpecificationId: specification.id,
                  resumeAnalysisId,
                  workflowBudgetTokens,
                },
              });
              assert.equal(response.statusCode, 202, response.body);
              await processNextAiAnalysis({
                prisma,
                key: "synthetic",
                encryptionKey: () => key,
                fetcher,
                logError: (code, _id, error) =>
                  assert.fail(error instanceof Error ? error.stack : code),
              });
              return prisma.aiAnalysis.findUniqueOrThrow({
                where: { id: response.json().analysis.id },
              });
            };
            const paused = await resume(parent.id, 400);
            assert.equal(paused.status, "PAUSED");
            assert.equal(
              paused.errorCode,
              "PROJECT_BRIEF_CONTINUATION_REQUIRED",
            );
            assert.equal(replanCalls, 1);
            assert.equal(
              chapterCalls,
              0,
              "Nine completed chapters survive an artwork-only upgrade.",
            );
            assert.equal(imageCalls, 0);
            assert.equal(
              referenceCalls,
              1,
              "Extract the missing image context once without rewriting the approved plan.",
            );
            const upgrade =
              await prisma.projectBriefCheckpoint.findUniqueOrThrow({
                where: {
                  analysisId_checkpointKey: {
                    analysisId: paused.id,
                    checkpointKey: "artwork-plan",
                  },
                },
              });
            assert.equal(
              z
                .object({ additionalArtworks: z.array(z.unknown()) })
                .parse(upgrade.result).additionalArtworks.length,
              5,
            );
            assert.equal(
              z
                .object({
                  projectBriefProgress: z.object({ totalArtworks: z.number() }),
                })
                .parse(paused.result).projectBriefProgress.totalArtworks,
              8,
            );
            if (recovery === "provider-response") {
              const providerCheckpoint =
                await prisma.projectBriefCheckpoint.findUniqueOrThrow({
                  where: {
                    analysisId_checkpointKey: {
                      analysisId: paused.id,
                      checkpointKey: "provider:artwork-plan",
                    },
                  },
                });
              const stored = z
                .object({ encrypted: z.string() })
                .parse(providerCheckpoint.result);
              const providerResponse = JSON.parse(
                decryptSecret(stored.encrypted, key),
              );
              providerResponse.model += "-2026-01-15";
              await prisma.projectBriefCheckpoint.update({
                where: { id: providerCheckpoint.id },
                data: {
                  result: {
                    encrypted: encryptSecret(
                      JSON.stringify(providerResponse),
                      key,
                    ),
                  },
                },
              });
              await prisma.projectBriefCheckpoint.delete({
                where: {
                  analysisId_checkpointKey: {
                    analysisId: paused.id,
                    checkpointKey: "artwork-plan",
                  },
                },
              });
              await prisma.projectBriefCheckpoint.delete({
                where: {
                  analysisId_checkpointKey: {
                    analysisId: paused.id,
                    checkpointKey: "visual-reference-context",
                  },
                },
              });
            }
            const preview = await app.inject({
              method: "GET",
              url: `/api/workspace/analyses/${paused.id}/project-brief-preview?refresh=2`,
            });
            assert.equal(preview.statusCode, 200);
            assert.ok(
              (await PDFDocument.load(preview.rawPayload)).getPageCount() >= 9,
            );
            const completed = await resume(paused.id, 2500);
            assert.equal(completed.status, "COMPLETED");
            assert.equal(
              replanCalls,
              1,
              "Reuse the paid artwork-plan checkpoint instead of replanning twice.",
            );
            assert.equal(
              referenceCalls,
              1,
              "Reuse the visual observations across pauses without another paid image analysis.",
            );
            assert.equal(
              chapterCalls,
              3,
              "Write only the remaining chapters, not the nine already complete.",
            );
            assert.equal(
              imageCalls,
              7,
              "Reuse the old paid image and generate only two old missing and five additional images.",
            );
            const saved = z
              .object({
                document: z.object({ artworks: z.array(z.unknown()) }),
                artworkFiles: z.array(z.unknown()),
                specification: z.object({
                  visualReferences: projectBriefReferencesSchema,
                }),
              })
              .parse(completed.result);
            assert.deepEqual(
              saved.specification.visualReferences,
              visualReferences,
            );
            assert.equal(saved.document.artworks.length, 8);
            assert.equal(saved.artworkFiles.length, 8);
            const original =
              await prisma.projectBriefCheckpoint.findUniqueOrThrow({
                where: {
                  analysisId_checkpointKey: {
                    analysisId: completed.id,
                    checkpointKey: "artwork:0",
                  },
                },
              });
            assert.equal(original.inputHash, originalImageHash);
            assert.equal(
              decryptSecret(
                z.object({ encrypted: z.string() }).parse(original.result)
                  .encrypted,
                key,
              ),
              png,
            );
          },
        );
      }
      const interruptedOwner = await prisma.user.create({
        data: {
          tokenWallet: { create: { balanceMicros: 10_000_000 } },
        },
      });
      const interruptedProject = await prisma.project.create({
        data: {
          userId: interruptedOwner.id,
          name: "Interrupted response",
          isDraft: true,
        },
      });
      const interruptedJob = await reserveAiAnalysis(prisma, {
        userId: interruptedOwner.id,
        projectId: interruptedProject.id,
        teamId: null,
        kind: "PROJECT_BRIEF_SPECIFICATION",
        requestKey: randomUUID(),
        inputFingerprint: projectBriefFingerprint(
          interruptedProject,
          survey,
          "extended",
        ),
        inputContext: {
          survey,
          sourceUpdatedAt: interruptedProject.updatedAt.toISOString(),
          documentMode: "extended",
          generationStage: "specification",
          tokenConsent: "survey_analysis",
        },
      });
      let interruptedCalls = 0;
      await processNextAiAnalysis({
        prisma,
        key: "synthetic",
        encryptionKey: () => key,
        fetcher: async (resource) => {
          if (String(resource).endsWith("/input_tokens")) {
            return Response.json({
              object: "response.input_tokens",
              input_tokens: 30000,
            });
          }
          interruptedCalls++;
          return Response.json({
            id: "synthetic-incomplete",
            model: analysisModel,
            status: "incomplete",
            incomplete_details: { reason: "max_output_tokens" },
            usage: {
              input_tokens: 30000,
              output_tokens: 6000,
              input_tokens_details: { cached_tokens: 0 },
            },
            output: [
              {
                type: "message",
                role: "assistant",
                status: "incomplete",
                content: [
                  {
                    type: "output_text",
                    text: '{"specification":{"summary":"Zapisana część odpowiedzi',
                  },
                ],
              },
            ],
          });
        },
        logError: (code) => assert.equal(code, "OPENAI_OUTPUT_LIMIT"),
      });
      const interrupted = await prisma.aiAnalysis.findUniqueOrThrow({
        where: { id: interruptedJob.id },
      });
      assert.equal(interrupted.status, "FAILED");
      assert.equal(
        interruptedCalls,
        1,
        "An incomplete paid response must not be retried automatically.",
      );
      assert.ok(interrupted.estimatedCostMicros! > 0);
      const preserved = await prisma.projectBriefCheckpoint.findUniqueOrThrow({
        where: {
          analysisId_checkpointKey: {
            analysisId: interrupted.id,
            checkpointKey: "provider:initial",
          },
        },
      });
      const encrypted = z
        .object({ encrypted: z.string() })
        .parse(preserved.result);
      assert.equal(
        JSON.parse(decryptSecret(encrypted.encrypted, key)).id,
        "synthetic-incomplete",
        "Even an incomplete provider response must be retained, encrypted, before parsing.",
      );

      type RoutedCall = { schema: string; model: string; attempt: number };
      // Runs one complete basic-mode generation against a provider that answers per model and can misbehave on demand.
      const runRouted = async (options: {
        complexities: readonly number[];
        tableHints?: Record<number, string[]>;
        intercept?: (call: RoutedCall) => "reject" | "invalid" | undefined;
      }) => {
        resetUnavailableModels();
        const owner = await prisma.user.create({
          data: {
            tokenWallet: { create: { balanceMicros: 10_000_000 } },
          },
        });
        const project = await prisma.project.create({
          data: {
            userId: owner.id,
            name: "Routed generation",
            isDraft: true,
          },
        });
        const basicPlan = { ...plan, sections: plan.sections.slice(0, 4) };
        const served: Array<{ schema: string; model: string }> = [];
        const attempts = new Map<string, number>();
        let rejected = 0;
        let images = 0;
        let chapters = 0;
        let visuals = 0;
        let spentMicros = 0;
        const routedFetcher: typeof fetch = async (resource, init) => {
          const url = String(resource);
          if (url.endsWith("/input_tokens"))
            return Response.json({
              object: "response.input_tokens",
              input_tokens: 30000,
            });
          if (
            url.endsWith("/images/generations") ||
            url.endsWith("/images/edits")
          ) {
            images++;
            return Response.json({ data: [{ b64_json: png }] });
          }
          assert.equal(url, "https://api.openai.com/v1/responses");
          const body = JSON.parse(String(init?.body));
          const schema = z.string().parse(body.text.format.name);
          const model = z.string().parse(body.model);
          const attempt = (attempts.get(`${schema}:${model}`) ?? 0) + 1;
          attempts.set(`${schema}:${model}`, attempt);
          const verdict = options.intercept?.({ schema, model, attempt });
          if (verdict === "reject") {
            rejected++;
            return Response.json(
              {
                error: {
                  code: "model_not_found",
                  type: "invalid_request_error",
                },
              },
              { status: 404 },
            );
          }
          const outputTokens =
            schema === "project_brief"
              ? 5000
              : schema === "project_brief_chapter"
                ? 6000
                : schema === "project_brief_triage"
                  ? 1200
                  : 1500;
          spentMicros += modelCostMicros(model, 30000, 0, outputTokens);
          served.push({ schema, model });
          const result =
            verdict === "invalid"
              ? { unexpected: "not a chapter" }
              : schema === "project_brief"
                ? { specification: { ...basicPlan, additionalDocuments: [] }, estimatedGenerationTokens: 2000 }
                : schema === "project_brief_triage"
                  ? triageAnswer(options.complexities, options.tableHints)
                  : schema === "project_brief_chapter"
                    ? sections[chapters++]
                    : schema === "project_brief_visuals"
                      ? chapterVisuals(++visuals)
                      : {
                          status: "passed",
                          findings: [],
                          unresolvedRisks: [],
                          affectedSectionIds: [],
                        };
          return Response.json({
            id: `routed-${served.length}`,
            model,
            status: "completed",
            usage: {
              input_tokens: 30000,
              output_tokens: outputTokens,
              input_tokens_details: { cached_tokens: 0 },
            },
            output: [
              {
                type: "message",
                role: "assistant",
                status: "completed",
                content: [
                  {
                    type: "output_text",
                    text: JSON.stringify(result),
                    annotations:
                      schema === "project_brief"
                        ? [
                            {
                              type: "url_citation",
                              title: "Source one",
                              url: "https://example.test/one",
                            },
                            {
                              type: "url_citation",
                              title: "Source two",
                              url: "https://example.test/two",
                            },
                          ]
                        : [],
                  },
                ],
              },
            ],
          });
        };
        const routing = Fastify();
        try {
          routing.setErrorHandler((error, _request, reply) => {
            if (error instanceof ApiError)
              return reply
                .code(error.statusCode)
                .send({ error: { code: error.code } });
            return reply.code(500).send(error);
          });
          attachTokenQuoteContext(routing, {
            secret: () => key,
            prepare: async () => {
              throw new Error(
                "Explicit workflow consent must not request another quote.",
              );
            },
          });
          registerAnalysisRoutes(routing, {
            prisma,
            enabled: () => true,
            authenticate: async () => owner.id,
            encryptionKey: () => key,
            fetcher: routedFetcher,
          });
          const work = () =>
            processNextAiAnalysis({
              prisma,
              key: "synthetic",
              encryptionKey: () => key,
              fetcher: routedFetcher,
              logError: (code, _id, error) =>
                assert.fail(error instanceof Error ? error.stack : code),
            });
          const endpoint = `/api/workspace/projects/${project.id}/brief-generations`;
          const adaptiveSurvey = await withAnsweredQuestions(prisma, project.id, survey);
          const analyze = await routing.inject({
            method: "POST",
            url: endpoint,
            payload: {
              requestKey: randomUUID(),
              mode: "basic",
              survey: adaptiveSurvey,
              generationStage: "specification",
              tokenConsent: "survey_analysis",
            },
          });
          assert.equal(analyze.statusCode, 202, analyze.body);
          await work();
          const specification = await prisma.aiAnalysis.findUniqueOrThrow({
            where: { id: analyze.json().analysis.id },
          });
          assert.equal(specification.status, "COMPLETED");
          const draft = z
            .object({
              projectBriefDraft: z.object({ analysisTokens: z.number() }),
            })
            .parse(specification.result).projectBriefDraft;
          const spentBefore = spentMicros;
          const start = await routing.inject({
            method: "POST",
            url: endpoint,
            payload: {
              requestKey: randomUUID(),
              mode: "basic",
              survey: adaptiveSurvey,
              generationStage: "generate",
              tokenConsent: "workflow",
              approvedSpecificationId: specification.id,
              workflowBudgetTokens: Math.ceil(draft.analysisTokens) + 2000,
            },
          });
          assert.equal(start.statusCode, 202, start.body);
          await work();
          const completed = await prisma.aiAnalysis.findUniqueOrThrow({
            where: { id: start.json().analysis.id },
          });
          if (completed.status === "COMPLETED") {
            const stored = z
              .object({
                totalCostMicros: z.number(),
                costBreakdown: z.object({
                  specificationCostMicros: z.number(),
                }),
              })
              .parse(completed.result);
            const summary = await projectBriefUsageSummary(prisma, completed);
            assert.equal(
              stored.totalCostMicros,
              summary!.totalCostMicros,
              "The final total includes the questionnaire even when generation never needed a continuation.",
            );
            assert.equal(
              stored.costBreakdown.specificationCostMicros,
              specification.estimatedCostMicros,
            );
          }
          const events = z
            .object({
              projectBriefEvents: z.array(
                z.object({ phase: z.string() }).passthrough(),
              ),
            })
            .parse(completed.result).projectBriefEvents;
          return {
            completed,
            events,
            served,
            rejected,
            images,
            specificationModels: served
              .filter((call) => call.schema === "project_brief")
              .map((call) => call.model),
            generatedMicros: spentMicros - spentBefore,
            modelsFor: (schema: string) =>
              served
                .filter((call) => call.schema === schema)
                .map((call) => call.model),
          };
        } finally {
          await routing.close();
          resetUnavailableModels();
        }
      };

      await context.test(
        "every stage runs on the cheapest model that fits its complexity and a weak answer escalates once",
        async () => {
          const routed = await runRouted({
            complexities: [1, 3, 5, 2],
            tableHints: {
              3: ["Tabela budynków ratusza: koszt, wymagania i czas budowy"],
            },
            intercept: (call) =>
              call.schema === "project_brief_chapter" &&
              call.model === economyAnalysisModel &&
              call.attempt === 1
                ? "invalid"
                : undefined,
          });
          assert.equal(routed.completed.status, "COMPLETED");
          assert.deepEqual(routed.specificationModels, [analysisModel]);
          assert.deepEqual(routed.modelsFor("project_brief_triage"), [
            economyAnalysisModel,
          ]);
          assert.deepEqual(
            routed.modelsFor("project_brief_chapter"),
            [
              economyAnalysisModel,
              analysisModel,
              advancedAnalysisModel,
              premiumAnalysisModel,
              analysisModel,
            ],
            "Trivial, moderate, hard and demanding chapters use four different tiers; the weak answer is redone one tier up.",
          );
          assert.deepEqual(
            routed.modelsFor("project_brief_visuals"),
            [
              analysisModel,
              advancedAnalysisModel,
              advancedAnalysisModel,
              advancedAnalysisModel,
            ],
            "A chapter with a data table is drawn one tier higher than its text.",
          );
          assert.deepEqual(
            routed.modelsFor("project_brief_quality"),
            Array(4).fill(advancedAnalysisModel),
            "Reviews follow the average and the hardest chapter.",
          );
          assert.equal(
            routed.completed.estimatedCostMicros,
            routed.generatedMicros +
              routed.images * projectBriefArtworkCostMicros,
            "Every call, including the discarded weak answer, is settled at the rate of the model that answered.",
          );
          const escalation = routed.events.find(
            (event) => event.phase === "model_escalated",
          );
          assert.ok(
            escalation,
            "The live log must say when a cheaper model was replaced.",
          );
          assert.equal(escalation.from, modelLabel(economyAnalysisModel));
          assert.equal(escalation.to, modelLabel(analysisModel));
          const demanding = routed.events.find(
            (event) =>
              event.phase === "stage_request_started" &&
              event.stage === "chapter" &&
              event.model === modelLabel(premiumAnalysisModel),
          );
          assert.ok(
            demanding,
            "The log names the model chosen for each stage.",
          );
          assert.equal(demanding.complexity, 5);
        },
      );

      await context.test(
        "a model the provider rejects up front is replaced at no cost and avoided afterwards",
        async () => {
          const routed = await runRouted({
            complexities: [3, 3, 3, 3],
            intercept: (call) =>
              call.model === advancedAnalysisModel ? "reject" : undefined,
          });
          assert.equal(routed.completed.status, "COMPLETED");
          assert.equal(
            routed.rejected,
            1,
            "Once refused, the model is not asked again.",
          );
          assert.ok(
            !routed.served.some((call) => call.model === advancedAnalysisModel),
          );
          assert.deepEqual(
            [...new Set(routed.modelsFor("project_brief_chapter"))],
            [analysisModel],
          );
          const fallback = routed.events.find(
            (event) => event.phase === "model_fallback",
          );
          assert.ok(
            fallback,
            "The live log must say that the model was replaced.",
          );
          assert.equal(fallback.from, modelLabel(advancedAnalysisModel));
          assert.equal(fallback.to, modelLabel(analysisModel));
          assert.equal(
            routed.completed.estimatedCostMicros,
            routed.generatedMicros +
              routed.images * projectBriefArtworkCostMicros,
            "A refused request is never charged.",
          );
        },
      );
    },
  );
  let externalCalls = 0;
  const fetcher: typeof fetch = async () => {
    externalCalls++;
    throw new Error("No external network calls are allowed in this test.");
  };
  let app = createApp({ prisma, config, fetcher });
  context.after(() => app.close());
  const response = await app.inject({
    method: "POST",
    url: "/api/auth/register",
    payload: {
      email: `brief-${randomUUID()}@workspace.example.test`,
      password: "Synthetic-password-12345",
    },
  });
  assert.equal(response.statusCode, 201, response.body);
  const session = response.json();
  const userId: string = session.user.id;
  const headers = {
    authorization: "Bearer " + session.sessionToken,
    "x-csrf-token": session.csrfToken,
  };
  const project = await prisma.project.create({
    data: { userId, name: "Saved brief", isDraft: true },
  });
  const team = await prisma.team.create({
    data: { userId, projectId: project.id, name: "Documentation" },
  });
  const endpoint = `/api/workspace/projects/${project.id}`;
  const draft = {
    mode: "basic",
    step: 1,
    survey: { audience: "Niepełna ankieta" },
    referenceImages: [],
    assistantConversation: {
      messages: [{ question: "Przygotuj szkic", answer: "Szkic jest gotowy." }],
      activeTopicId: "project-topic",
      topics: [
        {
          id: "project-topic",
          title: "Nowy projekt",
          teamId: team.id,
          messages: [
            { question: "Przygotuj szkic", answer: "Szkic jest gotowy." },
          ],
          state: {
            projectMode: true,
            awaitingRepository: true,
            projectDraftId: project.id,
            projectPrompt: "Przygotuj szkic projektu.",
          },
        },
      ],
      originalPrompt: "Przygotuj szkic projektu.",
      documentScope: "basic",
      projectMode: true,
      awaitingRepository: true,
      awaitingDocumentSetup: false,
      botDriving: true,
      botActivity: "Analizuję projekt.",
      projectPrompt: "Przygotuj szkic projektu.",
      projectDraftId: project.id,
      repositorySelection: {
        accountId: "github",
        repository: "owner/shared",
      },
      selectedDocumentScope: "extended",
      targetDate: null,
      teamRecommendation: {
        existingTeamId: null,
        proposedTeamName: "Zespół projektu",
        proposedTeamDescription: "Zespół botów do realizacji projektu.",
        botIds: [],
        rationale: "Nie wybrano jeszcze dostępnych botów.",
      },
    },
  };
  const saved = await app.inject({
    method: "PUT",
    url: `${endpoint}/brief-survey`,
    headers,
    payload: draft,
  });
  assert.equal(saved.statusCode, 200, saved.body);
  assert.equal(
    (
      await prisma.project.findUniqueOrThrow({ where: { id: project.id } })
    ).updatedAt.toISOString(),
    project.updatedAt.toISOString(),
    "Saving answers must not invalidate approved specification source versions.",
  );
  await app.close();
  app = createApp({ prisma, config, fetcher });
  const restored = await app.inject({
    method: "GET",
    url: `${endpoint}/brief-survey`,
    headers,
  });
  assert.equal(restored.statusCode, 200, restored.body);
  assert.deepEqual(restored.json().draft, draft);
  assert.equal(
    (await app.inject({ method: "GET", url: `${endpoint}/brief-survey` }))
      .statusCode,
    401,
  );
  const other = await prisma.user.create({ data: {} });
  const privateProject = await prisma.project.create({
    data: { userId: other.id, name: "Private" },
  });
  assert.equal(
    (
      await app.inject({
        method: "GET",
        url: `/api/workspace/projects/${privateProject.id}/brief-survey`,
        headers,
      })
    ).statusCode,
    404,
  );
  const survey = projectBriefSurveySchema.parse({
    projectType: "application",
    platforms: ["web"],
    languages: ["polish"],
    monetization: "free",
    audience: "Zespoły zarządzające zadaniami.",
    objective: "Zarządzanie zadaniami i wspólnym postępem zespołu.",
    shortDescription: "Aplikacja do tworzenia i śledzenia zadań w zespołach.",
    keyFeatures: ["Zarządzanie zadaniami"],
  });
  const estimate = await app.inject({
    method: "POST",
    url: `${endpoint}/brief-estimate`,
    headers,
    payload: { mode: "basic", survey },
  });
  assert.equal(estimate.statusCode, 200, estimate.body);
  assert.ok(estimate.json().estimate.estimatedTokens > 0);
  const longSurvey = {
    ...survey,
    keyFeatures: Array.from({ length: 20 }, () =>
      "Szczegółowe wymagania systemu. ".repeat(80),
    ),
    referenceImageIds: [
      "c1234567890123456789012345",
      "c2234567890123456789012345",
      "c3234567890123456789012345",
    ],
  };
  for (const mode of ["basic", "extended", "complete"]) {
    const longEstimate = await app.inject({
      method: "POST",
      url: `${endpoint}/brief-estimate`,
      headers,
      payload: { mode, survey: longSurvey },
    });
    assert.equal(longEstimate.statusCode, 200, longEstimate.body);
    assert.ok(
      longEstimate.json().estimate.estimatedTokens >
        estimate.json().estimate.estimatedTokens,
    );
  }
  const oversizedEstimate = await app.inject({
    method: "POST",
    url: `${endpoint}/brief-estimate`,
    headers,
    payload: {
      mode: "extended",
      survey: { ...survey, keyFeatures: Array(200).fill("x".repeat(3000)) },
    },
  });
  assert.equal(oversizedEstimate.statusCode, 413, oversizedEstimate.body);
  assert.equal(oversizedEstimate.json().error.code, "AI_INPUT_TOO_LARGE");
  assert.equal(externalCalls, 0, "Estimate must be local and free.");

  const month = new Date().toISOString().slice(0, 7);
  await prisma.aiBudgetPeriod.upsert({
    where: { month },
    create: { month },
    update: {},
  });
  const detailedSurvey = projectBriefSurveySchema.parse({
    ...survey,
    projectType: "computer_game",
    specialistDetails: { worldAndStory: "Świat gry.", genre: "Gra logiczna." },
  });
  await prisma.$transaction(async (tx) => {
    const previewJob = await tx.aiAnalysis.create({
      data: {
        userId,
        projectId: project.id,
        kind: "PROJECT_BRIEF_SPECIFICATION",
        status: "CANCELLED",
        requestKey: randomUUID(),
        model: analysisModel,
        budgetMonth: month,
        reservedCostMicros: 500000,
        inputFingerprint: projectBriefFingerprint(
          project,
          detailedSurvey,
          "extended",
        ),
        inputContext: {
          survey: detailedSurvey,
          sourceUpdatedAt: project.updatedAt.toISOString(),
          documentMode: "extended",
          generationStage: "specification",
        },
      },
    });
    const persistedSurvey = z
      .object({ survey: projectBriefSurveySchema })
      .parse(previewJob.inputContext).survey;
    assert.notDeepEqual(
      Object.keys(persistedSurvey.specialistDetails),
      Object.keys(detailedSurvey.specialistDetails),
      "Fixture must reproduce PostgreSQL JSONB key reordering.",
    );
    const preview = await prepareProjectBriefOperation(
      tx,
      previewJob,
      () => encryptionKey,
      "",
      fetcher,
    );
    assert.ok(preview.request);
    await assert.rejects(
      prepareProjectBriefOperation(
        tx,
        {
          ...previewJob,
          inputFingerprint: projectBriefFingerprint(
            project,
            {
              ...detailedSurvey,
              specialistDetails: {
                ...detailedSurvey.specialistDetails,
                genre: "Inny gatunek.",
              },
            },
            "extended",
          ),
        },
        () => encryptionKey,
        "",
        fetcher,
      ),
      { code: "AI_SOURCE_CHANGED" },
    );
    await tx.aiAnalysis.delete({ where: { id: previewJob.id } });
  });
  assert.equal(
    externalCalls,
    0,
    "Preparing the quote must not submit paid generation.",
  );
  const specification = await prisma.aiAnalysis.create({
    data: {
      userId,
      projectId: project.id,
      kind: "PROJECT_BRIEF_SPECIFICATION",
      status: "CANCELLED",
      requestKey: randomUUID(),
      model: analysisModel,
      budgetMonth: month,
      reservedCostMicros: 500000,
      inputFingerprint: "a".repeat(64),
    },
  });
  assert.equal(specification.teamId, null);
  await assert.rejects(
    prisma.aiAnalysis.create({
      data: {
        userId,
        projectId: project.id,
        teamId: team.id,
        kind: "PROJECT_BRIEF_SPECIFICATION",
        requestKey: randomUUID(),
        model: analysisModel,
        budgetMonth: month,
        reservedCostMicros: 500000,
        inputFingerprint: "a".repeat(64),
      },
    }),
    /AiAnalysis_scope_check/,
  );
  await prisma.aiAnalysis.update({
    where: { id: specification.id },
    data: { status: "CANCELLED" },
  });

  const job = await prisma.aiAnalysis.create({
    data: {
      userId,
      projectId: project.id,
      kind: "PROJECT_BRIEF",
      status: "CANCELLED",
      requestKey: randomUUID(),
      model: analysisModel,
      budgetMonth: month,
      reservedCostMicros: 1000000,
      inputFingerprint: projectBriefFingerprint(project, survey, "basic"),
      inputContext: {
        survey,
        sourceUpdatedAt: project.updatedAt.toISOString(),
        documentMode: "basic",
        generationStage: "generate",
        documentTeamId: team.id,
      },
    },
  });
  const resumableDraft = {
    ...draft,
    step: 3,
    analysisId: null,
    approvedSpecificationId: null,
    resumeAnalysisId: job.id,
    generationStage: null,
    generationRequestKey: randomUUID(),
    generationStartUnconfirmed: true,
  };
  const savedResume = await app.inject({
    method: "PUT",
    url: `${endpoint}/brief-survey`,
    headers,
    payload: resumableDraft,
  });
  assert.equal(savedResume.statusCode, 200, savedResume.body);
  assert.deepEqual(
    (
      await app.inject({
        method: "GET",
        url: `${endpoint}/brief-survey`,
        headers,
      })
    ).json().draft,
    resumableDraft,
  );
  const invalidDraft = await app.inject({
    method: "PUT",
    url: `${endpoint}/brief-survey`,
    headers,
    payload: { ...resumableDraft, workflowBudgetTokens: -1 },
  });
  assert.equal(invalidDraft.statusCode, 400);
  assert.ok(invalidDraft.json().error.fieldErrors.workflowBudgetTokens);
  const foreignResume = await prisma.aiAnalysis.create({
    data: {
      userId: other.id,
      projectId: privateProject.id,
      kind: "PROJECT_BRIEF",
      requestKey: randomUUID(),
      model: analysisModel,
      budgetMonth: month,
      reservedCostMicros: 1,
      inputFingerprint: "b".repeat(64),
    },
  });
  assert.equal(
    (
      await app.inject({
        method: "PUT",
        url: `${endpoint}/brief-survey`,
        headers,
        payload: { ...resumableDraft, resumeAnalysisId: foreignResume.id },
      })
    ).statusCode,
    409,
  );
  await prisma.aiAnalysis.delete({ where: { id: foreignResume.id } });
  const operation = await prepareProjectBriefOperation(
    prisma,
    job,
    () => encryptionKey,
    "",
    fetcher,
  );
  const detail =
    "Szczegółowy opis funkcji, odpowiedzialności i zachowania systemu. ";
  const artworks = Array.from({ length: 3 }, (_, index) => ({
    kind: "interface",
    title: `Widok ${index}`,
    description: detail,
    prompt: detail,
  }));
  const document = {
    summary: detail,
    designSystem: detail.repeat(2),
    sections: Array.from({ length: 4 }, (_, index) => ({
      name: `Moduł ${index}`,
      purpose: detail,
      userExperience: detail,
      interfaceDescription: detail,
      components: [
        { name: "Widok", description: detail },
        { name: "Usługa", description: detail },
      ],
      steps: Array.from({ length: 3 }, (_, step) => ({
        title: `Krok ${step}`,
        details: detail,
      })),
      risks: [detail],
      tests: [detail, detail],
    })),
    artworks,
  };
  const png =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/pWQAAAAASUVORK5CYII=";
  const raw = {
    id: "synthetic-result",
    model: analysisModel,
    status: "completed",
    output: [
      {
        type: "message",
        role: "assistant",
        status: "completed",
        content: [{ type: "output_text", text: JSON.stringify(document) }],
      },
    ],
    projectBriefAssets: {
      artworks,
      images: artworks.map((_, index) => ({
        artworkIndex: index,
        base64: png,
      })),
      citations: [
        { title: "Source one", url: "https://example.test/one" },
        { title: "Source two", url: "https://example.test/two" },
      ],
    },
  };
  await operation.prepareApply?.(raw);
  const result = await prisma.$transaction((tx) => operation.apply(raw, tx));
  assert.ok(result);
  const docs = await prisma.document.findMany({
    where: { projectId: project.id },
    include: { versions: true },
  });
  assert.equal(docs.length, 5);
  assert.ok(docs.every((document) => document.projectBriefApprovalPending));
  assert.equal(docs[0]!.teamId, team.id);
  assert.equal(docs[0]!.versions.length, 1);
  assert.match(
    decryptSecret(docs[0]!.versions[0]!.encryptedContent, encryptionKey),
    /^JVBER/,
  );
  assert.equal(
    (await prisma.project.findUniqueOrThrow({ where: { id: project.id } }))
      .isDraft,
    true,
  );
  assert.equal(
    await prisma.workspaceFile.count({
      where: { projectId: project.id, filename: { endsWith: ".pdf" } },
    }),
    5,
  );
  await prisma.aiAnalysis.update({
    where: { id: job.id },
    data: { status: "COMPLETED", result },
  });
  const generatedResult = projectBriefEditorResultSchema.parse(result);
  const approvalUrl = `${endpoint}/brief-generations/${job.id}/approval`;
  const pendingFiles = await app.inject({
    method: "GET",
    url: `${endpoint}/files`,
    headers,
  });
  assert.equal(pendingFiles.statusCode, 200, pendingFiles.body);
  assert.deepEqual(pendingFiles.json().files, []);
  const projectListBeforeApproval = await app.inject({
    method: "GET",
    url: "/api/projects",
    headers,
  });
  assert.equal(projectListBeforeApproval.statusCode, 200, projectListBeforeApproval.body);
  assert.equal(
    projectListBeforeApproval.json().projects.find(
      (item: { id: string }) => item.id === project.id,
    ).documents.length,
    0,
  );
  const pendingEditor = await app.inject({
    method: "GET",
    url: `${endpoint}/brief-editor`,
    headers,
  });
  assert.equal(pendingEditor.statusCode, 200, pendingEditor.body);
  const blockedEditorSave = await app.inject({
    method: "POST",
    url: `${endpoint}/brief-editor/save`,
    headers,
    payload: {
      sourceAnalysisId: pendingEditor.json().analysisId,
      sourceUpdatedAt: pendingEditor.json().projectUpdatedAt,
      document: pendingEditor.json().document,
      editorElements: pendingEditor.json().editorElements,
      layout: pendingEditor.json().layout,
    },
  });
  assert.equal(blockedEditorSave.statusCode, 409);
  assert.equal(
    blockedEditorSave.json().error.code,
    "PROJECT_BRIEF_APPROVAL_REQUIRED",
  );
  const prematurelyFinalized = await app.inject({
    method: "POST",
    url: approvalUrl,
    headers,
    payload: { complete: true },
  });
  assert.equal(prematurelyFinalized.statusCode, 409);
  const firstChapterApproval = await app.inject({
    method: "POST",
    url: approvalUrl,
    headers,
    payload: { chapterIndex: 0 },
  });
  assert.equal(firstChapterApproval.statusCode, 200, firstChapterApproval.body);
  const partiallyApproved = await app.inject({
    method: "POST",
    url: approvalUrl,
    headers,
    payload: { complete: true },
  });
  assert.equal(partiallyApproved.statusCode, 409);
  for (let chapterIndex = 1; chapterIndex < generatedResult.document.sections.length; chapterIndex++) {
    const approved = await app.inject({
      method: "POST",
      url: approvalUrl,
      headers,
      payload: { chapterIndex },
    });
    assert.equal(approved.statusCode, 200, approved.body);
  }
  for (const documentKey of [
    "main",
    ...(generatedResult.developerFiles ?? []).map((document) => document.suffix),
  ]) {
    const approved = await app.inject({
      method: "POST",
      url: approvalUrl,
      headers,
      payload: { documentKey },
    });
    assert.equal(approved.statusCode, 200, approved.body);
  }
  const allApprovedButNotSaved = await app.inject({
    method: "GET",
    url: `${endpoint}/files`,
    headers,
  });
  assert.deepEqual(allApprovedButNotSaved.json().files, []);
  const finalized = await app.inject({
    method: "POST",
    url: approvalUrl,
    headers,
    payload: { complete: true },
  });
  assert.equal(finalized.statusCode, 200, finalized.body);
  assert.equal(
    finalized.json().analysis.result.projectBriefApproval.completed,
    true,
  );
  const repeatedFinalization = await app.inject({
    method: "POST",
    url: approvalUrl,
    headers,
    payload: { complete: true },
  });
  assert.equal(repeatedFinalization.statusCode, 200, repeatedFinalization.body);
  assert.equal(
    await prisma.workspaceFile.count({
      where: { projectId: project.id, projectBriefApprovalPending: true },
    }),
    0,
  );
  assert.equal(
    await prisma.document.count({
      where: { projectId: project.id, projectBriefApprovalPending: true },
    }),
    0,
  );
  const visibleFiles = await app.inject({
    method: "GET",
    url: `${endpoint}/files`,
    headers,
  });
  assert.equal(visibleFiles.json().files.length, generatedResult.approvalWorkspaceFileIds?.length);
  const listedProjects = await app.inject({
    method: "GET",
    url: "/api/projects",
    headers,
  });
  assert.equal(listedProjects.statusCode, 200, listedProjects.body);
  assert.equal(
    listedProjects.json().projects.find((item: { id: string }) => item.id === project.id).documents.length,
    5,
  );
  const finalizedProject = await prisma.project.findUniqueOrThrow({
    where: { id: project.id },
  });
  assert.equal(finalizedProject.description, generatedResult.summary);
  assert.equal(finalizedProject.brief, generatedResult.summary);
  const editor = await app.inject({
    method: "GET",
    url: `${endpoint}/brief-editor`,
    headers,
  });
  assert.equal(editor.statusCode, 200, editor.body);
  const original = editor.json();
  const edit = {
    sourceAnalysisId: original.analysisId,
    sourceUpdatedAt: original.projectUpdatedAt,
    document: original.document,
    editorElements: original.editorElements,
    layout: original.layout,
  };
  await prisma.antivirusSettings.update({
    where: { id: "global" },
    data: { enabled: false },
  });
  const firstSave = await app.inject({
    method: "POST",
    url: `${endpoint}/brief-editor/save`,
    headers,
    payload: edit,
  });
  assert.equal(firstSave.statusCode, 200, firstSave.body);
  const staleSave = await app.inject({
    method: "POST",
    url: `${endpoint}/brief-editor/save`,
    headers,
    payload: edit,
  });
  assert.equal(staleSave.statusCode, 409, staleSave.body);
  assert.equal(staleSave.json().error.code, "PROJECT_BRIEF_SUPERSEDED");
  const refreshed = await app.inject({
    method: "GET",
    url: `${endpoint}/brief-editor`,
    headers,
  });
  assert.equal(refreshed.statusCode, 200, refreshed.body);
  assert.notEqual(refreshed.json().projectUpdatedAt, original.projectUpdatedAt);
  await prisma.antivirusSettings.update({
    where: { id: "global" },
    data: { enabled: true },
  });
  assert.equal(externalCalls, 0);

  // A budget stop before the first provider call must settle as PAUSED with no charge.
  await prisma.aiAnalysis.update({
    where: { id: job.id },
    data: { status: "CANCELLED" },
  });
  const currentProject = await prisma.project.findUniqueOrThrow({
    where: { id: project.id },
  });
  await prisma.aiBudgetPeriod.update({
    where: { month },
    data: { reservedMicros: { increment: 500000 } },
  });
  const guarded = await prisma.aiAnalysis.create({
    data: {
      userId,
      projectId: project.id,
      kind: "PROJECT_BRIEF_SPECIFICATION",
      requestKey: randomUUID(),
      model: analysisModel,
      budgetMonth: new Date().toISOString().slice(0, 7),
      reservedCostMicros: 500000,
      createdAt: new Date(0),
      inputFingerprint: projectBriefFingerprint(
        currentProject,
        survey,
        "basic",
      ),
      inputContext: {
        survey,
        sourceUpdatedAt: currentProject.updatedAt.toISOString(),
        documentMode: "basic",
        generationStage: "specification",
        workflowBudgetTokens: 1,
      },
    },
  });
  // Only token counting is allowed; any generation request makes this test fail.
  const counter: typeof fetch = async (resource) => {
    assert.match(String(resource), /input_tokens$/);
    return Response.json({
      object: "response.input_tokens",
      input_tokens: 1000,
    });
  };
  await processNextAiAnalysis({
    prisma,
    key: "synthetic",
    encryptionKey: () => encryptionKey,
    fetcher: counter,
    logError: (code) => assert.fail(code),
  });
  const stopped = await prisma.aiAnalysis.findUniqueOrThrow({
    where: { id: guarded.id },
  });
  assert.equal(stopped.status, "PAUSED");
  assert.equal(stopped.errorCode, "PROJECT_BRIEF_CONTINUATION_REQUIRED");
  assert.equal(stopped.estimatedCostMicros, 0);

  const plan = {
    summary: document.summary,
    designSystem: document.designSystem,
    artworks,
    sections: document.sections.map((section, index) => ({
      id: `module-${index}`,
      name: section.name,
      scope: section.purpose,
      dependencies: [],
    })),
    assumptions: [],
    decisions: [],
  };
  await prisma.aiAnalysis.update({
    where: { id: specification.id },
    data: {
      status: "COMPLETED",
      estimatedCostMicros: 6000,
      inputContext: {
        survey,
        sourceUpdatedAt: currentProject.updatedAt.toISOString(),
        documentMode: "basic",
        generationStage: "specification",
      },
    },
  });
  await prisma.projectBriefCheckpoint.create({
    data: {
      analysisId: specification.id,
      checkpointKey: "specification",
      phase: "specification_approved_pending",
      version: 1,
      costMicros: 6000,
      inputHash: createHash("sha256")
        .update(
          JSON.stringify({
            version: 1,
            projectId: project.id,
            sourceUpdatedAt: currentProject.updatedAt.toISOString(),
            mode: "basic",
            survey,
          }),
        )
        .digest("hex"),
      result: {
        plan,
        citations: raw.projectBriefAssets.citations,
        usage: {
          inputTokens: 100,
          outputTokens: 100,
          cachedTokens: 0,
          costMicros: 6000,
        },
      },
    },
  });
  const parent = await prisma.aiAnalysis.create({
    data: {
      userId,
      projectId: project.id,
      kind: "PROJECT_BRIEF",
      status: "PAUSED",
      requestKey: randomUUID(),
      model: analysisModel,
      budgetMonth: month,
      reservedCostMicros: 1000000,
      estimatedCostMicros: 4000,
      inputFingerprint: projectBriefFingerprint(
        currentProject,
        survey,
        "basic",
      ),
      inputContext: {
        survey,
        sourceUpdatedAt: currentProject.updatedAt.toISOString(),
        documentMode: "basic",
        generationStage: "generate",
        approvedSpecificationId: specification.id,
      },
    },
  });
  const resumed = await prisma.aiAnalysis.create({
    data: {
      userId,
      projectId: project.id,
      kind: "PROJECT_BRIEF",
      status: "CANCELLED",
      requestKey: randomUUID(),
      model: analysisModel,
      budgetMonth: month,
      reservedCostMicros: 1000000,
      inputFingerprint: projectBriefFingerprint(
        currentProject,
        survey,
        "basic",
      ),
      inputContext: {
        survey,
        sourceUpdatedAt: currentProject.updatedAt.toISOString(),
        documentMode: "basic",
        generationStage: "generate",
        approvedSpecificationId: specification.id,
        resumeAnalysisId: parent.id,
        workflowBudgetTokens: 10,
      },
    },
  });
  const resumedOperation = await prepareProjectBriefOperation(
    prisma,
    resumed,
    () => encryptionKey,
    "",
    fetcher,
  );
  assert.ok(resumedOperation.assertBudget);
  assert.doesNotThrow(() => resumedOperation.assertBudget!(0));
  assert.throws(() => resumedOperation.assertBudget!(1), /Kolejne wywołanie/);
  const continuedOperation = await prepareProjectBriefOperation(
    prisma,
    {
      ...resumed,
      inputContext: {
        survey,
        sourceUpdatedAt: currentProject.updatedAt.toISOString(),
        documentMode: "basic",
        generationStage: "generate",
        approvedSpecificationId: specification.id,
        resumeAnalysisId: parent.id,
        workflowBudgetTokens: 15,
      },
    },
    () => encryptionKey,
    "",
    fetcher,
  );
  assert.doesNotThrow(() => continuedOperation.assertBudget!(5000));
  assert.throws(
    () => continuedOperation.assertBudget!(5001),
    /Kolejne wywołanie/,
  );
  assert.equal(externalCalls, 0);

  const walletBeforeRemoval = await prisma.tokenWallet.upsert({
    where: { userId },
    create: { userId, balanceMicros: 1_000_000 },
    update: {},
  });
  await prisma.$transaction(async (tx) => {
    await tx.projectBriefTokenPool.create({
      data: {
        id: specification.id,
        userId,
        projectId: project.id,
        approvedMicros: 3000,
        availableMicros: 3000,
      },
    });
    await tx.tokenWallet.update({
      where: { userId },
      data: { reservedMicros: { increment: 3000 } },
    });
  });
  const removed = await app.inject({
    method: "DELETE",
    url: endpoint,
    headers,
  });
  assert.equal(removed.statusCode, 204, removed.body);
  const walletAfterRemoval = await prisma.tokenWallet.findUniqueOrThrow({
    where: { userId },
  });
  assert.equal(
    walletAfterRemoval.reservedMicros,
    walletBeforeRemoval.reservedMicros,
  );
  assert.equal(
    walletAfterRemoval.balanceMicros,
    walletBeforeRemoval.balanceMicros,
  );
  assert.equal(
    (await app.inject({ method: "DELETE", url: endpoint, headers })).statusCode,
    404,
  );
  assert.equal(
    (await prisma.tokenWallet.findUniqueOrThrow({ where: { userId } }))
      .reservedMicros,
    walletAfterRemoval.reservedMicros,
  );
  assert.equal(
    (
      await app.inject({
        method: "GET",
        url: `${endpoint}/brief-survey`,
        headers,
      })
    ).statusCode,
    404,
  );
  assert.equal(
    await prisma.document.count({ where: { projectId: project.id } }),
    5,
    "Removing a draft must preserve its document history.",
  );
});
