import assert from "node:assert/strict";
import test from "node:test";
import { degrees, PDFDocument } from "pdf-lib";
import {
  applyProjectBriefPdfPageOperation,
  projectBriefPdfPageOperationSchema,
} from "./project-brief-pdf-tools.ts";

async function createPdf(): Promise<Buffer> {
  const pdf = await PDFDocument.create();
  pdf.addPage([612, 792]);
  pdf.addPage([420, 595]).setRotation(degrees(90));
  return Buffer.from(await pdf.save());
}

test("page operations insert blank pages after the selected page with matching dimensions", async () => {
  const result = await applyProjectBriefPdfPageOperation(
    await createPdf(),
    { action: "insertBlankPage", afterPage: 1 },
  );
  const pdf = await PDFDocument.load(result.pdf);

  assert.equal(result.pageCount, 3);
  assert.deepEqual(pdf.getPage(1).getSize(), { width: 612, height: 792 });
  assert.equal(pdf.getPage(2).getRotation().angle, 90);
});

test("page operations duplicate, rotate, and remove only the selected page", async () => {
  const source = await createPdf();
  const duplicated = await applyProjectBriefPdfPageOperation(source, {
    action: "duplicatePage",
    page: 2,
  });
  const duplicatePdf = await PDFDocument.load(duplicated.pdf);

  assert.equal(duplicated.pageCount, 3);
  assert.deepEqual(duplicatePdf.getPage(2).getSize(), {
    width: 420,
    height: 595,
  });
  assert.equal(duplicatePdf.getPage(2).getRotation().angle, 90);

  const rotated = await applyProjectBriefPdfPageOperation(duplicated.pdf, {
    action: "rotatePage",
    page: 2,
    degrees: 90,
  });
  assert.equal((await PDFDocument.load(rotated.pdf)).getPage(1).getRotation().angle, 180);

  const deleted = await applyProjectBriefPdfPageOperation(rotated.pdf, {
    action: "deletePage",
    page: 2,
  });
  assert.equal(deleted.pageCount, 2);
  assert.equal((await PDFDocument.load(deleted.pdf)).getPage(1).getRotation().angle, 90);
});

test("page operations reject deleting the final page and selecting a missing page", async () => {
  const pdf = await PDFDocument.create();
  pdf.addPage();
  const source = Buffer.from(await pdf.save());

  await assert.rejects(
    applyProjectBriefPdfPageOperation(source, {
      action: "deletePage",
      page: 1,
    }),
    /co najmniej jedną stronę/u,
  );
  await assert.rejects(
    applyProjectBriefPdfPageOperation(await createPdf(), {
      action: "rotatePage",
      page: 3,
      degrees: 90,
    }),
    /nie istnieje/u,
  );
  await assert.rejects(
    applyProjectBriefPdfPageOperation(await createPdf(), {
      action: "insertBlankPage",
      afterPage: 3,
    }),
    /nie istnieje/u,
  );
});

test("page operation input rejects unsupported rotations and unsafe page numbers", () => {
  assert.equal(
    projectBriefPdfPageOperationSchema.safeParse({
      action: "rotatePage",
      page: 1,
      degrees: 45,
    }).success,
    false,
  );
  assert.equal(
    projectBriefPdfPageOperationSchema.safeParse({
      action: "deletePage",
      page: 0,
    }).success,
    false,
  );
});
