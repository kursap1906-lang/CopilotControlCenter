import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import test from "node:test";
import Fastify from "fastify";
import sharp from "sharp";
import { z } from "zod";
import {
  analysisCostMicros,
  analysisModel,
  buildAnalysisRequest,
  countAnalysisInput,
  maximumInputTokens,
  generateAnalysis,
  parseAnalysisResult,
  parseAnalysisUsage,
  researchEmbeddingCostReserveMicros,
} from "./openai.ts";
import { TokenQuoteRequired, tokenQuoteResponse } from "./token-quotes.ts";
import { readProjectBriefBackgroundSettings } from "./project-brief-background-settings.ts";
import {
  applyProjectBriefEditorElements,
  generateProjectArtwork,
  projectBriefEditFingerprint,
  projectBriefAiResultSchema,
  projectBriefDraftResultSchema,
  projectBriefEditorElementSchema,
  projectBriefFingerprint,
  projectBriefModeLimits,
  ensureProjectBriefCoverArtwork,
  projectBriefPlanSchema,
  projectBriefQualityReportSchema,
  projectBriefResultSchema,
  withApprovedProjectBriefChapterName,
  appendProjectBriefArtworks,
  projectBriefAdditionalArtworksSchema,
  projectBriefSurveySchema,
  validateProjectBriefEditorElementEdits,
  projectBriefReferenceImagePrompts,
  projectArtworkCostMicros,
  renderProjectBriefPdf,
  assertProjectBriefAllowance,
  estimateProjectBriefTokens,
  estimateProjectBriefPlanTokens,
  reviewProjectBriefInBatches,
  projectBriefRepairFindings,
  coverProjectBriefVisualInventory,
  clarifySavedBuildingVariants,
  projectBriefVisualInventorySchema,
  projectBriefArtworkReviewBatchIndexes,
  projectBriefChapterRequest,
  projectBriefDetailedPlanSchema,
  expandProjectBriefImplementationChapters,
  alignProjectBriefVisuals,
  countProjectBriefVisualSections,
  countProjectBriefVisuals,
  projectBriefEditorResultSchema,
  projectBriefRenderOptionsFromResult,
  normalizeLegacyProjectBriefEditorResult,
  renderProjectBriefDocumentWithBlocks,
  renderProjectBriefProgressPreview,
  renderProjectBriefProgressPreviewWithBlocks,
  renderProjectBriefProgressDeveloperPreview,
  renderProjectBriefWithVisuals,
  projectBriefSurveySuggestionRequest,
  projectBriefSurveySuggestionSchema,
  projectBriefModulesRequest,
  projectBriefModulesSchema,
  reconcileProjectBriefTeamRecommendation,
} from "./project-brief.ts";
import { emptyProjectBriefLayout } from "./project-brief-edits.ts";
import { encryptSecret } from "../security/secrets.ts";
import { ApiError } from "../http/errors.ts";
import { registerAnalysisRoutes } from "./routes.ts";
import {
  projectBriefSpecificationRoute,
  projectBriefTriageRequest,
  projectBriefTriageSchema,
  typicalStageModels,
} from "./project-brief-routing.ts";
import {
  projectBriefVisualsSchema,
  type ProjectBriefVisuals,
} from "./project-brief-visual-schemas.ts";
import { PDFDocument } from "pdf-lib";
import {
  confirmedProjectBriefCost,
  projectBriefTiming,
} from "./project-brief-usage.ts";
import { regenerationCheckpointKeys } from "./project-brief-regeneration.ts";

test("module suggestions use a dedicated validated output and include the interface map", () => {
  const survey = {
    keyFeatures: [],
    uiMap: { screens: [
      { id: "start", buttons: [{ id: "next", label: "Profil", x: 0.5, y: 0.4 }] },
      { id: "profile", parentScreenId: "start", parentButtonId: "next" },
    ] },
  };
  const request = projectBriefModulesRequest({
    project: { name: "Projekt", description: "", brief: "" },
    prompt: "Zaproponuj moduły na podstawie mapy.",
    survey,
  });
  assert.equal(request.text.format.name, "project_brief_modules");
  assert.match(JSON.stringify(request.input), /parentButtonId/);
  assert.match(JSON.stringify(request.input), /next/);
  assert.match(request.instructions, /niezaufan/);
  assert.deepEqual(projectBriefModulesSchema.parse({ modules: [" Logowanie "] }), { modules: ["Logowanie"] });
  for (const invalid of [{ modules: [] }, { modules: ["  "] }, { modules: [123] }, { modules: ["x".repeat(501)] }, { modules: ["Moduł"], survey: {} }]) {
    assert.equal(projectBriefModulesSchema.safeParse(invalid).success, false);
  }
});

test("module suggestion mode rejects combinations with other suggestion modes", async () => {
  const app = Fastify();
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.code(error.statusCode).send({ code: error.code });
    return reply.code(500).send({ error: "Unexpected error" });
  });
  registerAnalysisRoutes(app, {
    prisma: {} as Parameters<typeof registerAnalysisRoutes>[1]["prisma"],
    enabled: () => true,
    authenticate: async () => "owner",
  });
  try {
    for (const extra of [
      { generateQuestions: true },
      { generateReferenceImages: true },
      { teamContext: { teams: [], bots: [] } },
    ]) {
      const response = await app.inject({
        method: "POST",
        url: "/api/workspace/projects/cmwsasgwy002r01mpxayodvlc/brief-survey/suggest",
        payload: { requestKey: "4e719a14-fe1e-49e1-9bd1-a3b443706d04", prompt: "Zaproponuj moduły", survey: {}, generateModules: true, ...extra },
      });
      assert.equal(response.statusCode, 400);
      assert.equal(response.json().code, "PROJECT_BRIEF_MODULES_INVALID");
    }
  } finally {
    await app.close();
  }
});

test("survey drafts persist the seventh step and reject later steps", async () => {
  let saved: unknown;
  const prisma = {
    $executeRaw: async (_query: TemplateStringsArray, value: string) => {
      saved = JSON.parse(value);
      return 1;
    },
  } as Parameters<typeof registerAnalysisRoutes>[1]["prisma"];
  const app = Fastify();
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.code(error.statusCode).send({ code: error.code });
    return reply.code(500).send({ error: "Unexpected error" });
  });
  registerAnalysisRoutes(app, { prisma, enabled: () => true, authenticate: async () => "owner" });
  try {
    const body = { mode: "basic", survey: {}, referenceImages: [], step: 6, questionnaireWorkflow: { path: "edit", scope: "whole" } };
    const url = "/api/workspace/projects/cmwsasgwy002r01mpxayodvlc/brief-survey";
    const ok = await app.inject({ method: "PUT", url, payload: body });
    assert.equal(ok.statusCode, 200);
    assert.deepEqual((saved as { step: number }).step, 6);
    const bad = await app.inject({ method: "PUT", url, payload: { ...body, step: 7 } });
    assert.equal(bad.statusCode, 400);
  } finally {
    await app.close();
  }
});

test("repair findings target named chapters while retaining ambiguous findings", () => {
  const findings = projectBriefRepairFindings([{
    affectedSectionIds: ["ch-plant", "ch-plant-extra", "ch-ui", "ch-other"],
    findings: [
      "Brak plonów w ch-plant.",
      "Konflikt między ch-plant oraz ch-ui.",
      "Konfiguracja wymaga doprecyzowania.",
    ],
  }]);
  assert.deepEqual([...findings.get("ch-plant")!], [
    "Brak plonów w ch-plant.",
    "Konflikt między ch-plant oraz ch-ui.",
    "Konfiguracja wymaga doprecyzowania.",
  ]);
  assert.deepEqual([...findings.get("ch-ui")!], [
    "Konflikt między ch-plant oraz ch-ui.",
    "Konfiguracja wymaga doprecyzowania.",
  ]);
  assert.deepEqual([...findings.get("ch-plant-extra")!], [
    "Brak plonów w ch-plant.",
    "Konflikt między ch-plant oraz ch-ui.",
    "Konfiguracja wymaga doprecyzowania.",
  ]);
  const fallback = projectBriefRepairFindings([{
    affectedSectionIds: ["ch-plant", "ch-other"],
    findings: ["Brak plonów w ch-plant."],
  }]);
  assert.deepEqual([...fallback.get("ch-other")!], ["Brak plonów w ch-plant."]);
});

test("oversized reviews split into checkpointable batches and disclose incomplete cross-batch verification", async () => {
  const calls: string[] = [];
  const result = await reviewProjectBriefInBatches([1, 2, 3, 4], async (batch, path) => {
    calls.push(path);
    if (batch.length > 1) throw new ApiError(413, "AI_INPUT_TOO_LARGE", "too large");
    return {
      status: "passed",
      findings: [`finding ${batch[0]}`],
      unresolvedRisks: [],
      affectedSectionIds: [`section-${batch[0]}`],
    };
  });
  assert.deepEqual(calls, ["", "0", "00", "01", "1", "10", "11"]);
  assert.equal(result.status, "needs_review");
  assert.equal(result.findings.length, 4);
  assert.equal(result.affectedSectionIds.length, 4);
  assert.equal(result.unresolvedRisks.length, 1);
  await assert.rejects(
    reviewProjectBriefInBatches([1], async () => { throw new ApiError(413, "AI_INPUT_TOO_LARGE", "too large"); }),
    (error: unknown) => error instanceof ApiError && error.code === "AI_INPUT_TOO_LARGE",
  );
  await assert.rejects(
    reviewProjectBriefInBatches([1, 2], async () => { throw new ApiError(409, "PROJECT_BRIEF_BUDGET_EXCEEDED", "budget"); }),
    (error: unknown) => error instanceof ApiError && error.code === "PROJECT_BRIEF_BUDGET_EXCEEDED",
  );
});

test("visual inventory covers every building variant, character and specified screen without inventing screens", () => {
  const sections = [{ id: "village", name: "Wioska" }, { id: "interface", name: "Interfejs" }];
  const inventory = projectBriefVisualInventorySchema.parse({
    sections: [
      { sectionId: "village", assets: [
        ...Array.from({ length: 10 }, (_, index) => ({
          kind: "building", name: `Budynek ${index + 1}`, description: "Budynek z planu.", variants: [],
        })),
        { kind: "character", name: "Bohater", description: "Postać z planu.", variants: [] },
      ] },
      { sectionId: "interface", assets: [
        { kind: "interface", name: "Menu gry", description: "Ekran menu.", variants: [] },
        { kind: "interface", name: "Ustawienia", description: "Ekran ustawień.", variants: [] },
      ] },
    ],
  });
  const prior = [{ kind: "environment" as const, title: "Okładka", description: "Świat", prompt: "Świat" }];
  const result = coverProjectBriefVisualInventory(prior, inventory, sections);
  assert.deepEqual(result[0], prior[0]);
  assert.equal(result.filter((art) => art.kind === "building").length, 30);
  assert.ok(result.filter((art) => art.kind === "building").every((art) => /przód, tył, lewy bok, prawy bok i izometria/u.test(art.prompt)));
  assert.equal(result.filter((art) => art.kind === "character").length, 1);
  assert.equal(result.filter((art) => art.kind === "interface").length, 2);
  assert.ok(result.every((art) => !/logowani/iu.test(art.title)));
  assert.deepEqual(coverProjectBriefVisualInventory(result, inventory, sections), result);
  assert.throws(() => coverProjectBriefVisualInventory(prior, { sections: inventory.sections.slice(0, 1) }, sections),
    (error: unknown) => error instanceof ApiError && error.code === "PROJECT_BRIEF_ARTWORK_INVENTORY_INVALID");
});

test("building artwork prompts distinguish each level even when the asset describes all levels", () => {
  const sections = [{ id: "buildings", name: "Budynki" }];
  const inventory = projectBriefVisualInventorySchema.parse({ sections: [{
    sectionId: "buildings",
    assets: [{
      kind: "building", name: "Szklarnia",
      description: "Szklarnia na trzech poziomach rozbudowy I, II i III.",
      variants: ["Poziom I", "Poziom II", "Poziom III"],
    }],
  }] });
  const artworks = coverProjectBriefVisualInventory([], inventory, sections);
  assert.equal(artworks.length, 3);
  for (const [index, artwork] of artworks.entries()) {
    const variant = inventory.sections[0]!.assets[0]!.variants[index]!;
    assert.match(artwork.prompt, new RegExp(`wyłącznie wariant „${variant}”`));
    assert.match(artwork.description, new RegExp(`wyłącznie wariant „${variant}”`));
    assert.match(artwork.prompt, /przód, tył, lewy bok, prawy bok i izometria/u);
  }
});

test("resuming an untouched legacy inventory clarifies building variants without changing custom artwork", () => {
  const sections = [{ id: "buildings", name: "Budynki" }];
  const inventory = projectBriefVisualInventorySchema.parse({ sections: [{
    sectionId: "buildings",
    assets: [{
      kind: "building", name: "Szklarnia",
      description: "Szklarnia na trzech poziomach I, II i III.",
      variants: ["Poziom I", "Poziom II", "Poziom III"],
    }],
  }] });
  const expected = coverProjectBriefVisualInventory([], inventory, sections);
  const legacy = expected.map((artwork, index) => ({
    ...artwork,
    description: artwork.description.replace(` Pokaż wyłącznie wariant „${inventory.sections[0]!.assets[0]!.variants[index]}” we wszystkich widokach; nie przedstawiaj innych poziomów ani wariantów.`, ""),
    prompt: artwork.prompt.replace(` Pokaż wyłącznie wariant „${inventory.sections[0]!.assets[0]!.variants[index]}” we wszystkich widokach; nie przedstawiaj innych poziomów ani wariantów.`, ""),
  }));
  legacy[1]!.prompt = "Samodzielnie zmieniony prompt.";
  const upgraded = clarifySavedBuildingVariants(legacy, inventory, sections);
  assert.deepEqual(upgraded[0], expected[0]);
  assert.deepEqual(upgraded[1], legacy[1]);
  assert.deepEqual(upgraded[2], expected[2]);
});

test("regeneration invalidates exactly one category and its provider replay, never original references", () => {
  const sections = [{ id: "login" }, { id: "village" }];
  const artworks = [
    { kind: "environment" },
    { kind: "interface" },
    { kind: "building" },
  ];
  assert.deepEqual(
    regenerationCheckpointKeys("illustrations", sections, artworks),
    ["artwork:0", "provider:artwork:0", "artwork:2", "provider:artwork:2"],
  );
  assert.deepEqual(
    regenerationCheckpointKeys("references", sections, artworks),
    [
      "visuals:login",
      "provider:visuals:login",
      "visuals:village",
      "provider:visuals:village",
      "artwork:1",
      "provider:artwork:1",
    ],
  );
  const descriptions = regenerationCheckpointKeys(
    "descriptions",
    sections,
    artworks,
  );
  assert.ok(
    descriptions.includes("chapter:login") &&
      descriptions.includes("provider:chapter:login"),
  );
  assert.ok(
    descriptions.includes("review:consistency") &&
      descriptions.includes("provider:recheck:technical"),
  );
  for (const keys of [
    descriptions,
    regenerationCheckpointKeys("references", sections, artworks),
    regenerationCheckpointKeys("illustrations", sections, artworks),
  ]) {
    assert.ok(
      !keys.some((key) =>
        /specification|artwork-plan|triage|visual-reference-context/.test(key),
      ),
    );
  }
  assert.ok(
    !descriptions.some(
      (key) => key.startsWith("artwork:") || key.startsWith("visuals:"),
    ),
  );
});

