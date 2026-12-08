import { Buffer } from "node:buffer";
import { degrees, PDFDocument } from "pdf-lib";
import { z } from "zod";
import { ApiError } from "../http/errors.ts";

const pageNumberSchema = z.number().int().positive().max(500);

export const projectBriefPdfPageOperationSchema = z.discriminatedUnion(
  "action",
  [
    z
      .object({
        action: z.literal("insertBlankPage"),
        afterPage: z.number().int().min(0).max(500),
      })
      .strict(),
    z
      .object({ action: z.literal("deletePage"), page: pageNumberSchema })
      .strict(),
    z
      .object({ action: z.literal("duplicatePage"), page: pageNumberSchema })
      .strict(),
    z
      .object({
        action: z.literal("rotatePage"),
        page: pageNumberSchema,
        degrees: z.union([z.literal(90), z.literal(180), z.literal(270)]),
      })
      .strict(),
  ],
);

export type ProjectBriefPdfPageOperation = z.infer<
  typeof projectBriefPdfPageOperationSchema
>;

const maximumPageCount = 500;

export async function applyProjectBriefPdfPageOperation(
  source: Buffer,
  operation: ProjectBriefPdfPageOperation,
): Promise<{ pdf: Buffer; pageCount: number }> {
  let pdf: PDFDocument;
  try {
    pdf = await PDFDocument.load(source, { updateMetadata: false });
  } catch {
    throw new ApiError(
      415,
      "PDF_INVALID",
      "Nie można odczytać tego pliku PDF.",
    );
  }

  const pageCount = pdf.getPageCount();
  if (pageCount < 1 || pageCount > maximumPageCount) {
    throw new ApiError(
      422,
      "PDF_PAGE_COUNT_UNSUPPORTED",
      `Obsługiwane są dokumenty zawierające od 1 do ${maximumPageCount} stron.`,
    );
  }

  switch (operation.action) {
    case "insertBlankPage": {
      if (pageCount >= maximumPageCount) {
        throw new ApiError(
          422,
          "PDF_PAGE_LIMIT_REACHED",
          `Dokument może zawierać maksymalnie ${maximumPageCount} stron.`,
        );
      }
      if (operation.afterPage > pageCount) {
        throw invalidPage(operation.afterPage, pageCount);
      }
      const referencePageIndex = Math.min(
        Math.max(operation.afterPage - 1, 0),
        pageCount - 1,
      );
      const { width, height } = pdf.getPage(referencePageIndex).getSize();
      pdf.insertPage(operation.afterPage, [width, height]);
      break;
    }
    case "deletePage": {
      if (operation.page > pageCount) {
        throw invalidPage(operation.page, pageCount);
      }
      if (pageCount === 1) {
        throw new ApiError(
          400,
          "PDF_LAST_PAGE_REQUIRED",
          "Dokument musi zawierać co najmniej jedną stronę.",
        );
      }
      pdf.removePage(operation.page - 1);
      break;
    }
    case "duplicatePage": {
      if (operation.page > pageCount) {
        throw invalidPage(operation.page, pageCount);
      }
      if (pageCount >= maximumPageCount) {
        throw new ApiError(
          422,
          "PDF_PAGE_LIMIT_REACHED",
          `Dokument może zawierać maksymalnie ${maximumPageCount} stron.`,
        );
      }
      const sourcePdf = await PDFDocument.load(source, {
        updateMetadata: false,
      });
      const [copy] = await pdf.copyPages(sourcePdf, [operation.page - 1]);
      if (!copy) {
        throw new ApiError(
          500,
          "PDF_PAGE_COPY_FAILED",
          "Nie udało się skopiować strony PDF.",
        );
      }
      pdf.insertPage(operation.page, copy);
      break;
    }
    case "rotatePage": {
      if (operation.page > pageCount) {
        throw invalidPage(operation.page, pageCount);
      }
      const page = pdf.getPage(operation.page - 1);
      const current = page.getRotation().angle;
      page.setRotation(degrees((current + operation.degrees) % 360));
      break;
    }
  }

  const bytes = await pdf.save();
  return { pdf: Buffer.from(bytes), pageCount: pdf.getPageCount() };
}

function invalidPage(page: number, pageCount: number): ApiError {
  return new ApiError(
    400,
    "PDF_PAGE_INVALID",
    `Strona ${page} nie istnieje. Dokument ma ${pageCount} stron.`,
  );
}
