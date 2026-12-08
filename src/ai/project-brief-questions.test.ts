import assert from "node:assert/strict";
import test from "node:test";
import {
  projectBriefQuestionAnswersSchema,
  projectBriefQuestionsMatch,
  projectBriefQuestionsRequest,
  projectBriefQuestionsSchema,
} from "./project-brief-questions.ts";

const questions = [
  { id: "engine", question: "Jaki silnik gry wybierasz?", options: ["Unreal Engine", "Unity"] },
  { id: "language", question: "Jak chcesz pisać kod?", options: ["C++", "Blueprint"] },
];

test("template validates questions and rejects duplicates and malformed options", () => {
  assert.equal(projectBriefQuestionsSchema.safeParse({ questions }).success, true);
  assert.equal(projectBriefQuestionsSchema.safeParse({ questions: [questions[0], questions[0]] }).success, false);
  assert.equal(projectBriefQuestionsSchema.safeParse({ questions: [questions[0], { ...questions[1], options: ["C++", "c++"] }] }).success, false);
  assert.equal(projectBriefQuestionsSchema.safeParse({ questions: [questions[0]] }).success, false);
});

test("answers must be complete and match the issued questions and project context", () => {
  const questionSetId = "ck12345678901234567890123";
  const filled = { questionSetId, questions: questions.map((question) => ({ ...question, answer: "Inna technologia" })) };
  const answers = projectBriefQuestionAnswersSchema.parse(filled);
  const details = { status: "COMPLETED", response: { questionSetId, fingerprint: "project-a", questions } };
  assert.equal(projectBriefQuestionsMatch(details, answers, "project-a"), true);
  assert.equal(projectBriefQuestionsMatch(details, answers, "project-b"), false);
  assert.equal(projectBriefQuestionsMatch({ ...details, status: "FAILED" }, answers, "project-a"), false);
  assert.equal(projectBriefQuestionsMatch(details, { ...answers, questions: [...answers.questions].reverse() }, "project-a"), false);
  assert.equal(projectBriefQuestionsMatch(details, {
    ...answers, questions: [{ ...answers.questions[0]!, options: ["Podmieniona", "Unity"] }, answers.questions[1]!],
  }, "project-a"), false);
  assert.equal(projectBriefQuestionAnswersSchema.safeParse({ ...filled, questions: [{ ...filled.questions[0], answer: " " }, filled.questions[1]] }).success, false);
});

test("question request sends project context with a bounded schema and output", () => {
  const request = projectBriefQuestionsRequest({
    project: { name: "Gra", description: "Gra strategiczna", brief: "Budowanie osady." },
    survey: { projectType: "computer_game" },
  });
  assert.match(JSON.stringify(request.input), /computer_game/);
  assert.match(request.instructions, /niezaufane/);
  assert.equal(request.text.format.name, "project_brief_questions");
  assert.equal(request.outputTokenLimit, 2048);
});