test("invalid AI team identifiers are omitted without blocking the project proposal", () => {
  const recommendation = {
    existingTeamId: "unavailable-team",
    proposedTeamName: "Zespół Archipelagu",
    proposedTeamDescription: "Zespół do budowy i utrzymania gry przeglądarkowej.",
    botIds: ["available-bot", "missing-bot", "available-bot"],
    rationale: "To jest propozycja dopasowana do projektu.",
  };

  const result = reconcileProjectBriefTeamRecommendation(recommendation, {
    teams: [{ id: "available-team" }],
    bots: [{ id: "available-bot" }],
  });

  assert.equal(result.recommendation.existingTeamId, null);
  assert.deepEqual(result.recommendation.botIds, []);
  assert.match(result.warning ?? "", /niedostępne identyfikatory/);
  assert.match(result.recommendation.rationale, /kroku Boty/);
});

test("approved chapter names override model-generated alternatives without changing chapter content", () => {
  const generated = {
    name: "Nazwa spoza planu",
    purpose: "Wyjaśnia działanie zatwierdzonego modułu w projekcie.",
    userExperience:
      "Użytkownik może przejść przez kompletny przepływ tego modułu.",
  };
  assert.deepEqual(
    withApprovedProjectBriefChapterName(generated, "Zatwierdzony rozdział"),
    {
      ...generated,
      name: "Zatwierdzony rozdział",
    },
  );
  assert.equal(
    withApprovedProjectBriefChapterName(
      { ...generated, name: "Zatwierdzony rozdział" },
      "Zatwierdzony rozdział",
    ).name,
    "Zatwierdzony rozdział",
  );
});

test("seven scope groups produce all 24 implementation chapters with valid expanded dependencies", () => {
  const groups = [
    [
      "Konta",
      "Rejestracja",
      "Logowanie i sesje",
      "Profil gracza",
      "Uprawnienia",
    ],
    ["Światy", "Tworzenie świata", "Wybór świata", "Dołączanie do świata"],
    ["Budowa", "Zakładanie osady", "Budowanie", "Rozbudowa", "Kolejki budowy"],
    ["Gospodarka", "Produkcja", "Magazynowanie", "Handel"],
    [
      "Wojsko",
      "Rekrutacja",
      "Przemieszczanie",
      "Wysyłanie rozkazów",
      "Stacjonowanie",
    ],
    ["Walka", "Oblężenie", "Rozstrzyganie bitwy", "Raporty bitew"],
    ["Mapa", "Widoczność", "Wyszukiwanie celu", "Nawigacja"],
  ];
  const detailed = projectBriefDetailedPlanSchema.parse({
    summary: "Duża gra strategiczna.",
    designSystem: "Czytelny interfejs.",
    assumptions: [],
    decisions: [],
    artworks: [],
    sections: groups.map(([name, ...chapters], groupIndex) => ({
      id: `group-${groupIndex}`,
      name,
      scope: `Obszar: ${name}`,
      dependencies: groupIndex === 1 ? ["group-0"] : [],
      implementationChapters: chapters.map((chapterName, chapterIndex) => ({
        id: `flow-${groupIndex}-${chapterIndex}`,
        name: chapterName,
        scope: `Reguły, dane, stany, ekrany, błędy i testy: ${chapterName}`,
        dependencies:
          groupIndex === 4 && chapterIndex === 2 ? ["flow-4-1"] : [],
      })),
    })),
  });
  const plan = expandProjectBriefImplementationChapters(detailed);
  assert.equal(detailed.sections.length, 7);
  assert.equal(plan.sections.length, 24);
  assert.deepEqual(
    plan.sections.map((chapter) => [chapter.name, chapter.scope]),
    detailed.sections.flatMap((group) =>
      group.implementationChapters.map((chapter) => [
        chapter.name,
        chapter.scope,
      ]),
    ),
  );
  assert.deepEqual(plan.sections[4]!.dependencies, [
    "flow-0-0",
    "flow-0-1",
    "flow-0-2",
    "flow-0-3",
  ]);
  assert.deepEqual(
    plan.sections.find((chapter) => chapter.id === "flow-4-2")!.dependencies,
    ["flow-4-1"],
  );
  assert.ok(
    plan.sections.every((chapter) => !("implementationChapters" in chapter)),
  );
  assert.equal(
    projectBriefDraftResultSchema.parse({
      projectBriefDraft: {
        version: 1,
        mode: "extended",
        specification: plan,
        citations: [],
        estimatedPages: { target: null, maximum: null },
      },
    }).projectBriefDraft.specification.sections.length,
    24,
  );
});

test("additional document plans reference actual chapters and survive detailed plan expansion", () => {
  const document = { suffix: "extra-scenariusz", title: "Scenariusz", purpose: "Fabuła i sceny horroru.", sectionIds: ["story"] };
  const base = {
    summary: "Horror single player.", designSystem: "Mroczny klimat.",
    assumptions: [], decisions: [], artworks: [],
    additionalDocuments: [document],
  };
  const chapter = { id: "story", name: "Sceny", scope: "Fabuła i zakończenia.", dependencies: [] };
  const plan = projectBriefPlanSchema.parse({ ...base, sections: [chapter] });
  assert.deepEqual(plan.additionalDocuments, [document]);
  assert.equal(projectBriefPlanSchema.safeParse({
    ...base, sections: [chapter], additionalDocuments: [{ ...document, sectionIds: ["missing"] }],
  }).success, false);
  assert.equal(projectBriefPlanSchema.safeParse({
    ...base, sections: [chapter], additionalDocuments: [document, document],
  }).success, false);
  assert.equal(projectBriefPlanSchema.safeParse({
    ...base, sections: [chapter], additionalDocuments: [{ ...document, suffix: "../scenariusz" }],
  }).success, false);
  const detailed = projectBriefDetailedPlanSchema.parse({
    ...base, sections: [{ id: "narrative", name: "Narracja", scope: "Fabuła.", dependencies: [], implementationChapters: [chapter] }],
  });
  assert.deepEqual(expandProjectBriefImplementationChapters(detailed).additionalDocuments, [document]);
  assert.equal(projectBriefDetailedPlanSchema.safeParse({
    ...base, sections: [{ id: "narrative", name: "Narracja", scope: "Fabuła.", dependencies: [], implementationChapters: [chapter] }],
    additionalDocuments: [{ ...document, sectionIds: ["narrative"] }],
  }).success, false);
});

test("detailed planning rejects collapsed groups and invalid implementation dependencies", () => {
  const group = {
    id: "accounts",
    name: "Konta",
    scope: "Obsługa kont.",
    dependencies: [],
  };
  const base = {
    summary: "Projekt.",
    designSystem: "Czytelny interfejs.",
    assumptions: [],
    decisions: [],
    artworks: [],
  };
  assert.equal(
    projectBriefDetailedPlanSchema.safeParse({ ...base, sections: [group] })
      .success,
    false,
  );
  const detailed = {
    ...base,
    sections: [
      {
        ...group,
        implementationChapters: [
          {
            id: "login",
            name: "Logowanie",
            scope: "Sesje i uwierzytelnianie.",
            dependencies: ["missing"],
          },
        ],
      },
    ],
  };
  assert.throws(
    () => expandProjectBriefImplementationChapters(detailed),
    z.ZodError,
  );
  assert.throws(
    () =>
      expandProjectBriefImplementationChapters({
        ...detailed,
        sections: [
          {
            ...group,
            implementationChapters: [
              {
                id: "accounts",
                name: "Logowanie",
                scope: "Sesje.",
                dependencies: [],
              },
            ],
          },
        ],
      }),
    z.ZodError,
  );
});

test("confirmed brief usage never counts held reservations or reused checkpoints twice", () => {
  assert.equal(
    confirmedProjectBriefCost(
      {
        estimatedCostMicros: 123000,
        result: { projectBriefProgress: { costMicros: 120000 } },
      },
      [110000, 120000],
    ),
    123000,
  );
  assert.equal(
    confirmedProjectBriefCost(
      {
        estimatedCostMicros: null,
        result: { projectBriefProgress: { costMicros: 120000 } },
      },
      [110000, 125000],
    ),
    125000,
  );
  assert.equal(
    confirmedProjectBriefCost({ estimatedCostMicros: 0, result: {} }, [125000]),
    125000,
  );
  assert.equal(
    confirmedProjectBriefCost({ estimatedCostMicros: null, result: null }, []),
    0,
  );
});

test("artwork coverage keeps every planned illustration without a numerical limit or changing paid indices", () => {
  const artworks = Array.from({ length: 51 }, (_, index) => ({
    kind: ["building", "character", "interface", "object", "environment"][
      index % 5
    ]!,
    title: `Asset ${index}`,
    description: `Opis zasobu ${index}`,
    prompt: `Widoki zasobu ${index}`,
  }));
  const mechanics = [
    "Panel logowania",
    "Mapa świata",
    "Wysyłanie rozkazów",
    "Główny ekran wioski",
  ].map((title) => ({
    kind: "interface",
    title,
    description: title,
    prompt: `Widok: ${title}`,
  }));
  const combined = appendProjectBriefArtworks(artworks, [
    ...mechanics,
    { ...mechanics[0]! },
  ]);
  assert.equal(combined.length, 55);
  assert.deepEqual(combined.slice(0, artworks.length), artworks);
  assert.deepEqual(combined.slice(artworks.length), mechanics);
  assert.deepEqual(
    appendProjectBriefArtworks(artworks, artworks.slice(0, 6)),
    artworks,
  );
  assert.deepEqual(appendProjectBriefArtworks(combined, mechanics), combined);
});

test("artwork reviews use small batches and keep the anchor image in every batch", () => {
  const batches = projectBriefArtworkReviewBatchIndexes(8, 2);
  assert.deepEqual(batches, [[2, 0, 1], [2, 3, 4], [2, 5, 6], [2, 7]]);
  assert.ok(batches.every((batch) => batch.length <= 3));
  assert.ok(batches.every((batch) => batch.includes(2)));
  assert.deepEqual(
    [...new Set(batches.flat().filter((index) => index !== 2))].sort(
      (left, right) => left - right,
    ),
    [0, 1, 3, 4, 5, 6, 7],
  );
  assert.deepEqual(projectBriefArtworkReviewBatchIndexes(3, 1), [[0, 1, 2]]);
});

test("legacy generator settings default to four concept art attempts", () => {
  assert.equal(
    readProjectBriefBackgroundSettings({
      automaticApproval: false,
      incrementTokens: 1000,
      resumeInterrupted: false,
      notifications: true,
    }).artworkRetryAttempts,
    4,
  );
});

test("a world map satisfies the cover artwork requirement and a missing environment is added automatically", () => {
  const map = { ...artworks()[0]!, title: "Izometryczna mapa krainy fantasy" };
  assert.deepEqual(ensureProjectBriefCoverArtwork([map]), [map]);

  const building = artworks()[2]!;
  const withCover = ensureProjectBriefCoverArtwork([building]);
  assert.equal(withCover.length, 2);
  assert.equal(withCover[0]?.kind, "environment");
  assert.equal(withCover[0]?.title, "Okładka / świat projektu");
  assert.equal(withCover[1], building);
});

test("generation time uses measured stages and never invents an estimate before results arrive", () => {
  assert.deepEqual(projectBriefTiming({}, "RUNNING"), {
    averageStageSeconds: null,
    estimatedRemainingSeconds: null,
  });
  const result = {
    projectBriefProgress: {
      totalSections: 4,
      completedSections: 2,
      totalVisuals: 4,
      completedVisuals: 1,
      totalArtworks: 2,
      completedArtworks: 0,
    },
    projectBriefEvents: [
      {
        phase: "stage_request_started",
        stage: "chapter",
        at: "2031-01-01T10:00:00Z",
      },
      {
        phase: "stage_response_saved",
        stage: "chapter:one",
        at: "2031-01-01T10:02:00Z",
      },
      {
        phase: "stage_request_started",
        stage: "visuals",
        at: "2031-01-01T10:02:00Z",
      },
      {
        phase: "stage_response_saved",
        stage: "visuals:one",
        at: "2031-01-01T10:03:00Z",
      },
    ],
  };
  assert.deepEqual(projectBriefTiming(result, "RUNNING"), {
    averageStageSeconds: 90,
    estimatedRemainingSeconds: 600,
  });
  assert.equal(
    projectBriefTiming(result, "PAUSED").estimatedRemainingSeconds,
    null,
  );
  assert.equal(
    projectBriefTiming(result, "COMPLETED").estimatedRemainingSeconds,
    0,
  );
});

test("the complexity assessor plans additional concept arts without a count cap", () => {
  const specification = {
    summary: "Projekt z wieloma mechanikami i modelami.",
    designSystem: "Spójna geometria, materiały i paleta.",
    sections: Array.from({ length: 4 }, (_, index) => ({
      id: `module-${index}`,
      name: `Moduł ${index}`,
      scope: "Mechaniki i zasoby modułu.",
      dependencies: [],
    })),
  };
  const existing = Array.from({ length: 60 }, (_, index) => ({
    ...artworks()[0]!,
    title: `Model ${index}`,
  }));
  const additional = Array.from({ length: 60 }, (_, index) => ({
    ...artworks()[0]!,
    title: `Mechanika ${index}`,
  }));
  const schema = projectBriefTriageSchema.extend({
    additionalArtworks: projectBriefAdditionalArtworksSchema,
  });
  assert.deepEqual(projectBriefAdditionalArtworksSchema.parse([]), []);
  assert.equal(appendProjectBriefArtworks(existing, []).length, 60);
  const request = projectBriefTriageRequest({
    projectName: "Projekt",
    projectTypeLabel: "Aplikacja",
    platformNames: ["browser"],
    survey: projectBriefSurveySchema.parse(survey),
    plan: specification,
    artworkAssessment: {
      artworks: existing,
      schema: z.toJSONSchema(schema) as Record<string, unknown>,
    },
  });
  const content = request.input[0]!.content[0]!;
  assert.equal(content.type, "input_text");
  if (content.type !== "input_text")
    throw new Error("Expected the complete artwork assessment input.");
  assert.deepEqual(JSON.parse(content.text).artworks, existing);
  assert.match(request.instructions, /NIE MA stałego limitu/);
  assert.match(request.instructions, /KAŻDY concept art modelu\/zasobu 3D/);
  assert.match(request.instructions, /Każdy udokumentowany budynek musi otrzymać co najmniej 3 odrębne warianty\/etapy wyglądu/);
  assert.match(request.instructions, /Każdy odrębny ekran, zakładka, modal i stan interfejsu otrzymuje osobny brief UI/);
  const response = schema.parse({
    skin: "clean",
    devices: ["browser"],
    chapters: specification.sections.map((section) => ({
      id: section.id,
      complexity: 3,
      tableHints: [],
      visualCounts: { diagrams: 0, mockups: 1, charts: 0, tables: 0 },
    })),
    additionalArtworks: additional,
  });
  assert.equal(
    appendProjectBriefArtworks(existing, response.additionalArtworks).length,
    120,
  );
});

