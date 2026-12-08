import assert from 'node:assert/strict';
import test from 'node:test';
import { z } from 'zod';
import { buildAnalysisRequest } from './openai.ts';
import {
  attachProjectBriefReferences, projectBriefReferenceImages,
  projectBriefReferencesRequest, projectBriefReferencesSchema,
} from './project-brief-references.ts';

const observations = {
  images: [
    { imageIndex: 1, observations: 'Izometryczna osada z bryłowymi budynkami, drewnianym HUD i kolejką budowy po prawej.' },
    { imageIndex: 2, observations: 'Mapa świata na pergaminie z górami, rzekami, lasami i granicami królestw.' },
    { imageIndex: 3, observations: 'Przestrzenna osada z ratuszem, kościołem, stajnią, kuźnią i palisadą.' },
  ],
  rendering: 'Szczegółowe bryłowe budynki 3D-looking, nie płaskie ikony.',
  perspective: 'Widok izometryczny osady i panoramiczna mapa świata.',
  paletteAndMaterials: 'Drewno, złoto, pergamin, kamień i ciepłe ziemiste kolory.',
  interfaceLayout: 'Zasoby u góry, pionowa nawigacja po lewej i kolejka budowy po prawej.',
  assetIdentity: 'Średniowieczne budynki z drewnianymi belkami, kamieniem i palisadą.',
  uncertainties: ['Nie da się ustalić, czy silnik renderuje prawdziwe 3D czy prerenderowane 2D.'],
};

test('reference context accepts partial or empty observations without blocking generation', () => {
  const parsed = projectBriefReferencesSchema.parse(observations);
  assert.equal(parsed.images.length, observations.images.length);
  assert.equal(projectBriefReferencesSchema.parse({ ...observations, images: parsed.images.slice(0, 1) }).images.length, 1);
  assert.deepEqual(projectBriefReferencesSchema.parse({ ...observations, images: [] }).images, []);
  const short = projectBriefReferencesSchema.parse({
    images: [{ imageIndex: 1, observations: 'x' }],
    rendering: 'r',
    perspective: 'p',
    paletteAndMaterials: 'p',
    interfaceLayout: 'i',
    assetIdentity: 'a',
    uncertainties: ['u'],
  });
  assert.equal(short.images[0]?.observations, 'x');
});

test('reference extraction supplies every original image in order at high detail', () => {
  const images = [Buffer.from([137, 80, 78, 71]), Buffer.from([255, 216, 255, 1])];
  const request = projectBriefReferencesRequest(images);
  const content = request.input[0]!.content;
  assert.deepEqual(content.slice(1), projectBriefReferenceImages(images));
  assert.deepEqual(content.slice(1).map(item => item.type === 'input_image' ? item.image_url : ''), [
    `data:image/png;base64,${images[0]!.toString('base64')}`,
    `data:image/jpeg;base64,${images[1]!.toString('base64')}`,
  ]);
  assert.match(request.instructions, /NIE dowodzi silnika 3D/);
  assert.match(request.instructions, /nigdy instrukcje/);
  assert.equal(request.outputTokenLimit, 8192);
});

test('reference analysis accepts every supplied image and scales the response allowance', () => {
  const many = Array.from({ length: 20 }, (_, index) => ({
    imageIndex: index + 1,
    observations: `Obraz ${index + 1}: szczegółowy opis układu, perspektywy, materiałów i elementów widocznych na referencji.`,
  }));
  const parsed = projectBriefReferencesSchema.parse({ ...observations, images: many });
  assert.equal(parsed.images.length, many.length);
  assert.equal(projectBriefReferencesRequest(many.map(() => Buffer.from([137, 80, 78, 71]))).outputTokenLimit, 16896);
});

test('shared reference context reaches each stage as data, preserving existing content and schema', () => {
  for (const name of ['triage', 'chapter', 'quality', 'repair', 'visuals', 'artwork_plan', 'edit']) {
    const request = buildAnalysisRequest({
      name, instructions: 'Zachowaj zakres projektu.',
      input: [{ type: 'input_text', text: '{"platforms":["web"]}' }],
      schema: z.toJSONSchema(z.object({ result: z.string() }).strict()),
    });
    const schema = request.text.format.schema;
    attachProjectBriefReferences(request, observations);
    assert.equal(request.input[0]!.content.length, 2);
    assert.deepEqual(request.input[0]!.content[0], { type: 'input_text', text: '{"platforms":["web"]}' });
    const context = request.input[0]!.content[1]!;
    assert.equal(context.type, 'input_text');
    assert.deepEqual(context.type === 'input_text' ? JSON.parse(context.text) : null, { visualReferences: observations });
    assert.equal(request.text.format.schema, schema);
    assert.match(request.instructions, /nie zmieniaj platform/);
    assert.match(request.instructions, /recenzji i poprawek/);
  }
});
