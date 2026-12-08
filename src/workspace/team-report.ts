import { existsSync } from 'node:fs';
import PDFDocument from 'pdfkit';
import { ApiError } from '../http/errors.ts';

const regularFont = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf';
const boldFont = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf';

const clean = (value: string) => value.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, '');

function roadmapTitles(value: unknown): string[] {
  if (!Array.isArray(value)) return [];
  return value.flatMap((step) => {
    const title = typeof step === 'object' && step !== null && 'title' in step ? step.title : null;
    return typeof title === 'string' ? [title] : [];
  });
}

export async function renderTeamReportPdf(options: {
  teamName: string;
  description: string;
  projectName: string;
  repository: string | null;
  members: string[];
  roadmap: unknown;
  tasks: { title: string; status: string; priority: string }[];
  generatedAt?: Date;
}): Promise<Buffer> {
  if (!existsSync(regularFont) || !existsSync(boldFont)) {
    throw new ApiError(503, 'PDF_FONT_UNAVAILABLE', 'Brak czcionki wymaganej do wygenerowania czytelnego PDF-a.');
  }
  const chunks: Buffer[] = [];
  return new Promise<Buffer>((resolve, reject) => {
    const doc = new PDFDocument({ size: 'A4', margin: 55 });
    doc.on('data', (chunk: Buffer) => chunks.push(chunk));
    doc.once('error', reject);
    doc.once('end', () => resolve(Buffer.concat(chunks)));
    doc.registerFont('Regular', regularFont);
    doc.registerFont('Bold', boldFont);
    const heading = (text: string) => doc.moveDown(1).font('Bold').fontSize(13).fillColor('#0f172a').text(text);
    const body = (text: string) => doc.moveDown(0.3).font('Regular').fontSize(10).fillColor('#334155').text(clean(text), { lineGap: 3 });
    const list = (items: string[], empty: string) => {
      if (!items.length) return body(empty);
      for (const item of items) body(`• ${item}`);
    };

    doc.font('Bold').fontSize(24).fillColor('#0f172a').text('Raport zespołu AI');
    doc.moveDown(0.4).fontSize(16).fillColor('#1d4ed8').text(clean(options.teamName));
    doc.moveDown(0.3).font('Regular').fontSize(9).fillColor('#475569')
      .text(`Projekt: ${clean(options.projectName)}`)
      .text(`Wygenerowano: ${(options.generatedAt ?? new Date()).toISOString().slice(0, 10)}`);
    if (options.repository) doc.text(`Repozytorium: ${clean(options.repository)}`);
    heading('Opis zespołu');
    body(options.description.trim() || 'Brak opisu.');
    heading(`Skład zespołu (${options.members.length})`);
    list(options.members.map(clean), 'Brak botów w zespole.');
    heading('Road Map');
    list(roadmapTitles(options.roadmap).map(clean), 'Brak etapów Road Map.');
    heading(`Zadania (${options.tasks.length})`);
    list(options.tasks.map((task) => `${clean(task.title)} · ${task.status} · ${task.priority}`), 'Brak zadań.');
    doc.end();
  });
}