test("image HTTP 500 is a provider server failure, not a content rejection", async () => {
  await assert.rejects(
    generateProjectArtwork({
      key: "synthetic",
      prompt: "A project cover",
      count: 1,
      fetcher: async () =>
        Response.json({ error: { code: "server_error" } }, { status: 500 }),
    }),
    (error: unknown) =>
      error instanceof Error &&
      "code" in error &&
      error.code === "OPENAI_IMAGE_SERVER_ERROR" &&
      /To nie jest odrzucenie treści/.test(error.message),
  );
});

const survey = {
  projectType: "computer_game",
  customProjectType: "",
  platforms: ["web", "windows"],
  customPlatforms: "",
  audience: "Gracze szukający krótkich gier logicznych.",
  objective:
    "Pozwolić graczom rozwiązywać logiczne poziomy i zapisywać postęp.",
  shortDescription:
    "Gra logiczna z kampanią poziomów, zapisem postępów i tablicą wyników.",
  keyFeatures: ["Kampania poziomów", "Zapisywanie postępów"],
  designDirection: "",
  applicationType: null,
  languages: ["polish"],
  monetization: "free",
  customMonetization: "",
  integrations: "",
  security: "",
  accessibility: "",
  performance: "",
  technologyPreferences: "",
  successMetrics: "",
  constraints: "",
  targetDate: "",
  budget: "",
};

test("UI map preserves navigation and rejects dangling or cyclic connections", () => {
  const imageId = "cltestfile0000000000000001";
  const childImageId = "cltestfile0000000000000002";
  const uiMap = {
    coordinateSpace: "normalized-360x220-contain",
    screens: [
      { id: "root", parentScreenId: null, parentButtonId: null, title: "Start", imageId, filename: "start.png", buttons: [{ id: "open", label: "Otwórz", x: 0.3, y: 0.6 }] },
      { id: "child", parentScreenId: "root", parentButtonId: "open", title: "Ekran", imageId: childImageId, filename: "child.png", buttons: [] },
    ],
  };
  const input = { ...survey, referenceImageIds: [imageId, childImageId], uiMap };
  assert.deepEqual(projectBriefSurveySchema.parse(input).uiMap, uiMap);
  for (const [bounds, valid] of [
    [{ width: 0.2, height: 0.1 }, true],
    [{ width: 0.2 }, false],
    [{ width: 0.8, height: 0.1 }, false],
    [{ width: 0.2, height: 0 }, false],
  ] as const) {
    const root = { ...uiMap.screens[0], buttons: [{ ...uiMap.screens[0]!.buttons[0], ...bounds }] };
    const withBounds = { ...input, uiMap: { ...uiMap, screens: [root, uiMap.screens[1]] } };
    assert.equal(projectBriefSurveySchema.safeParse(withBounds).success, valid);
    if (valid) assert.deepEqual(projectBriefSurveySchema.parse(withBounds).uiMap, withBounds.uiMap);
  }
  assert.equal(projectBriefSurveySchema.safeParse({
    ...input, uiMap: { ...uiMap, screens: [uiMap.screens[0], { ...uiMap.screens[1], parentButtonId: "missing" }] },
  }).success, false);
  assert.equal(projectBriefSurveySchema.safeParse({
    ...input, referenceImageIds: [imageId],
  }).success, false);
  assert.equal(projectBriefSurveySchema.safeParse({
    ...input, uiMap: { ...uiMap, screens: [
      uiMap.screens[0],
      { ...uiMap.screens[1], parentScreenId: "child", buttons: [{ id: "open", label: "Pętla", x: 0.5, y: 0.5 }] },
    ] },
  }).success, false);
});

test("documentation estimate is local, repeatable and grows with scope and survey size", () => {
  const parsed = projectBriefSurveySchema.parse(survey);
  const basic = estimateProjectBriefTokens(parsed, "basic");
  const extended = estimateProjectBriefTokens(parsed, "extended");
  const complete = estimateProjectBriefTokens(parsed, "complete");
  assert.equal(basic.method, "local_conservative");
  assert.deepEqual(basic, estimateProjectBriefTokens(parsed, "basic"));
  assert.equal(
    basic.estimatedTokens,
    basic.specificationTokens + basic.generationTokens,
  );
  assert.ok(basic.estimatedTokens > 0);
  assert.ok(extended.estimatedTokens > basic.estimatedTokens);
  assert.ok(complete.estimatedTokens > extended.estimatedTokens);
  assert.ok(
    estimateProjectBriefTokens(
      {
        ...parsed,
        shortDescription: "Opis ".repeat(1000),
      },
      "basic",
    ).estimatedTokens > basic.estimatedTokens,
  );
});

test("post-analysis estimate prices the actual plan instead of trusting an AI currency guess", () => {
  const plan = projectBriefPlanSchema.parse({
    summary: "Project plan.",
    designSystem: "Consistent visual design.",
    sections: Array.from({ length: 8 }, (_, index) => ({
      id: `module-${index}`,
      name: `Module ${index}`,
      scope: "Inputs, operations and results.",
      dependencies: [],
    })),
    assumptions: [],
    decisions: [],
    artworks: artworks(),
  });
  const options = {
    projectName: "Estimate test",
    survey: projectBriefSurveySchema.parse(survey),
    mode: "complete" as const,
    plan,
  };
  const tokens = estimateProjectBriefPlanTokens(options);
  assert.equal(estimateProjectBriefPlanTokens(options), tokens);
  assert.ok(
    tokens > plan.artworks.length * 100,
    "Text, reviews, repairs and visuals must be priced too.",
  );
  assert.ok(
    tokens < 8800,
    `An eight-module estimate must not reproduce the 88000-token currency mistake: ${tokens}`,
  );
  assert.ok(
    estimateProjectBriefPlanTokens({
      ...options,
      plan: {
        ...plan,
        sections: [
          ...plan.sections,
          {
            id: "extra",
            name: "Extra",
            scope: "Independent workflow.",
            dependencies: [],
          },
        ],
      },
    }) > tokens,
  );
  const withScenario = {
    ...plan,
    sections: [...plan.sections, {
      id: "story", name: "Sceny", scope: "Fabuła, sceny i zakończenia.", dependencies: [],
    }],
    additionalDocuments: [{
      suffix: "extra-scenariusz", title: "Scenariusz",
      purpose: "Kompletny przebieg fabuły.", sectionIds: ["story"],
    }],
  };
  assert.ok(estimateProjectBriefPlanTokens({ ...options, plan: withScenario }) > tokens);
  const request = projectBriefChapterRequest({
    ...options, plan: withScenario, index: 8, priorChapters: [],
  });
  assert.match(request.instructions, /osobnego PDF-a „Scenariusz”/);
});

test("post-analysis estimate handles reviews larger than one model context", () => {
  const plan = projectBriefPlanSchema.parse({
    summary: "Project plan.",
    designSystem: "Consistent visual design.",
    sections: Array.from({ length: 30 }, (_, index) => ({
      id: `module-${index}`,
      name: `Module ${index}`,
      scope: "Detailed behavior and acceptance criteria. ".repeat(20),
      dependencies: [],
    })),
    assumptions: [],
    decisions: [],
    artworks: artworks(),
  });
  const options = {
    projectName: "Large estimate",
    survey: projectBriefSurveySchema.parse(survey),
    mode: "complete" as const,
    plan,
  };
  const estimate = estimateProjectBriefPlanTokens(options);
  assert.ok(Number.isSafeInteger(estimate) && estimate > 0);
  assert.ok(
    estimate > estimateProjectBriefPlanTokens({
      ...options,
      plan: { ...plan, sections: plan.sections.slice(0, 15) },
    }),
  );
});

test("extended and complete chapter requests retain execution detail and allow longer output", () => {
  const plan = projectBriefPlanSchema.parse({
    summary: "Project plan.",
    designSystem: "Consistent design.",
    sections: [
      {
        id: "core",
        name: "Core",
        scope: "Building, production and queues.",
        dependencies: [],
      },
    ],
    assumptions: [],
    decisions: [],
    artworks: [],
  });
  const requestFor = (mode: "basic" | "extended" | "complete") =>
    projectBriefChapterRequest({
      projectName: "Detailed test",
      survey: projectBriefSurveySchema.parse(survey),
      mode,
      plan,
      index: 0,
      priorChapters: [],
    });
  const basic = requestFor("basic");
  const extended = requestFor("extended");
  const complete = requestFor("complete");
  assert.ok(extended.outputTokenLimit! > basic.outputTokenLimit!);
  assert.ok(complete.outputTokenLimit! > extended.outputTokenLimit!);
  for (const request of [extended, complete]) {
    assert.match(
      request.instructions,
      /Każdy punkt zatwierdzonego scope rozpisz osobno/,
    );
    assert.match(request.instructions, /formuły oraz przykład obliczenia/);
    assert.deepEqual(request.reasoning, { effort: "medium" });
    const input = request.input[0]!.content[0]!;
    assert.equal(input.type, "input_text");
    if (input.type === "input_text")
      assert.deepEqual(JSON.parse(input.text).module, plan.sections[0]);
  }
});

test("workflow token approval stops before overspending and includes all prior attempts", () => {
  assert.doesNotThrow(() => assertProjectBriefAllowance(10, 6000, 4000));
  assert.throws(
    () => assertProjectBriefAllowance(10, 6000, 4001),
    (error: unknown) =>
      error instanceof Error &&
      "code" in error &&
      error.code === "PROJECT_BRIEF_CONTINUATION_REQUIRED",
  );
  assert.throws(() => assertProjectBriefAllowance(10, 11000, 0));
  assert.doesNotThrow(() => assertProjectBriefAllowance(15, 6000, 4001));
  assert.doesNotThrow(() =>
    assertProjectBriefAllowance(undefined, 11000, 100000),
  );
});

test("questionnaires with many reference images are estimated across requests, not as one context", () => {
  const parsed = projectBriefSurveySchema.parse({
    ...survey,
    shortDescription: "Opis gry i jej systemów. ".repeat(250),
    keyFeatures: Array.from({ length: 20 }, () =>
      "Szczegółowe wymagania systemu gry. ".repeat(80),
    ),
    referenceImageIds: Array.from(
      { length: 20 },
      (_, index) => `c${String(index + 1).padStart(24, "0")}`,
    ),
  });
  assert.equal(parsed.referenceImageIds.length, 20);
  const surveyTokens = Math.ceil(
    Buffer.byteLength(JSON.stringify(parsed), "utf8") / 2,
  );
  const referenceTokens = parsed.referenceImageIds.length * 8000;
  for (const mode of ["basic", "extended", "complete"] as const) {
    const { estimatedSectionCount, outputTokens } =
      projectBriefModeLimits[mode];
    const calls = estimatedSectionCount + 4;
    assert.ok(calls * (6000 + surveyTokens) + 24000 > maximumInputTokens);
    assert.ok(6000 + surveyTokens + 24000 < maximumInputTokens);
    const estimate = estimateProjectBriefTokens(parsed, mode);
    const typical = typicalStageModels();
    const expectedSpecificationCost =
      analysisCostMicros(
        6000 + surveyTokens + referenceTokens,
        outputTokens,
        0,
        projectBriefSpecificationRoute(parsed, mode).model,
        20,
      ) + researchEmbeddingCostReserveMicros;
    const estimatedArtworkCount = Math.max(
      1,
      parsed.keyFeatures.length +
        Object.keys(parsed.specialistDetails).length +
        1,
    );
    let expectedGenerationCost =
      researchEmbeddingCostReserveMicros + estimatedArtworkCount * 100_000;
    for (let index = 0; index < calls; index++) {
      expectedGenerationCost += analysisCostMicros(
        6000 + surveyTokens + (index === 0 ? referenceTokens : 0),
        Math.floor(outputTokens / calls) +
          (index < outputTokens % calls ? 1 : 0),
        0,
        index < estimatedSectionCount ? typical.chapter : typical.review,
      );
    }
    const artworkReviewBatchSizes = projectBriefArtworkReviewBatchIndexes(
      estimatedArtworkCount,
      0,
    ).map((batch) => batch.length);
    for (const batchSize of artworkReviewBatchSizes) {
      expectedGenerationCost += analysisCostMicros(
        2000 + batchSize * 1400 + estimatedSectionCount * 450,
        1200,
        0,
        typical.review,
      );
    }
    expectedGenerationCost += analysisCostMicros(
      3000 + Math.min(surveyTokens, 3000),
      400 + 70 * estimatedSectionCount,
      0,
      typical.triage,
    );
    expectedGenerationCost +=
      estimatedSectionCount *
      analysisCostMicros(
        11000 + Math.min(surveyTokens, 1500),
        7000,
        0,
        typical.visuals,
      );
    assert.equal(
      estimate.generationTokens,
      Math.ceil(expectedGenerationCost / 1000),
    );
    assert.equal(
      estimate.specificationTokens,
      Math.ceil(expectedSpecificationCost / 1000),
    );
    assert.equal(
      estimate.estimatedTokens,
      estimate.specificationTokens + estimate.generationTokens,
    );
    assert.ok(Number.isSafeInteger(estimate.estimatedTokens));
  }
  assert.throws(
    () => analysisCostMicros(maximumInputTokens + 1, 0),
    { code: "OPENAI_USAGE_INVALID" },
    "Individual request limits must remain enforced.",
  );
});

test("questionnaires larger than one context get an actionable size error rather than a provider usage error", () => {
  const parsed = projectBriefSurveySchema.parse({
    ...survey,
    keyFeatures: Array.from({ length: 300 }, () => "x".repeat(4000)),
  });
  assert.throws(() => estimateProjectBriefTokens(parsed, "extended"), {
    code: "AI_INPUT_TOO_LARGE",
  });
});

function section(name: string) {
  return {
    name,
    purpose: "Opis celu systemu oraz jego odpowiedzialności w projekcie.",
    userExperience:
      "Użytkownik rozpoczyna działanie w widoku głównym i otrzymuje czytelny wynik bez zbędnych kroków.",
    interfaceDescription:
      "Widok ma wyraźny nagłówek, główną akcję, stany ładowania i błędu oraz układ dostosowany do szerokości ekranu.",
    components: [
      {
        name: "Interfejs",
        description:
          "Obsługuje działania użytkownika i prezentuje stan aplikacji.",
      },
      {
        name: "Usługa",
        description: "Wykonuje walidację, reguły biznesowe i zapis danych.",
      },
    ],
    steps: [
      {
        title: "Przygotuj widok",
        details: "Zaprojektuj dostępny widok i obsłuż jego podstawowe stany.",
      },
      {
        title: "Dodaj reguły",
        details: "Wprowadź walidację danych oraz zachowanie błędów i ponowień.",
      },
      {
        title: "Zapisz wynik",
        details:
          "Zapisz wynik w trwałym magazynie i potwierdź go użytkownikowi.",
      },
    ],
    risks: ["Niespójne dane mogą utrudnić odtworzenie postępu użytkownika."],
    tests: [
      "Sprawdź poprawny zapis i odczyt danych po ponownym otwarciu widoku.",
      "Sprawdź obsługę błędu sieci i bezpieczne ponowienie zapisu.",
    ],
  };
}

function artworks() {
  return [
    {
      kind: "environment" as const,
      title: "Okładka / świat projektu",
      description:
        "Szeroka panorama ustanawia klimat i wspólny język wizualny całej gry.",
      prompt:
        "A wide establishing view of the game world, a coherent environment concept for a cover.",
    },
    {
      kind: "character" as const,
      title: "Postać gracza",
      description:
        "Sylwetka bohatera z czytelnym strojem, kolorystyką i charakterystycznymi detalami.",
      prompt:
        "A stylized game character concept with readable silhouette and a limited color palette, no text.",
    },
    {
      kind: "building" as const,
      title: "Budynek świata gry",
      description:
        "Budynek pokazuje materiały, bryłę, oświetlenie i relację z otoczeniem.",
      prompt:
        "A detailed game architecture concept of a small stone building in an atmospheric landscape, no text.",
    },
    {
      kind: "interface" as const,
      title: "Ekran rozgrywki",
      description:
        "Przykładowy ekran pokazuje hierarchię informacji i rozmieszczenie elementów rozgrywki.",
      prompt:
        "A polished game UI concept screen with clear visual hierarchy and no readable words or logos.",
    },
  ];
}

const onePixelPng = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/pWQAAAAASUVORK5CYII=",
  "base64",
);
const pdfTextExtractionAvailable =
  spawnSync("pdftotext", ["-v"], { encoding: "utf8" }).status === 0;

function assertPdfPagesHaveBodyText(pdf: Buffer): void {
  const result = spawnSync("pdftotext", ["-layout", "-", "-"], {
    input: pdf,
    encoding: "utf8",
    maxBuffer: 10 * 1024 * 1024,
  });
  assert.ifError(result.error);
  assert.equal(result.status, 0, result.stderr);

  const pages = result.stdout
    .split("\f")
    .filter((page) => page.trim().length > 0);
  assert.ok(pages.length > 0, "PDF text extraction did not return any pages.");
  pages.forEach((page, index) => {
    const body = page
      .replace(/Copilot Control Center\s*[·.]?\s*\d+\s*\/\s*\d+/gu, "")
      .trim();
    assert.ok(
      body.length > 0,
      `PDF page ${index + 1} contains only its footer.`,
    );
  });
}

test("project brief survey validates required and conditional questionnaire answers", () => {
  assert.equal(projectBriefSurveySchema.safeParse(survey).success, true);
  const prompt = "Dziesięć budynków, każdy z trzema poziomami.";
  assert.equal(projectBriefSurveySchema.parse({ ...survey, sourcePrompt: prompt }).sourcePrompt, prompt);
  assert.equal(projectBriefSurveySchema.safeParse({ ...survey, sourcePrompt: "x".repeat(6001) }).success, false);
  assert.deepEqual(
    projectBriefSurveySchema.parse(survey).specialistDetails,
    {},
  );
  assert.deepEqual(
    projectBriefSurveySchema.parse(survey).referenceImageIds,
    [],
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      specialistDetails: {
        genre: "Gra logiczna dla graczy casualowych.",
        coreMechanics: "Układanie elementów i rozwiązywanie zagadek.",
        worldAndStory: "Fabuła lekkiej podróży przez fantastyczny świat.",
      },
    }).success,
    true,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      specialistDetails: { checkoutAndPayments: "Płatności kartą." },
    }).success,
    false,
  );
});

test("one-prompt survey proposal excludes reference image identifiers and flags assumptions", () => {
  const prompt =
    "Oryginalna gra przeglądarkowa z rozwojem osad i współpracą graczy.";
  const request = projectBriefSurveySuggestionRequest({
    prompt,
    survey: { ...survey, referenceImageIds: ["private-reference-file-id"] },
    teamContext: {
      teams: [
        {
          id: "team-1",
          name: "Zespół gry",
          description: "Zespół do gier strategicznych.",
        },
      ],
      bots: [
        {
          id: "bot-1",
          name: "Architekt",
          description: "Projektuje systemy gry.",
          role: "architekt",
        },
      ],
    },
  });
  assert.equal(request.text.format.name, "project_brief_survey_suggestion");
  assert.match(JSON.stringify(request.input), /Oryginalna gra przeglądarkowa/);
  assert.doesNotMatch(
    JSON.stringify(request.input),
    /private-reference-file-id|referenceImageIds/,
  );
  assert.match(request.instructions, /wymagające potwierdzenia/);
  assert.match(request.instructions, /Nie kopiuj jej nazw, tekstów, grafik/);
  assert.match(
    request.instructions,
    /computer_game dla każdej gry, także przeglądarkowej/u,
  );
  assert.match(
    request.instructions,
    /computer_game: genre, coreMechanics, worldAndStory, progression, gameModes, visualAssets/u,
  );
  assert.match(request.instructions, /SCHEDULE_ASSESSMENT/);
  assert.match(JSON.stringify(request.input), /Zespół gry|bot-1/);
  assert.match(request.instructions, /botIds mogą zawierać wyłącznie id/);
  assert.equal(
    projectBriefSurveySuggestionSchema.safeParse({
      project: {
        name: "Strategia Archipelagu",
        description: "Oryginalna gra strategiczna w przeglądarce.",
        brief:
          "Opis gry i jej systemów, zakresu MVP, odbiorców, wymagań oraz decyzji do potwierdzenia. ".repeat(
            2,
          ),
      },
      survey,
      assumptions: ["Rekomendowany stos wymaga potwierdzenia."],
      openQuestions: ["Czy serwer ma działać w czasie rzeczywistym?"],
      scheduleAssessment: {
        feasible: false,
        complexity: "high",
        rationale:
          "Zakres projektu wymaga kilku etapów implementacji i testów.",
        suggestedDate: "2027-06-30",
      },
      teamRecommendation: {
        existingTeamId: "team-1",
        proposedTeamName: "Zespół strategiczny",
        proposedTeamDescription:
          "Zespół botów do projektowania gry strategicznej.",
        botIds: ["bot-1"],
        rationale: "Dostępny zespół i architekt pasują do zakresu projektu.",
      },
    }).success,
    true,
  );
  assert.equal(
    projectBriefSurveySuggestionSchema.safeParse({
      project: {
        name: "Strategia Archipelagu",
        description: "Oryginalna gra strategiczna w przeglądarce.",
        brief:
          "Opis gry i jej systemów, zakresu MVP, odbiorców, wymagań oraz decyzji do potwierdzenia. ".repeat(
            2,
          ),
      },
      survey: { ...survey, referenceImageIds: [] },
      assumptions: [],
      openQuestions: [],
    }).success,
    false,
  );
  const withReferences = projectBriefSurveySuggestionRequest({
    prompt: "[SCHEDULE_ASSESSMENT] Zakres: extended. Termin: 2027-06-30.",
    survey,
    generateReferenceImages: true,
  });
  assert.equal(withReferences.imageGenerationCalls, 12);
});

test("project brief plans and persisted drafts accept every planned artwork beyond three", () => {
  const plan = {
    summary:
      "Plan projektu uwzględnia wszystkie wymagane obszary, zasady spójności i komplet artefaktów.",
    designSystem:
      "Spójny styl, epoka, paleta barw, materiały i oświetlenie łączą okładkę z pozostałymi ilustracjami.",
    sections: Array.from({ length: 4 }, (_, index) => ({
      id: `module-${index}`,
      name: `Moduł ${index}`,
      scope: "Szczegółowy zakres modułu i jego odpowiedzialności.",
      dependencies: [],
    })),
    assumptions: [],
    decisions: [],
    artworks: artworks(),
  };
  assert.equal(
    projectBriefResultSchema.safeParse({
      summary: plan.summary,
      designSystem: plan.designSystem,
      sections: Array.from({ length: 4 }, () => section("Moduł")),
      artworks: plan.artworks,
    }).success,
    true,
  );
  const draft = projectBriefDraftResultSchema.parse({
    projectBriefDraft: {
      version: 1,
      mode: "basic",
      specification: plan,
      totalArtworks: plan.artworks.length,
      citations: [
        { title: "Source one", url: "https://example.test/one" },
        { title: "Source two", url: "https://example.test/two" },
      ],
      estimatedPages: { target: 12, maximum: 200 },
    },
  });
  assert.equal(draft.projectBriefDraft.totalArtworks, 4);
  const completeDraft = projectBriefDraftResultSchema.parse({
    projectBriefDraft: {
      ...draft.projectBriefDraft,
      mode: "complete",
      estimatedPages: { target: null, maximum: null },
    },
  });
  assert.equal(
    completeDraft.projectBriefDraft.specification.sections.length,
    4,
    "Complete mode must not reject a valid plan because it has fewer than 24 modules.",
  );
  const noCitationDraft = projectBriefDraftResultSchema.parse({
    projectBriefDraft: { ...completeDraft.projectBriefDraft, citations: [] },
  });
  assert.deepEqual(noCitationDraft.projectBriefDraft.citations, []);
  const manyCitations = Array.from({ length: 31 }, (_, index) => ({
    title: `Źródło ${index + 1}`,
    url: `https://example.test/source-${index + 1}`,
  }));
  const manyCitationDraft = projectBriefDraftResultSchema.parse({
    projectBriefDraft: {
      ...completeDraft.projectBriefDraft,
      citations: manyCitations,
    },
  });
  assert.equal(manyCitationDraft.projectBriefDraft.citations.length, 31);
  const manyArtworks = Array.from({ length: 120 }, (_, index) => ({
    ...plan.artworks[index % plan.artworks.length]!,
    title: `Zasób ${index + 1}`,
  }));
  const largeDraft = projectBriefDraftResultSchema.parse({
    projectBriefDraft: {
      ...draft.projectBriefDraft,
      totalArtworks: manyArtworks.length,
      specification: { ...plan, artworks: manyArtworks },
    },
  });
  assert.equal(
    largeDraft.projectBriefDraft.specification.artworks.length,
    120,
    "No arbitrary 96-asset ceiling may truncate or reject the inventory.",
  );
  assert.equal(
    projectBriefResultSchema.parse({
      summary: plan.summary,
      designSystem: plan.designSystem,
      sections: Array.from({ length: 4 }, () => section("Moduł")),
      artworks: manyArtworks,
    }).artworks.length,
    120,
  );
  const manyDetails = {
    ...section("Moduł"),
    components: Array.from({ length: 12 }, (_, index) => ({
      name: `Komponent ${index}`,
      description: "Szczegółowy opis odpowiedzialności komponentu.",
    })),
    steps: Array.from({ length: 10 }, (_, index) => ({
      title: `Etap ${index}`,
      details: "Szczegółowy opis reguł i rezultatów etapu.",
    })),
    risks: Array.from(
      { length: 7 },
      (_, index) => `Ryzyko ${index}: szczegółowy opis i sposób ograniczenia.`,
    ),
    tests: Array.from(
      { length: 10 },
      (_, index) =>
        `Test ${index}: szczegółowy scenariusz i oczekiwany rezultat.`,
    ),
  };
  const detailedResult = projectBriefResultSchema.parse({
    summary: plan.summary,
    designSystem: plan.designSystem,
    sections: Array.from({ length: 4 }, (_, index) => ({
      ...manyDetails,
      name: `Moduł ${index}`,
    })),
    artworks: manyArtworks,
  });
  assert.equal(detailedResult.sections[0]!.components.length, 12);
  assert.equal(detailedResult.sections[0]!.steps.length, 10);
  assert.equal(detailedResult.sections[0]!.risks.length, 7);
  assert.equal(detailedResult.sections[0]!.tests.length, 10);
  const detailedPlan = projectBriefPlanSchema.parse({
    ...plan,
    assumptions: Array.from(
      { length: 40 },
      (_, index) => `Założenie ${index} wymaga osobnego sprawdzenia.`,
    ),
    decisions: Array.from({ length: 40 }, (_, index) => ({
      decision: `Decyzja ${index} dotyczy osobnego wymagania projektu.`,
      rationale: `Uzasadnienie ${index} zachowuje zgodność z ankietą i planem.`,
      source: "ai",
    })),
  });
  assert.equal(detailedPlan.assumptions.length, 40);
  assert.equal(detailedPlan.decisions.length, 40);
  const legacyPlan = { ...plan, artworks: plan.artworks.slice(1) };
  const legacyDraft = projectBriefDraftResultSchema.parse({
    projectBriefDraft: {
      version: 1,
      mode: "basic",
      specification: legacyPlan,
      citations: [
        { title: "Source one", url: "https://example.test/one" },
        { title: "Source two", url: "https://example.test/two" },
      ],
      estimatedPages: { target: 12, maximum: 200 },
    },
  });
  assert.equal(legacyDraft.projectBriefDraft.totalArtworks, undefined);
  assert.equal(legacyDraft.projectBriefDraft.specification.artworks.length, 3);
});

test("a brief can use its actual scope without arbitrary section or per-section count minimums", () => {
  const plan = projectBriefPlanSchema.parse({
    summary: "S",
    designSystem: "D",
    sections: [
      {
        id: "core",
        name: "R",
        scope: "S",
        dependencies: [],
      },
    ],
    assumptions: [],
    decisions: [],
    artworks: [],
  });
  assert.equal(plan.sections.length, 1);
  assert.equal(
    ensureProjectBriefCoverArtwork(plan.artworks)[0]?.kind,
    "environment",
  );

  const baseSection = section("Rdzeń");
  const minimalSection = {
    ...baseSection,
    name: "R",
    purpose: "P",
    userExperience: "U",
    interfaceDescription: "I",
    components: baseSection.components.slice(0, 1),
    steps: baseSection.steps.slice(0, 1),
    tests: baseSection.tests.slice(0, 1),
    risks: ["R"],
  };
  minimalSection.components[0] = { name: "C", description: "D" };
  minimalSection.steps[0] = { title: "S", details: "D" };
  assert.equal(
    projectBriefResultSchema.parse({
      summary: "S",
      designSystem: "D",
      sections: [minimalSection],
      artworks: [
        { kind: "environment", title: "A", description: "D", prompt: "P" },
      ],
    }).sections.length,
    1,
  );
});

test("live progress preview renders every completed chapter checkpoint", async () => {
  const plan = {
    summary:
      "Plan projektu obejmuje wszystkie kluczowe moduły oraz zatwierdzone kierunki rozwoju.",
    designSystem:
      "Spójny styl interfejsu i dokumentacji używa czytelnej typografii, kontrastu i stałej palety.",
    sections: Array.from({ length: 9 }, (_, index) => ({
      id: `module-${index}`,
      name: `Moduł ${index + 1}`,
      scope: "Szczegółowy zakres modułu i jego odpowiedzialności.",
      dependencies: [],
    })),
    assumptions: [],
    decisions: [],
    artworks: artworks(),
  };
  const encryptionKey = Buffer.alloc(32, 1).toString("base64url");
  const checkpoints = [
    {
      checkpointKey: "specification",
      result: { plan, citations: [] },
      updatedAt: new Date(),
    },
    ...plan.sections.map((outline, index) => ({
      checkpointKey: `chapter:${outline.id}`,
      result: section(`Rozdział ${index + 1}`),
      updatedAt: new Date(),
    })),
    {
      checkpointKey: `artwork:0`,
      result: {
        encrypted: encryptSecret(onePixelPng.toString("base64"), encryptionKey),
      },
      updatedAt: new Date(),
    },
    {
      checkpointKey: `visuals:${plan.sections[0]!.id}`,
      result: visualFixture("preview"),
      updatedAt: new Date(),
    },
  ];
  let visibleCheckpoints = checkpoints.slice(0, 2);
  const db = {
    project: {
      findFirst: async () => ({ name: "Progress test", repository: null }),
    },
    projectBriefCheckpoint: { findMany: async () => visibleCheckpoints },
  } as unknown as Parameters<typeof renderProjectBriefProgressPreview>[0];
  const job = {
    id: "analysis-progress",
    userId: "owner",
    projectId: "project",
    kind: "PROJECT_BRIEF",
    inputContext: {
      survey: projectBriefSurveySchema.parse(survey),
      sourceUpdatedAt: new Date().toISOString(),
      documentMode: "extended",
      generationStage: "generate",
    },
  } as unknown as Parameters<typeof renderProjectBriefProgressPreview>[1];
  const firstPreview = await renderProjectBriefProgressPreview(
    db,
    job,
    () => encryptionKey,
  );
  assert.ok(firstPreview);
  const firstPageCount = (await PDFDocument.load(firstPreview)).getPageCount();
  visibleCheckpoints = checkpoints;
  const preview = await renderProjectBriefProgressPreview(
    db,
    job,
    () => encryptionKey,
  );
  assert.ok(preview);
  const pageCount = (await PDFDocument.load(preview)).getPageCount();
  assert.ok(pageCount >= 9 && pageCount > firstPageCount);
  if (pdfTextExtractionAvailable) {
    const extracted = spawnSync("pdftotext", ["-", "-"], {
      input: preview,
      encoding: "utf8",
    });
    assert.equal(extracted.status, 0, extracted.stderr);
    assert.match(
      extracted.stdout,
      /Okładka \/ świat projektu/u,
      "Interrupted previews retain and render checkpointed concept art.",
    );
  }
  if (pdfTextExtractionAvailable) {
    const extracted = spawnSync("pdftotext", ["-", "-"], {
      input: preview,
      encoding: "utf8",
    });
    assert.equal(extracted.status, 0, extracted.stderr);
    for (let index = 1; index <= 9; index++)
      assert.match(extracted.stdout, new RegExp(`Rozdział ${index}`, "u"));
  }
  const editablePreview = await renderProjectBriefProgressPreviewWithBlocks(
    db,
    job,
    () => encryptionKey,
    {
      ...emptyProjectBriefLayout(),
      text: { "sections.0.name": "Nagłówek edytowany ręcznie" },
    },
  );
  assert.ok(editablePreview);
  assert.ok(
    editablePreview.blocks.blocks.some(
      (block) => block.id === "sections.0.name",
    ),
  );
  const separateSpecificationDb = {
    project: { findFirst: async () => ({ name: "Progress test", repository: null }) },
    projectBriefCheckpoint: {
      findMany: async ({ where }: { where: { analysisId: string } }) =>
        where.analysisId === "cmwsae850001l01mpgksp2ghc"
          ? checkpoints.filter((checkpoint) => checkpoint.checkpointKey === "specification")
          : checkpoints.filter((checkpoint) => checkpoint.checkpointKey !== "specification"),
    },
  } as unknown as Parameters<typeof renderProjectBriefProgressPreview>[0];
  const separateSpecificationJob = {
    ...job,
    inputContext: { ...job.inputContext as object, approvedSpecificationId: "cmwsae850001l01mpgksp2ghc" },
  };
  const technicalPreview = await renderProjectBriefProgressDeveloperPreview(
    separateSpecificationDb,
    separateSpecificationJob,
    "architektura-techniczna",
    () => encryptionKey,
  );
  assert.ok(technicalPreview);
  assert.ok((await PDFDocument.load(technicalPreview)).getPageCount() > 0);
  if (pdfTextExtractionAvailable) {
    const extracted = spawnSync("pdftotext", ["-", "-"], {
      input: technicalPreview,
      encoding: "utf8",
    });
    assert.equal(extracted.status, 0, extracted.stderr);
    assert.match(extracted.stdout, /Architektura techniczna/u);
    assert.match(extracted.stdout, /Moduł 1/u);
  }
  const routeJob = { ...separateSpecificationJob, id: "cmwsasgwy002r01mpxayodvlc" };
  const routeDb = {
    ...separateSpecificationDb,
    aiAnalysis: { findFirst: async () => routeJob },
  } as unknown as Parameters<typeof registerAnalysisRoutes>[1]["prisma"];
  const app = Fastify();
  app.setErrorHandler((error, _request, reply) => {
    if (error instanceof ApiError) return reply.code(error.statusCode).send({ code: error.code });
    return reply.code(500).send({ error: "Unexpected error" });
  });
  registerAnalysisRoutes(app, {
    prisma: routeDb,
    enabled: () => true,
    authenticate: async () => "owner",
    encryptionKey: () => encryptionKey,
    fetcher: async () => { throw new Error("Preview must not call a provider"); },
  });
  try {
    const response = await app.inject({
      method: "GET",
      url: `/api/workspace/analyses/${routeJob.id}/project-brief-preview?document=architektura-techniczna&refresh=1`,
    });
    assert.equal(response.statusCode, 200);
    assert.match(response.headers["content-type"]!, /application\/pdf/u);
    assert.ok((await PDFDocument.load(response.rawPayload)).getPageCount() > 0);
    const invalid = await app.inject({
      method: "GET",
      url: `/api/workspace/analyses/${routeJob.id}/project-brief-preview?document=unknown`,
    });
    assert.equal(invalid.statusCode, 400);
  } finally {
    await app.close();
  }
  if (pdfTextExtractionAvailable) {
    const extracted = spawnSync("pdftotext", ["-", "-"], {
      input: editablePreview.pdf,
      encoding: "utf8",
    });
    assert.equal(extracted.status, 0, extracted.stderr);
    assert.match(extracted.stdout, /Nagłówek edytowany ręcznie/u);
  }
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      specialistDetails: { genre: "x".repeat(3000) },
    }).success,
    true,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      projectType: "application",
    }).success,
    true,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      projectType: "application",
      applicationType: null,
      specialistDetails: {
        nativeFeatures: "Aparat i lokalizacja.",
        backendAndData: "Dane konta i ustawienia.",
      },
    }).success,
    true,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      keyFeatures: Array.from(
        { length: 30 },
        (_, index) => `Funkcja ${index + 1}`,
      ),
      referenceImageIds: ["cltestfile0000000000000001"],
      objective: "x".repeat(3000),
      shortDescription: "x".repeat(5000),
    }).success,
    true,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      projectType: "other",
      customProjectType: "",
    }).success,
    false,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      platforms: ["other"],
      customPlatforms: "",
    }).success,
    false,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      platforms: ["web", "web"],
    }).success,
    false,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      shortDescription: "za krótko",
    }).success,
    false,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      languages: ["other"],
      customLanguage: "",
    }).success,
    false,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      languages: ["polish", "polish"],
    }).success,
    false,
  );
  assert.equal(
    projectBriefSurveySchema.safeParse({
      ...survey,
      referenceImageIds: [
        "cltestfile0000000000000001",
        "cltestfile0000000000000001",
      ],
    }).success,
    false,
  );
});

test("completed legacy generation preview serves its saved PDF without requiring checkpoints", async () => {
  const document = projectBriefResultSchema.parse({
    summary: "Kompletny opis projektu wystarczająco długi do walidacji.",
    designSystem:
      "Spójna paleta barw, typografia i zasady interfejsu dla całego produktu oraz wszystkich kluczowych modułów projektu.",
    sections: ["Logowanie", "Rozgrywka", "Postępy", "Testy"].map(section),
    artworks: artworks(),
  });
  const savedPdf = Buffer.from("%PDF-1.7\nlegacy preview document");
  const file = {
    id: "clw7pz0f70000qzrm2x9a6f1a",
    filename: "dokumentacja.pdf",
    sizeBytes: savedPdf.length,
  };
  const artworkFile = {
    id: "clw7pz0f70000qzrm2x9a6f2a",
    filename: "concept.png",
    sizeBytes: 100,
  };
  const encryptionKey = Buffer.alloc(32, 3).toString("base64url");
  let checkpointReads = 0;
  const rawResult = {
    summary: document.summary,
    document,
    file,
    artworkFiles: document.artworks.map(() => artworkFile),
    sectionCount: document.sections.length,
    citations: [
      { title: "Dokumentacja platformy", url: "https://example.com/docs" },
      { title: "Zasady dostępności", url: "https://example.org/accessibility" },
    ],
    generatedAt: "2025-01-01T00:00:00.000Z",
    oldRendererVersion: 1,
  };
  const db = {
    project: { findFirst: async () => ({ name: "Legacy", repository: null }) },
    workspaceFile: {
      findFirst: async () => ({
        encryptedContent: encryptSecret(
          savedPdf.toString("base64"),
          encryptionKey,
        ),
        sizeBytes: savedPdf.length,
        contentHash: createHash("sha256").update(savedPdf).digest("hex"),
      }),
    },
    projectBriefCheckpoint: {
      findMany: async () => {
        checkpointReads += 1;
        return [];
      },
    },
  } as unknown as Parameters<typeof renderProjectBriefProgressPreview>[0];
  const job = {
    id: "analysis-legacy",
    userId: "owner",
    projectId: "project",
    kind: "PROJECT_BRIEF",
    status: "COMPLETED",
    result: rawResult,
    createdAt: new Date("2025-01-01T00:00:00Z"),
    inputContext: {
      survey: projectBriefSurveySchema.parse(survey),
      sourceUpdatedAt: new Date().toISOString(),
      documentMode: "extended",
      generationStage: "generate",
    },
  } as unknown as Parameters<typeof renderProjectBriefProgressPreview>[1];

  const preview = await renderProjectBriefProgressPreview(
    db,
    job,
    () => encryptionKey,
  );

  assert.deepEqual(preview, savedPdf);
  assert.equal(checkpointReads, 0);
});

test("project brief mode targets guide estimates while complete plans may use their actual scope", () => {
  assert.deepEqual(
    Object.fromEntries(
      Object.entries(projectBriefModeLimits).map(([mode, limits]) => [
        mode,
        limits.estimatedSectionCount,
      ]),
    ),
    { basic: 4, extended: 12, complete: 24 },
  );
  assert.deepEqual(
    Object.fromEntries(
      Object.entries(projectBriefModeLimits).map(([mode, limits]) => [
        mode,
        limits.targetPages,
      ]),
    ),
    { basic: 12, extended: null, complete: null },
  );
  const parsed = projectBriefResultSchema.safeParse({
    summary: "Kompletny opis projektu wystarczająco długi do walidacji.",
    designSystem:
      "Spójna paleta barw, typografia i zasady interfejsu dla całego produktu oraz wszystkich kluczowych modułów projektu.",
    sections: Array.from({ length: 24 }, (_, index) =>
      section(`System ${index + 1}`),
    ),
    artworks: artworks(),
  });

  assert.equal(parsed.success, true);
  assert.equal(
    projectBriefEditorElementSchema.safeParse({
      id: "550e8400-e29b-41d4-a716-446655440000",
      type: "text",
      page: 275,
      x: 0.1,
      y: 0.2,
      width: 0.5,
      height: 0.1,
      text: "Końcowa strona dokumentu",
      fontSize: 14,
      color: "#112233",
    }).success,
    true,
  );
});

test("quality reports keep all findings, reviewers and repairs without count caps", () => {
  const parsed = projectBriefQualityReportSchema.parse({
    status: "needs_review",
    findings: ["Potwierdź zachowanie synchronizacji przy konflikcie danych."],
    unresolvedRisks: ["Nie określono właściciela decyzji o retencji danych."],
    affectedSectionIds: ["data-sync"],
    reviewers: [
      {
        role: "critic",
        status: "needs_review",
        findings: [],
        unresolvedRisks: [],
        affectedSectionIds: ["data-sync"],
      },
      {
        role: "consistency",
        status: "passed",
        findings: [],
        unresolvedRisks: [],
        affectedSectionIds: [],
      },
      {
        role: "scenario",
        status: "passed",
        findings: [],
        unresolvedRisks: [],
        affectedSectionIds: [],
      },
      {
        role: "technical",
        status: "passed",
        findings: [],
        unresolvedRisks: [],
        affectedSectionIds: [],
      },
    ],
    repairs: [{ sectionId: "data-sync", sectionName: "Synchronizacja danych" }],
  });
  assert.equal(parsed.reviewers?.length, 4);
  assert.deepEqual(parsed.affectedSectionIds, ["data-sync"]);
  const manyFindings = Array.from(
    { length: 25 },
    (_, index) => `Finding ${index}`,
  );
  const manyRepairs = Array.from({ length: 5 }, (_, index) => ({
    sectionId: `system-${index}`,
    sectionName: `System ${index}`,
  }));
  const expanded = projectBriefQualityReportSchema.parse({
    ...parsed,
    findings: manyFindings,
    unresolvedRisks: manyFindings,
    reviewers: [...parsed.reviewers!, parsed.reviewers![0]!],
    repairs: manyRepairs,
  });
  assert.equal(expanded.findings.length, 25);
  assert.equal(expanded.reviewers?.length, 5);
  assert.equal(expanded.repairs?.length, 5);
});

test("stored research evidence has no arbitrary source-count cap", () => {
  const evidence = Array.from({ length: 61 }, (_, index) => ({
    title: `Source ${index}`,
    url: `https://example.test/${index}`,
    attribution: `Attribution ${index}`,
    excerpt: `Excerpt ${index}`,
  }));
  assert.equal(
    projectBriefEditorResultSchema.shape.researchEvidence.parse(evidence)
      ?.length,
    61,
  );
});

test("project brief token quote reserves cumulative input allowance for modular generation", () => {
  const request = buildAnalysisRequest({
    name: "project_brief",
    instructions: "Test request.",
    input: [{ type: "input_text", text: "Project survey." }],
    schema: {
      type: "object",
      additionalProperties: false,
      properties: {},
      required: [],
    },
  });
  request.model = analysisModel;
  request.inputTokenLimit = maximumInputTokens;
  request.outputTokenLimit = 8192;
  request.tools = [{ type: "web_search", search_context_size: "medium" }];
  request.max_tool_calls = 5;
  request.imageGenerationCalls = 4;
  const quoteError = new TokenQuoteRequired(
    request,
    {
      action: "project-brief-fixture",
      secret: () => "fixture-signing-secret",
      prepare: async () => request,
    },
    "user-fixture",
    2_000_000n,
    "PROJECT_BRIEF",
    false,
    analysisCostMicros(maximumInputTokens, 8192, 0, analysisModel, 5, 4),
  );
  const quote = tokenQuoteResponse(
    quoteError,
    1200,
    analysisCostMicros(maximumInputTokens, 8192, 0, analysisModel, 5, 3),
  );
  const [encodedClaims] = quote.ticket.split(".");
  const claims = JSON.parse(
    Buffer.from(encodedClaims!, "base64url").toString("utf8"),
  );
  assert.equal(quote.inputTokens, 1200);
  assert.equal(claims.inputTokens, maximumInputTokens);
  assert.equal(claims.outputTokens, 8192);
  const lowBudget = new TokenQuoteRequired(
    request,
    {
      action: "project-brief-fixture",
      secret: () => "fixture-signing-secret",
      prepare: async () => request,
    },
    "user-fixture",
    2_000_000n,
    "PROJECT_BRIEF",
    false,
    1_000,
  );
  assert.throws(() => tokenQuoteResponse(lowBudget, 1200, 1_000), {
    code: "AI_JOB_BUDGET_TOO_LOW",
  });

  const specificationRequest = { ...request, imageGenerationCalls: 0 };
  const specificationCost = analysisCostMicros(
    maximumInputTokens,
    8192,
    0,
    analysisModel,
    5,
  );
  const specificationQuote = tokenQuoteResponse(
    new TokenQuoteRequired(
      specificationRequest,
      {
        action: "project-specification-fixture",
        secret: () => "fixture-signing-secret",
        prepare: async () => specificationRequest,
      },
      "user-fixture",
      2_000_000n,
      "PROJECT_BRIEF_SPECIFICATION",
      false,
      specificationCost + researchEmbeddingCostReserveMicros,
    ),
    1200,
    specificationCost,
  );
  const [specificationClaims] = specificationQuote.ticket.split(".");
  assert.equal(
    JSON.parse(Buffer.from(specificationClaims!, "base64url").toString("utf8"))
      .maximumCostMicros,
    specificationCost + researchEmbeddingCostReserveMicros,
  );
});

test("approved project generation quotes reserve query embedding cost and research context input", () => {
  const request = buildAnalysisRequest({
    name: "project_brief",
    instructions: "Test request.",
    input: [{ type: "input_text", text: "Approved project chapter." }],
    schema: {
      type: "object",
      additionalProperties: false,
      properties: {},
      required: [],
    },
  });
  request.model = analysisModel;
  request.inputTokenLimit = 10_000;
  request.outputTokenLimit = 1_000;
  request.researchEmbeddingReserveMicros = researchEmbeddingCostReserveMicros;
  request.researchContextInputReserveTokens = 2_000;
  const maximumCost =
    analysisCostMicros(3_352, 1_000, 0, analysisModel) +
    researchEmbeddingCostReserveMicros;
  const quote = tokenQuoteResponse(
    new TokenQuoteRequired(
      request,
      {
        action: "project-retrieval-fixture",
        secret: () => "fixture-signing-secret",
        prepare: async () => request,
      },
      "user-fixture",
      2_000_000n,
      "PROJECT_BRIEF",
      false,
      maximumCost,
    ),
    1200,
    maximumCost,
  );
  const [encodedClaims] = quote.ticket.split(".");
  const claims = JSON.parse(
    Buffer.from(encodedClaims!, "base64url").toString("utf8"),
  );
  assert.equal(claims.inputTokens, 3_352);
  assert.ok(claims.maximumCostMicros >= researchEmbeddingCostReserveMicros);
});

test("project fingerprint binds the survey to the exact project version", () => {
  const project = {
    id: "project-fixture",
    userId: "owner-fixture",
    name: "Gra",
    description: "Stary opis",
    brief: "Stary brief",
    repository: "example/game",
    updatedAt: new Date("2026-10-28T00:00:00.000Z"),
  };
  const parsed = projectBriefSurveySchema.parse(survey);
  const {
    specialistDetails: _specialistDetails,
    referenceImageIds: _referenceImageIds,
    ...legacySurvey
  } = parsed;
  assert.equal(
    projectBriefFingerprint(project, parsed),
    createHash("sha256")
      .update(
        JSON.stringify({
          project: {
            id: project.id,
            name: project.name,
            description: project.description,
            brief: project.brief,
            repository: project.repository,
            updatedAt: project.updatedAt.toISOString(),
          },
          survey: legacySurvey,
        }),
      )
      .digest("hex"),
  );
  assert.notEqual(
    projectBriefFingerprint(project, parsed),
    projectBriefFingerprint(
      {
        ...project,
        description: "Zmieniony opis",
      },
      parsed,
    ),
  );
  assert.notEqual(
    projectBriefFingerprint(project, parsed),
    projectBriefFingerprint(project, {
      ...parsed,
      audience: "Inna grupa odbiorców.",
    }),
  );
  assert.notEqual(
    projectBriefFingerprint(project, parsed),
    projectBriefFingerprint(project, {
      ...parsed,
      referenceImageIds: ["cltestfile0000000000000001"],
    }),
  );
  const detailed = {
    ...parsed,
    specialistDetails: { worldAndStory: "Świat gry.", genre: "Gra logiczna." },
  };
  const reordered = {
    ...parsed,
    specialistDetails: { genre: "Gra logiczna.", worldAndStory: "Świat gry." },
  };
  for (const mode of ["basic", "extended", "complete"] as const) {
    assert.equal(
      projectBriefFingerprint(project, detailed, mode),
      projectBriefFingerprint(project, reordered, mode),
      "JSONB object key reordering must not invalidate an unchanged questionnaire.",
    );
    assert.notEqual(
      projectBriefFingerprint(project, detailed, mode),
      projectBriefFingerprint(
        project,
        {
          ...reordered,
          specialistDetails: {
            ...reordered.specialistDetails,
            genre: "Gra przygodowa.",
          },
        },
        mode,
      ),
    );
  }
});

test("AI may edit only the text of the selected PDF overlay", () => {
  const textElement = projectBriefEditorElementSchema.parse({
    id: "550e8400-e29b-41d4-a716-446655440000",
    type: "text",
    page: 1,
    x: 0.1,
    y: 0.2,
    width: 0.5,
    height: 0.1,
    text: "Stary tekst",
    fontSize: 14,
    color: "#112233",
  });
  const otherText = projectBriefEditorElementSchema.parse({
    ...textElement,
    id: "550e8400-e29b-41d4-a716-446655440001",
    text: "Nie zmieniaj mnie",
  });
  if (textElement.type !== "text" || otherText.type !== "text") {
    throw new Error("Expected text overlay fixtures.");
  }
  const selectedUpdate = { ...textElement, text: "Nowy tekst" };
  assert.deepEqual(
    validateProjectBriefEditorElementEdits(
      [textElement, otherText],
      [selectedUpdate, otherText],
      { kind: "element", id: textElement.id },
    ),
    [selectedUpdate, otherText],
  );
  assert.throws(
    () =>
      validateProjectBriefEditorElementEdits(
        [textElement, otherText],
        [selectedUpdate, { ...otherText, text: "Zmiana poza zakresem" }],
        { kind: "element", id: textElement.id },
      ),
    { code: "PROJECT_BRIEF_EDIT_SCOPE_INVALID" },
  );
  assert.throws(
    () =>
      validateProjectBriefEditorElementEdits(
        [textElement],
        [{ ...textElement, text: "Zmiana bez zaznaczenia" }],
      ),
    { code: "PROJECT_BRIEF_EDIT_SCOPE_INVALID" },
  );
});

test("AI may restyle a selected PDF shape but cannot move it", () => {
  const shape = projectBriefEditorElementSchema.parse({
    id: "550e8400-e29b-41d4-a716-446655440002",
    type: "shape",
    shape: "rectangle",
    page: 1,
    x: 0.1,
    y: 0.2,
    width: 0.5,
    height: 0.1,
    color: "#112233",
  });
  if (shape.type !== "shape") throw new Error("Expected a shape fixture.");
  const restyled = { ...shape, shape: "ellipse" as const, color: "#445566" };
  assert.deepEqual(
    validateProjectBriefEditorElementEdits(
      [shape],
      [restyled],
      { kind: "element", id: shape.id },
    ),
    [restyled],
  );
  assert.throws(
    () =>
      validateProjectBriefEditorElementEdits(
        [shape],
        [{ ...restyled, x: 0.2 }],
        { kind: "element", id: shape.id },
      ),
    { code: "PROJECT_BRIEF_EDIT_SCOPE_INVALID" },
  );
});

test("editor fingerprint binds changes to the exact prompt and selected concept art", () => {
  const project = {
    id: "project-fixture",
    userId: "owner-fixture",
    name: "Gra",
    description: "Opis",
    brief: "Opis",
    repository: null,
    updatedAt: new Date("2026-10-28T00:00:00.000Z"),
  };
  const original = projectBriefEditFingerprint(
    project,
    "analysis-fixture",
    "Dodaj pasek zdrowia.",
  );
  assert.notEqual(
    original,
    projectBriefEditFingerprint(project, "analysis-fixture", "Zmień tło."),
  );
  assert.notEqual(
    original,
    projectBriefEditFingerprint(
      project,
      "analysis-fixture",
      "Dodaj pasek zdrowia.",
      "artwork-fixture",
    ),
  );
  assert.notEqual(
    original,
    projectBriefEditFingerprint(
      project,
      "analysis-fixture",
      "Dodaj pasek zdrowia.",
      undefined,
      { kind: "text", id: "sections.0.interfaceDescription" },
    ),
  );
});

test("web-search settings are limited to generation while response citations are included", async () => {
  const request = buildAnalysisRequest({
    name: "project_brief",
    instructions: "Zwróć poprawny wynik.",
    input: [{ type: "input_text", text: "Research this project." }],
    schema: {
      type: "object",
      additionalProperties: false,
      properties: { summary: { type: "string" } },
      required: ["summary"],
    },
  });
  request.tools = [{ type: "web_search", search_context_size: "medium" }];
  request.max_tool_calls = 5;
  request.include = ["web_search_call.action.sources"];
  const bodies: Record<string, unknown>[] = [];
  const fetcher: typeof fetch = async (url, init) => {
    const body = JSON.parse(String(init?.body)) as Record<string, unknown>;
    bodies.push(body);
    if (String(url).endsWith("/input_tokens")) {
      return Response.json({
        object: "response.input_tokens",
        input_tokens: 1000,
      });
    }
    return Response.json({
      id: "resp_fixture",
      model: analysisModel,
      status: "completed",
      usage: {
        input_tokens: 1000,
        output_tokens: 100,
        input_tokens_details: { cached_tokens: 100 },
      },
      output: [{ type: "web_search_call", id: "ws_1", status: "completed" }],
    });
  };
  await countAnalysisInput({ key: "fixture-key", request, fetcher });
  await generateAnalysis({ key: "fixture-key", request, fetcher });
  assert.deepEqual(bodies[0]?.tools, request.tools);
  assert.equal(bodies[0]?.include, undefined);
  assert.equal(bodies[0]?.max_tool_calls, undefined);
  assert.deepEqual(bodies[1]?.tools, request.tools);
  assert.deepEqual(bodies[1]?.include, request.include);
  assert.equal(bodies[1]?.max_tool_calls, 5);
  assert.throws(
    () =>
      parseAnalysisUsage({
        model: analysisModel,
        usage: {
          input_tokens: 1,
          output_tokens: 1,
          input_tokens_details: { cached_tokens: 0 },
        },
        output: Array.from({ length: 21 }, () => ({ type: "web_search_call" })),
      }),
    { code: "OPENAI_USAGE_INVALID" },
  );
});

test("web-search tool usage is included in OpenAI cost accounting and structured output parsing", () => {
  const raw = {
    id: "resp_project_brief",
    model: analysisModel,
    status: "completed",
    usage: {
      input_tokens: 1000,
      output_tokens: 100,
      input_tokens_details: { cached_tokens: 100 },
    },
    output: [
      { type: "web_search_call", id: "ws_1", status: "completed" },
      {
        type: "message",
        role: "assistant",
        status: "completed",
        content: [
          {
            type: "output_text",
            text: JSON.stringify({
              summary: "Nowy, krótki opis projektu o odpowiedniej długości.",
              designSystem:
                "Spójna paleta barw, czytelna typografia i kontrastowe stany interfejsu. Ilustracje używają tej samej palety i podobnej geometrii.",
              sections: ["Konta", "Rozgrywka", "Postępy", "Testy"].map(section),
              artworks: artworks(),
            }),
            annotations: [],
          },
        ],
      },
    ],
  };
  assert.deepEqual(parseAnalysisUsage(raw), {
    inputTokens: 1000,
    outputTokens: 100,
    cachedTokens: 100,
    costMicros: 12115,
    webSearchCalls: 1,
  });
  assert.equal(
    analysisCostMicros(1000, 100, 100, analysisModel, 1),
    2115 + 10000,
  );
  assert.deepEqual(parseAnalysisResult(raw, projectBriefResultSchema), {
    summary: "Nowy, krótki opis projektu o odpowiedniej długości.",
    designSystem:
      "Spójna paleta barw, czytelna typografia i kontrastowe stany interfejsu. Ilustracje używają tej samej palety i podobnej geometrii.",
    sections: ["Konta", "Rozgrywka", "Postępy", "Testy"].map(section),
    artworks: artworks(),
  });
});

test("generated project PDF fits content continuously and embeds actual concept art", async () => {
  const sections = ["Konta", "Rozgrywka", "Postępy", "Testy"].map(section);
  const pdf = await renderProjectBriefPdf({
    projectName: "Przykładowa gra",
    repository: "example/game",
    summary: "Krótki opis projektu z polskimi znakami: ą, ę, ł, ó, ś, ź, ż.",
    designSystem:
      "Spójna paleta barw, czytelna typografia i kontrastowe stany interfejsu. Ilustracje używają tej samej palety i podobnej geometrii.",
    sections,
    artworks: artworks().map((artwork) => ({ ...artwork, bytes: onePixelPng })),
    citations: [
      { title: "Dokumentacja platformy", url: "https://example.com/docs" },
      { title: "Zasady dostępności", url: "https://example.org/accessibility" },
    ],
    generatedAt: new Date("2026-10-28T00:00:00.000Z"),
  });
  assert.ok(pdf.length > 1000);
  assert.equal(pdf.subarray(0, 5).toString("ascii"), "%PDF-");
  const pageCount = [...pdf.toString("latin1").matchAll(/\/Type \/Page\b/g)]
    .length;
  assert.ok(
    pageCount >= 8 && pageCount <= 30,
    `unexpected PDF page count: ${pageCount}`,
  );
  assert.match(pdf.toString("latin1"), /\/Subtype \/Image/);
  assert.match(pdf.toString("latin1"), /\/Annots/);
});

test(
  "generated PDF preserves retrieved excerpt attribution",
  { skip: !pdfTextExtractionAvailable },
  async () => {
    const pdf = await renderProjectBriefPdf({
      projectName: "Projekt źródłowy",
      repository: null,
      summary: "Opis projektu z wykorzystaniem licencjonowanego źródła.",
      designSystem: "Spójny system wizualny z czytelną typografią.",
      sections: ["Konta", "Rozgrywka", "Postępy", "Testy"].map(section),
      artworks: [],
      citations: [
        { title: "Dokumentacja testowa", url: "https://example.com/docs" },
      ],
      researchEvidence: [
        {
          id: "source-fixture",
          title: "Dokumentacja testowa",
          url: "https://example.com/docs",
          licenseId: "CC-BY-4.0",
          licenseUrl: "https://creativecommons.org/licenses/by/4.0/",
          creator: "Jane Doe",
          excerpt: "Licensed source excerpt preserved for semantic retrieval.",
          attribution:
            "Tytuł: Dokumentacja testowa. Autor: Jane Doe. Licencja: CC-BY-4.0.",
          retentionAllowed: true,
          licenseStatus: "VERIFIED",
          score: 1,
        },
      ],
    });
    const extracted = spawnSync("pdftotext", ["-layout", "-", "-"], {
      input: pdf,
      encoding: "utf8",
      maxBuffer: 10 * 1024 * 1024,
    });
    assert.ifError(extracted.error);
    assert.equal(extracted.status, 0, extracted.stderr);
    assert.match(extracted.stdout, /Jane Doe/u);
    assert.match(extracted.stdout, /Licensed source excerpt preserved/u);
    assert.match(extracted.stdout, /CC-BY-4\.0/u);
  },
);

test(
  "PDF fills non-final text pages and keeps body text inside printable margins",
  { skip: !pdfTextExtractionAvailable },
  async () => {
    const sections = Array.from({ length: 12 }, (_, index) =>
      section(`Moduł dokumentacji ${index + 1}`),
    );
    const pdf = await renderProjectBriefPdf({
      projectName: "Dokumentacja wykonawcza",
      repository: null,
      summary:
        "Dokumentacja projektu obejmuje odpowiedzialności modułów i sprawdzalne warunki odbioru.",
      designSystem:
        "Spójny system wizualny z czytelną typografią i dostępnymi stanami interfejsu.",
      sections,
      artworks: [],
      specification: {
        summary: "Opis zatwierdzonej specyfikacji projektu.",
        designSystem: "Spójny system wizualny.",
        sections: sections.map((item, index) => ({
          id: `module-${index}`,
          name: item.name,
          scope: item.purpose,
          dependencies: Array.from(
            { length: index },
            (_, dependency) => `module-${dependency}`,
          ),
        })),
        assumptions: [],
        decisions: [],
        artworks: artworks(),
      },
      quality: {
        status: "passed",
        findings: [],
        unresolvedRisks: [],
        affectedSectionIds: [],
      },
      citations: [
        {
          title: "Dokumentacja źródłowa",
          url: "https://example.com/documentation",
        },
      ],
    });
    const extracted = spawnSync("pdftotext", ["-bbox", "-", "-"], {
      input: pdf,
      encoding: "utf8",
      maxBuffer: 10 * 1024 * 1024,
    });
    assert.ifError(extracted.error);
    assert.equal(extracted.status, 0, extracted.stderr);
    const pages = [
      ...extracted.stdout.matchAll(
        /<page width="([\d.]+)" height="([\d.]+)">([\s\S]*?)<\/page>/g,
      ),
    ];
    assert.ok(pages.length > 3);
    for (const [index, page] of pages.entries()) {
      const width = Number(page[1]);
      const height = Number(page[2]);
      const words = [
        ...page[3]!.matchAll(
          /<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">/g,
        ),
      ]
        .map((word) => ({
          x: Number(word[1]),
          y: Number(word[2]),
          right: Number(word[3]),
          bottom: Number(word[4]),
        }))
        .filter((word) => word.y < height - 60);
      // Pages after the cover carry a running header above the body area.
      const body = index === 0 ? words : words.filter((word) => word.y >= 50);
      assert.ok(
        body.length > 0,
        `Page ${index + 1} needs document content, not just a footer.`,
      );
      for (const word of body) {
        assert.ok(
          word.x >= 54 && word.right <= width - 54,
          `Page ${index + 1}: text exceeds horizontal margins.`,
        );
        if (index > 0) {
          assert.ok(
            word.y >= 66 && word.bottom <= height - 66,
            `Page ${index + 1}: body collides with margins or footer.`,
          );
        }
      }
      // The cover page is allowed to breathe; every following page must be filled before a new one starts.
      if (index > 0 && index < pages.length - 1) {
        const usedHeight = Math.max(...body.map((word) => word.bottom)) - 72;
        const fill = usedHeight / (height - 72 - 68);
        assert.ok(
          fill >= 0.6,
          `Page ${index + 1} uses only ${(fill * 100).toFixed(1)}% of its text height.`,
        );
      }
    }
    assert.match(extracted.stdout, /https:\/\/example.com\/documentation/);
    assert.match(pdf.toString("latin1"), /\/Outlines/);
    assert.match(pdf.toString("latin1"), /\/GoTo/);
  },
);

test(
  "generated project PDF has no pages containing only a footer",
  { skip: !pdfTextExtractionAvailable },
  async () => {
    const pdf = await renderProjectBriefPdf({
      projectName: "Projekt bez pustych stron",
      repository: null,
      summary: "Opis projektu z treścią na stronie tytułowej.",
      designSystem: "Spójny system wizualny z czytelną typografią.",
      sections: ["Konta", "Rozgrywka", "Postępy", "Testy"].map(section),
      artworks: artworks().map((artwork) => ({
        ...artwork,
        bytes: onePixelPng,
      })),
      citations: [
        { title: "Dokumentacja platformy", url: "https://example.com/docs" },
      ],
    });

    assertPdfPagesHaveBodyText(pdf);
  },
);

test("complete-mode PDF paginates 24 systems with its quality and decision report", async () => {
  const sections = Array.from({ length: 24 }, (_, index) =>
    section(`System ${index + 1}`),
  );
  const pdf = await renderProjectBriefPdf({
    projectName: "Kompletny projekt",
    repository: null,
    summary:
      "Kompletny opis projektu zawierający wystarczająco dużo treści do renderowania dokumentu.",
    designSystem:
      "Spójna paleta barw, typografia i zasady interfejsu dla całego produktu oraz wszystkich kluczowych modułów projektu.",
    sections,
    artworks: artworks().map((artwork) => ({ ...artwork, bytes: onePixelPng })),
    citations: [
      { title: "Dokumentacja platformy", url: "https://example.com/docs" },
      { title: "Zasady dostępności", url: "https://example.org/accessibility" },
    ],
    mode: "complete",
    specification: {
      summary: "Kompletny opis projektu wystarczająco długi do walidacji.",
      designSystem:
        "Spójna paleta barw, typografia i zasady interfejsu dla całego produktu oraz wszystkich kluczowych modułów projektu.",
      sections: sections.map((item, index) => ({
        id: `system-${index + 1}`,
        name: item.name,
        scope: "Szczegółowy zakres systemu oraz jego zachowanie w projekcie.",
        dependencies: index === 0 ? [] : [`system-${index}`],
      })),
      assumptions: [
        "Zakłada się dostęp do aktualnej dokumentacji technicznej platformy.",
      ],
      decisions: [
        {
          decision:
            "Interfejs ma zachować spójną nawigację we wszystkich modułach.",
          rationale: "Spójna nawigacja zmniejsza koszt nauki produktu.",
          source: "user",
        },
      ],
      artworks: artworks(),
    },
    quality: {
      status: "needs_review",
      findings: [
        "Przed implementacją należy potwierdzić docelowe środowisko wdrożeniowe.",
      ],
      unresolvedRisks: ["Nie określono jeszcze oczekiwanej skali ruchu."],
      affectedSectionIds: [],
      reviewers: [
        {
          role: "critic",
          status: "needs_review",
          findings: [],
          unresolvedRisks: [],
          affectedSectionIds: [],
        },
        {
          role: "consistency",
          status: "passed",
          findings: [],
          unresolvedRisks: [],
          affectedSectionIds: [],
        },
        {
          role: "scenario",
          status: "passed",
          findings: [],
          unresolvedRisks: [],
          affectedSectionIds: [],
        },
        {
          role: "technical",
          status: "needs_review",
          findings: [],
          unresolvedRisks: [],
          affectedSectionIds: [],
        },
      ],
    },
  });
  const document = await PDFDocument.load(pdf);
  assert.ok(document.getPageCount() >= 10);
  assert.ok(document.getPageCount() <= 60);
  assert.match(pdf.toString("latin1"), /\/Subtype \/Image/);
});

test("PDF editor validates placed text/images and embeds edits on selected pages", async () => {
  const pdf = await renderProjectBriefPdf({
    projectName: "Przykładowa gra",
    repository: null,
    summary: "Krótki opis projektu z polskimi znakami: ą, ę, ł, ó, ś, ź, ż.",
    designSystem:
      "Spójna paleta barw, czytelna typografia i kontrastowe stany interfejsu. Ilustracje używają tej samej palety i podobnej geometrii.",
    sections: ["Konta", "Rozgrywka", "Postępy", "Testy"].map(section),
    artworks: artworks().map((artwork) => ({ ...artwork, bytes: onePixelPng })),
    citations: [
      { title: "Dokumentacja platformy", url: "https://example.com/docs" },
      { title: "Zasady dostępności", url: "https://example.org/accessibility" },
    ],
  });
  const elements = [
    projectBriefEditorElementSchema.parse({
      id: "65c277bf-5a30-4197-9e83-23f06fa7c9a0",
      type: "text",
      page: 1,
      x: 0.1,
      y: 0.1,
      width: 0.5,
      height: 0.12,
      text: "Dodana treść: zażółć gęślą jaźń.",
      fontSize: 12,
      color: "#1e293b",
      fontFamily: "serif",
      bold: true,
      italic: true,
      underline: true,
      strike: true,
      align: "center",
    }),
    projectBriefEditorElementSchema.parse({
      id: "9e31b114-f74a-4a2d-bdd4-120b916f4471",
      type: "image",
      page: 1,
      x: 0.6,
      y: 0.1,
      width: 0.2,
      height: 0.2,
      fileId: "clw7pz0f70000qzrm2x9a6f1a",
    }),
    projectBriefEditorElementSchema.parse({
      id: "e10a0d4c-9671-4a32-b811-6954381aa4ee",
      type: "shape",
      shape: "arrow",
      page: 1,
      x: 0.1,
      y: 0.45,
      width: 0.25,
      height: 0.15,
      color: "#2563eb",
    }),
  ];
  assert.equal(
    projectBriefEditorElementSchema.safeParse({
      ...elements[0],
      x: 0.9,
      width: 0.5,
    }).success,
    false,
  );
  assert.equal(
    projectBriefEditorElementSchema.safeParse({
      ...elements[0],
      fontFamily: "display",
    }).success,
    false,
  );
  assert.equal(
    projectBriefEditorElementSchema.safeParse({
      ...elements[2],
      shape: "triangle",
    }).success,
    false,
  );
  const edited = await applyProjectBriefEditorElements(
    pdf,
    elements,
    new Map([["clw7pz0f70000qzrm2x9a6f1a", onePixelPng]]),
  );
  const baseDocument = await PDFDocument.load(pdf);
  const editedDocument = await PDFDocument.load(edited);
  assert.equal(editedDocument.getPageCount(), baseDocument.getPageCount());
  assert.ok(edited.length > pdf.length);
  assert.match(edited.toString("latin1"), /\/Subtype \/Image/);
  await assert.rejects(
    applyProjectBriefEditorElements(
      pdf,
      [{ ...elements[0]!, page: 999 }],
      new Map(),
    ),
    (error: unknown) =>
      error instanceof Error && error.message.includes("Strona 999"),
  );
});

test("image-generation allowances are included in each project brief action reservation", () => {
  assert.equal(
    analysisCostMicros(1000, 100, 0, analysisModel, 0, 4),
    analysisCostMicros(1000, 100) + 4 * 100_000,
  );
  assert.equal(
    analysisCostMicros(1000, 100, 0, analysisModel, 0, 1000),
    analysisCostMicros(1000, 100) + 1000 * 100_000,
  );
  assert.throws(
    () =>
      analysisCostMicros(
        1000,
        100,
        0,
        analysisModel,
        0,
        Number.MAX_SAFE_INTEGER,
      ),
    /safe accounting range/u,
  );
});

test("image rejections preserve safe diagnostics and are never silently retried", async () => {
  for (const [status, code, param, expected] of [
    [
      400,
      "invalid_value",
      "images[0].image_url",
      "OPENAI_IMAGE_INPUT_REJECTED",
    ],
    [400, "content_policy_violation", null, "OPENAI_IMAGE_SAFETY_REJECTED"],
    [415, null, null, "OPENAI_IMAGE_INPUT_REJECTED"],
    [401, null, null, "OPENAI_AUTHENTICATION_FAILED"],
    [402, null, null, "OPENAI_QUOTA_EXHAUSTED"],
  ] as const) {
    let calls = 0;
    await assert.rejects(
      generateProjectArtwork({
        key: "synthetic",
        prompt: "A synthetic original reference.",
        count: 1,
        fetcher: async () => {
          calls++;
          return Response.json(
            { error: { code, param, message: "private-provider-details" } },
            { status },
          );
        },
      }),
      (error) =>
        error instanceof Error &&
        "code" in error &&
        error.code === expected &&
        "chargeUncertain" in error &&
        error.chargeUncertain === false &&
        !error.message.includes("private-provider-details") &&
        (param === null || error.message.includes(param)),
    );
    assert.equal(calls, 1);
  }
});

test("concept art uses the image endpoint with bounded 1024px output and validates PNG bytes", async () => {
  const requests: { url: string; body: Record<string, unknown> }[] = [];
  const fetcher: typeof fetch = async (url, init) => {
    requests.push({
      url: String(url),
      body: JSON.parse(String(init?.body)) as Record<string, unknown>,
    });
    return Response.json({
      data: [{ b64_json: onePixelPng.toString("base64") }],
    });
  };
  const [image] = await generateProjectArtwork({
    key: "fixture-key",
    fetcher,
    prompt:
      "A stylized game character concept with readable silhouette, no text.",
    count: 1,
  });
  assert.match(
    String(requests[0]?.body.prompt),
    /MULTIVIEW.*front, back, left and right.*isometric/,
  );
  assert.deepEqual(image, onePixelPng);
  assert.equal(
    requests[0]?.url,
    "https://api.openai.com/v1/images/generations",
  );
  const { prompt, ...imageOptions } = requests[0]!.body;
  assert.ok(
    String(prompt).startsWith(
      "A stylized game character concept with readable silhouette, no text.",
    ),
  );
  assert.deepEqual(imageOptions, {
    model: "gpt-image-2.5-flare",
    size: "1024x1024",
    quality: "low",
    n: 1,
    output_format: "png",
  });

  let editBody: Record<string, unknown> | undefined;
  const editFetcher: typeof fetch = async (url, init) => {
    assert.equal(String(url), "https://api.openai.com/v1/images/edits");
    editBody = JSON.parse(String(init?.body)) as Record<string, unknown>;
    return Response.json({
      data: [{ b64_json: onePixelPng.toString("base64") }],
    });
  };
  await generateProjectArtwork({
    key: "fixture-key",
    fetcher: editFetcher,
    prompt: "Edit the existing character concept.",
    count: 1,
    sourceImage: onePixelPng,
  });
  assert.deepEqual(editBody?.images, [
    {
      image_url: `data:image/png;base64,${onePixelPng.toString("base64")}`,
    },
  ]);
  assert.match(
    String(editBody?.prompt),
    /MULTIVIEW.*front, back, left and right.*isometric/,
  );

  const contextImages: Buffer[] = [
    onePixelPng,
    onePixelPng,
    onePixelPng,
    onePixelPng,
  ];
  const contextFetcher: typeof fetch = async (url, init) => {
    assert.equal(String(url), "https://api.openai.com/v1/images/edits");
    const body = JSON.parse(String(init?.body)) as {
      images: { image_url: string }[];
    };
    assert.equal(body.images.length, contextImages.length);
    assert.ok(
      body.images.every((image) =>
        image.image_url.startsWith("data:image/png;base64,"),
      ),
    );
    return Response.json({
      data: Array.from({ length: 4 }, () => ({
        b64_json: onePixelPng.toString("base64"),
      })),
    });
  };
  assert.equal(
    (
      await generateProjectArtwork({
        key: "fixture-key",
        fetcher: contextFetcher,
        prompt: "Consistent asset sheet.",
        count: 4,
        sourceImages: contextImages,
      })
    ).length,
    4,
  );
});

test("project references generate three distinct exact 2K PNGs at the reserved high-resolution cost", async () => {
  const prompts = projectBriefReferenceImagePrompts(
    {
      name: "Archiwum Wysp",
      brief: "Oryginalna gra o odkrywaniu wysp i handlu.",
    },
    {
      projectType: "computer_game",
      platforms: ["web"],
      designDirection: "Atlas wysp, akwarelowe kolory, czytelny układ.",
      keyFeatures: ["Mapa archipelagu", "Handel między graczami"],
    },
  );
  assert.equal(prompts.length, 3);
  assert.equal(new Set(prompts).size, 3);
  assert.ok(
    prompts.every((prompt) =>
      /not an imitation|do not copy|do not imitate/i.test(prompt),
    ),
  );

  const twoKImage = await sharp({
    create: {
      width: 2048,
      height: 2048,
      channels: 4,
      background: { r: 24, g: 64, b: 96, alpha: 1 },
    },
  })
    .png()
    .toBuffer();
  const requests: Record<string, unknown>[] = [];
  const fetcher: typeof fetch = async (_url, init) => {
    requests.push(JSON.parse(String(init?.body)) as Record<string, unknown>);
    return Response.json({
      data: [{ b64_json: twoKImage.toString("base64") }],
    });
  };
  const images: Buffer[] = [];
  for (const prompt of prompts) {
    images.push(
      ...(await generateProjectArtwork({
        key: "fixture-key",
        fetcher,
        prompt,
        count: 1,
        size: "2048x2048",
      })),
    );
  }
  assert.equal(images.length, 3);
  assert.equal(requests.length, 3);
  assert.ok(requests.every((request) => request.size === "2048x2048"));
  assert.ok(
    images.every((image) => projectArtworkCostMicros(image) === 400_000),
  );
  assert.deepEqual(
    await Promise.all(
      images.map(async (image) => {
        const metadata = await sharp(image).metadata();
        return [metadata.width, metadata.height];
      }),
    ),
    Array.from({ length: 3 }, () => [2048, 2048]),
  );

  await assert.rejects(
    generateProjectArtwork({
      key: "fixture-key",
      fetcher: async () =>
        Response.json({
          data: [{ b64_json: onePixelPng.toString("base64") }],
        }),
      prompt: prompts[0]!,
      count: 1,
      size: "2048x2048",
    }),
    (error) =>
      error instanceof Error &&
      "code" in error &&
      error.code === "OPENAI_IMAGE_RESPONSE_INVALID",
  );
});

function visualFixture(tag: string): ProjectBriefVisuals {
  return {
    diagrams: [
      {
        id: `flow-${tag}`,
        kind: "flow",
        title: `Przepływ modułu ${tag}`,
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
          { from: "check", to: "finish", label: "poprawne", style: "solid" },
        ],
      },
    ],
    mockups: [
      {
        id: `screen-${tag}`,
        title: `Ekran modułu ${tag}`,
        caption:
          "Układ głównego ekranu z polem wyszukiwania i akcją podstawową.",
        device: "phone",
        screenTitle: `Moduł ${tag}`,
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
        id: `chart-${tag}`,
        kind: "bar",
        title: `Obciążenie modułu ${tag}`,
        caption: "Orientacyjny podział pracy pomiędzy etapy realizacji modułu.",
        unit: "dni",
        labels: ["Analiza", "Projekt", "Kod", "Testy"],
        series: [{ name: "Dni", values: [2, 3, 8, 4] }],
        illustrative: true,
      },
    ],
    tables: [
      {
        id: `table-${tag}`,
        title: `Reguły modułu ${tag}`,
        caption:
          "Najważniejsze reguły walidacji i oczekiwane zachowanie systemu.",
        columns: ["Reguła", "Zachowanie"],
        rows: [
          ["Pole wymagane", "Komunikat o błędzie"],
          ["Limit znaków", "Odrzucenie wartości"],
        ],
      },
    ],
  };
}

function visualsOf(
  counts: {
    diagrams?: number;
    mockups?: number;
    charts?: number;
    tables?: number;
  },
  tag = "a",
): ProjectBriefVisuals {
  const fixture = visualFixture(tag);
  const repeat = <T extends { id: string }>(item: T, count: number): T[] =>
    Array.from({ length: count }, (_, index) => ({
      ...item,
      id: `${item.id}-${index + 1}`,
    }));
  return {
    diagrams: repeat(fixture.diagrams[0]!, counts.diagrams ?? 0),
    mockups: repeat(fixture.mockups[0]!, counts.mockups ?? 0),
    charts: repeat(fixture.charts[0]!, counts.charts ?? 0),
    tables: repeat(fixture.tables[0]!, counts.tables ?? 0),
  };
}

const visualKindCounts = (visuals: ProjectBriefVisuals | null) =>
  visuals && [
    visuals.diagrams.length,
    visuals.mockups.length,
    visuals.charts.length,
    visuals.tables.length,
  ];

test("AI visuals and table rows are not truncated by documentation mode or fixed counts", () => {
  const response = visualsOf({ diagrams: 5, mockups: 7, charts: 4, tables: 6 });
  assert.deepEqual(visualKindCounts(response), [5, 7, 4, 6]);
  const manyRows = visualFixture("large-table");
  const rows = Array.from({ length: 30 }, (_, index) => [
    `Encja ${index}`,
    "Wymagania i pełny opis",
  ]);
  const parsed = projectBriefVisualsSchema.parse({
    diagrams: response.diagrams,
    mockups: response.mockups,
    charts: response.charts,
    tables: [{ ...manyRows.tables[0]!, rows }],
  });
  assert.equal(parsed.tables[0]!.rows.length, 30);
  assert.deepEqual(visualKindCounts(parsed), [5, 7, 4, 1]);
});

test("visual counters ignore missing and empty chapters", () => {
  assert.equal(countProjectBriefVisuals(null), 0);
  assert.equal(countProjectBriefVisuals(undefined), 0);
  assert.equal(countProjectBriefVisuals(visualsOf({})), 0);
  assert.equal(
    countProjectBriefVisuals(
      visualsOf({ diagrams: 2, mockups: 1, charts: 1, tables: 2 }),
    ),
    6,
  );
  assert.equal(countProjectBriefVisualSections(undefined), 0);
  assert.equal(
    countProjectBriefVisualSections([
      null,
      visualsOf({}),
      visualsOf({ tables: 1 }),
      visualsOf({ charts: 2 }),
    ]),
    2,
  );
});

test("visuals stay attached to the same chapters after the chapter list changes", () => {
  const [first, second, third] = ["a", "b", "c"].map((tag) =>
    visualsOf({ diagrams: 1 }, tag),
  ) as [ProjectBriefVisuals, ProjectBriefVisuals, ProjectBriefVisuals];
  const names = (...values: string[]) => values.map((name) => ({ name }));
  assert.equal(
    alignProjectBriefVisuals(names("A", "B"), names("A", "B"), undefined),
    undefined,
  );
  assert.deepEqual(
    alignProjectBriefVisuals(names("A", "B"), names("A", "B"), [
      first,
      second,
      third,
    ]),
    [first, second],
  );
  assert.deepEqual(
    alignProjectBriefVisuals(names("A", "B", "C"), names("X", "Y", "Z"), [
      first,
      null,
      third,
    ]),
    [first, null, third],
  );
  assert.deepEqual(
    alignProjectBriefVisuals(names("A", "B", "C"), names("A", "C"), [
      first,
      second,
      third,
    ]),
    [first, third],
  );
  assert.deepEqual(
    alignProjectBriefVisuals(names("A", "B", "C"), names("C", "D", "A", "B"), [
      first,
      second,
      third,
    ]),
    [third, null, first, second],
  );
  assert.deepEqual(
    alignProjectBriefVisuals(names("A", "A"), names("A", "A", "A"), [
      first,
      second,
    ]),
    [first, second, null],
  );
  assert.deepEqual(
    alignProjectBriefVisuals(names("A", "B", "C"), names("B", "C"), [first]),
    [null, null],
  );
});

test("rendering preserves all planned visuals without page-driven reductions", async () => {
  const sections = ["Konta", "Rozgrywka", "Postępy", "Testy"].map(section);
  const rows = Array.from({ length: 14 }, (_, index) => [
    `Reguła ${index + 1}`,
    "Szczegółowy opis zachowania systemu. ".repeat(4),
  ]);
  const visuals = sections.map((_, index) => {
    const item = visualsOf(
      { diagrams: 1, mockups: 1, charts: 1, tables: 2 },
      `m${index}`,
    );
    return {
      ...item,
      tables: item.tables.map((table) => ({ ...table, rows })),
    };
  });
  const options = {
    projectName: "Limit stron",
    repository: null,
    summary:
      "Krótki opis projektu z wizualiami dołączonymi do każdego z rozdziałów dokumentacji.",
    designSystem:
      "Spójna paleta barw, czytelna typografia i kontrastowe stany interfejsu. Ilustracje używają tej samej palety i podobnej geometrii.",
    sections,
    artworks: artworks().map((artwork) => ({ ...artwork, bytes: onePixelPng })),
    citations: [
      { title: "Dokumentacja platformy", url: "https://example.com/docs" },
      { title: "Zasady dostępności", url: "https://example.org/accessibility" },
    ],
    visuals,
  };
  const fullPages = (await renderProjectBriefDocumentWithBlocks(options))
    .pageCount;
  const kept = await renderProjectBriefWithVisuals(options);
  assert.equal(kept.visuals, visuals);
  assert.equal(kept.rendered.pageCount, fullPages);

  if (pdfTextExtractionAvailable) {
    const extracted = spawnSync("pdftotext", ["-", "-"], {
      input: kept.rendered.pdf,
      encoding: "utf8",
    });
    assert.equal(extracted.status, 0, extracted.stderr);
    for (const artwork of options.artworks) {
      assert.ok(
        extracted.stdout.includes(artwork.title),
        `Rendering must retain paid artwork: ${artwork.title}`,
      );
    }
  }

  const plain = await renderProjectBriefWithVisuals({
    ...options,
    visuals: null,
  });
  assert.equal(plain.visuals, null);
});

test("render options use the edited document, keep visuals on their chapters and skip an empty layout", () => {
  const sections = ["Konta", "Rozgrywka", "Postępy", "Testy"].map(section);
  const allArtworks = Array.from({ length: 120 }, (_, index) => ({
    ...artworks()[index % artworks().length]!,
    title: `Zasób ${index + 1}`,
  }));
  const document = projectBriefResultSchema.parse({
    summary: "Kompletny opis projektu wystarczająco długi do walidacji.",
    designSystem:
      "Spójna paleta barw, typografia i zasady interfejsu dla całego produktu oraz wszystkich kluczowych modułów projektu.",
    sections,
    artworks: allArtworks,
  });

  const file = {
    id: "clw7pz0f70000qzrm2x9a6f1a",
    filename: "dokumentacja.pdf",
    sizeBytes: 1000,
  };
  const visuals = [
    visualsOf({ diagrams: 1 }, "a"),
    null,
    visualsOf({ tables: 1 }, "c"),
    null,
  ];
  const layout = {
    text: { "sections.0.title": "Zmieniony tytuł" },
    style: {},
    hidden: [],
    inserts: [],
  };
  const result = projectBriefEditorResultSchema.parse({
    summary: document.summary,
    document,
    mode: "extended",
    visuals,
    layout,
    file,
    developerFiles: [{ ...file, documentId: "document-id", version: 1, title: "GDD", suffix: "gdd-gameplay" }],
    artworkFiles: allArtworks.map(() => file),
    sectionCount: 4,
    usage: {
      inputTokens: 200,
      outputTokens: 20,
      cachedTokens: 0,
      costMicros: 34_000,
      providerCostMicros: 400,
      imageCostMicros: 33_600,
    },
    citations: [
      { title: "Dokumentacja platformy", url: "https://example.com/docs" },
      { title: "Zasady dostępności", url: "https://example.org/accessibility" },
    ],
    generatedAt: "2026-01-01T00:00:00.000Z",
  });
  const project = { name: "Gra", repository: null };
  assert.equal(result.usage?.providerCostMicros, 400);
  assert.equal(result.developerFiles?.[0]?.documentId, "document-id");
  assert.equal(result.usage?.imageCostMicros, 33_600);
  const artworkBytes = allArtworks.map(() => onePixelPng);

  const stored = projectBriefRenderOptionsFromResult({
    project,
    result,
    artworkBytes,
  });
  assert.equal(stored.projectName, "Gra");
  assert.equal(stored.mode, "extended");
  assert.deepEqual(stored.layout, layout);
  assert.deepEqual(stored.visuals, visuals);
  assert.equal(stored.artworks.length, 120);
  assert.equal(stored.artworks[119]?.title, "Zasób 120");
  assert.equal(stored.artworks[1]?.bytes, onePixelPng);

  assert.equal(
    projectBriefRenderOptionsFromResult({
      project,
      result,
      artworkBytes,
      layout: null,
    }).layout,
    null,
  );
  assert.equal(
    projectBriefRenderOptionsFromResult({
      project,
      result,
      artworkBytes,
      layout: emptyProjectBriefLayout(),
    }).layout,
    null,
  );
  assert.equal(
    projectBriefRenderOptionsFromResult({
      project,
      result: { ...result, layout: undefined },
      artworkBytes,
    }).layout,
    null,
  );

  const edited = {
    ...document,
    sections: [
      ...[document.sections[0]!, document.sections[2]!, document.sections[3]!],
      section("Nowy"),
      section("Dodatkowy"),
    ],
  };
  const aligned = projectBriefRenderOptionsFromResult({
    project,
    result,
    artworkBytes,
    document: edited,
  });
  assert.equal(aligned.sections.length, 5);
  assert.deepEqual(aligned.visuals, [visuals[0], visuals[2], null, null, null]);
});

test("legacy flattened project briefs normalize into editable block-based results without AI calls", () => {
  const document = projectBriefResultSchema.parse({
    summary: "Kompletny opis projektu wystarczająco długi do walidacji.",
    designSystem:
      "Spójna paleta barw, typografia i zasady interfejsu dla całego produktu oraz wszystkich kluczowych modułów projektu.",
    sections: ["Logowanie", "Rozgrywka", "Postępy", "Testy"].map(section),
    artworks: artworks(),
  });
  const file = {
    id: "clw7pz0f70000qzrm2x9a6f1a",
    filename: "dokumentacja.pdf",
    sizeBytes: 1000,
  };
  const legacy = {
    ...document,
    file,
    artworkFiles: document.artworks.map(() => file),
    sectionCount: document.sections.length,
    citations: [
      { title: "Dokumentacja platformy", url: "https://example.com/docs" },
      { title: "Zasady dostępności", url: "https://example.org/accessibility" },
    ],
    generatedAt: "2025-01-01T00:00:00.000Z",
    legacyRenderer: "flat-pdf",
  };

  assert.equal(projectBriefEditorResultSchema.safeParse(legacy).success, false);
  const normalized = normalizeLegacyProjectBriefEditorResult(
    legacy,
    new Date("2025-02-01T00:00:00.000Z"),
  );

  assert.ok(normalized);
  assert.deepEqual(normalized.document, document);
  assert.equal(normalized.editorElements.length, 0);
  assert.equal(normalized.generatedAt, "2025-01-01T00:00:00.000Z");
  assert.equal(normalized.file.id, file.id);
});
