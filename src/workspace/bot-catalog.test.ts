import assert from 'node:assert/strict';
import test from 'node:test';
import { parse as parseYaml } from 'yaml';
import {
  botKnowledgeBaseVersion,
  botRoles,
  botSkills,
  generateBotSkillCoverageProfiles,
  getBotCatalog,
  getBotKnowledgePackageIds,
  isUnavailableBotRole,
  isUnavailableBotSkill,
  isUnavailableBotTemplate,
  parseBotAvailabilityOverrides,
  validateBotTemplate,
} from './bot-catalog.ts';
import {
  buildBotSkillKnowledgeContext,
  withBotPracticeMaterial,
  getBotMaterialsCoverage,
  getBotCatalogWithKnowledge,
  validateSkillKnowledgeCoverage,
} from './skill-knowledge.ts';

const configuration = (roleId: string, headSkillId: string, handSkillId: string) => ({
  version: 1 as const,
  knowledgeVersion: botKnowledgeBaseVersion,
  roleId,
  headSkillId,
  handSkillId,
  language: 'pl',
  communicationStyle: 'Rzeczowy',
  autonomy: 'SUPERVISED' as const,
  permissions: [],
  requiredTools: [],
  knowledgePackages: [] as string[],
  avatar: 'smart_toy',
});

test('catalog manifests have unique identifiers and resolve all references', () => {
  const skillIds = botSkills.map(skill => skill.id);
  const roleIds = botRoles.map(role => role.id);
  assert.equal(new Set(skillIds).size, skillIds.length);
  assert.equal(new Set(roleIds).size, roleIds.length);

  for (const role of botRoles) {
    assert.ok(role.compatibleHeadSkills.length > 0);
    assert.ok(role.compatibleHandSkills.length > 0);
    assert.ok(role.requirements.length > 0);
    assert.ok(role.examples.length > 0);
    assert.ok(role.limitations.length > 0);
    assert.ok(role.competencyTests.length > 0);
    for (const id of role.compatibleHeadSkills) {
      assert.equal(botSkills.find(skill => skill.id === id)?.kind, 'HEAD');
    }
    for (const id of role.compatibleHandSkills) {
      const skill = botSkills.find(item => item.id === id);
      assert.equal(skill?.kind, 'HAND');
      assert.ok(skill?.compatibleRoleIds.includes(role.id));
    }
  }
  for (const skill of botSkills) {
    assert.ok(skill.knowledgeTopics.length > 0);
    assert.ok(skill.procedures.length > 0);
    assert.ok(skill.competencyTests.length > 0);
    assert.ok(skill.validation.length > 0);
    for (const roleId of skill.compatibleRoleIds) {
      assert.ok(roleIds.includes(roleId), `${skill.id} references unknown role ${roleId}`);
    }
  }
});

test('role-compatible head and hand combinations satisfy template validation', () => {
  for (const role of botRoles) {
    const hasValidCombination = role.compatibleHeadSkills.some(headSkillId =>
      role.compatibleHandSkills.some(handSkillId =>
        validateBotTemplate(configuration(role.id, headSkillId, handSkillId)).length === 0,
      ),
    );
    assert.ok(hasValidCombination, `Role ${role.id} has no valid skill combination.`);
  }
});

test('generated profiles cover every skill with at most three compatible skills per slot', () => {
  const profiles = generateBotSkillCoverageProfiles();
  const covered = new Set<string>();
  assert.ok(profiles.length > 0);
  for (const profile of profiles) {
    const configuration = {
      roleId: profile.role.id,
      headSkillIds: profile.headSkills.map(skill => skill.id),
      handSkillIds: profile.handSkills.map(skill => skill.id),
    };
    assert.ok(profile.headSkills.length >= 1 && profile.headSkills.length <= 3);
    assert.ok(profile.handSkills.length >= 1 && profile.handSkills.length <= 3);
    assert.deepEqual(validateBotTemplate(configuration), []);
    for (const id of [...configuration.headSkillIds, ...configuration.handSkillIds]) {
      covered.add(id);
    }
  }
  assert.deepEqual([...covered].sort(), botSkills.map(skill => skill.id).sort());
});

test('3D and game-engine roles, skills, and bot templates are unavailable', () => {
  assert.ok(isUnavailableBotRole(botRoles.find(role => role.id === '3d-modeler')!));
  assert.ok(isUnavailableBotRole(botRoles.find(role => role.id === 'game-designer')!));
  assert.ok(isUnavailableBotSkill(botSkills.find(skill => skill.id === 'unity')!));
  assert.ok(isUnavailableBotSkill(botSkills.find(skill => skill.id === '3d-animation')!));
  assert.ok(
    isUnavailableBotTemplate({
      roleId: 'frontend-developer',
      headSkillIds: ['typescript'],
      handSkillIds: ['3d-animation'],
    }),
  );
});

test('unrelated backend roles stay available regardless of their selected category', () => {
  const backend = botRoles.find(role => role.id === 'backend-developer')!;
  assert.equal(isUnavailableBotRole({ ...backend, category: 'Gry i 3D' }), false);
  const csharp = botSkills.find(skill => skill.id === 'csharp')!;
  assert.equal(isUnavailableBotSkill({ ...csharp, category: 'Gry i 3D' }), false);
  assert.equal(isUnavailableBotTemplate({
    roleId: backend.id,
    roleManifest: { ...backend, category: 'Gry i 3D' },
    headSkillIds: ['csharp'],
    handSkillIds: ['backend-api'],
  }), false);
});

test('availability overrides let admins enable or disable individual catalog entries', () => {
  const overrides = parseBotAvailabilityOverrides({
    roles: { '3d-modeler': true, unknown: 'enabled' },
    skills: { unity: true },
    definitions: { 'custom-bot': true },
  });
  assert.deepEqual(overrides.roles, { '3d-modeler': true });
  assert.equal(isUnavailableBotSkill(botSkills.find(skill => skill.id === 'unity')!, overrides), false);
  assert.equal(isUnavailableBotRole(botRoles.find(role => role.id === '3d-modeler')!, overrides), false);
  assert.equal(isUnavailableBotTemplate({
    roleId: '3d-modeler',
    headSkillIds: ['unity'],
    handSkillIds: ['3d-animation'],
  }, [], '', overrides), true);
  assert.equal(isUnavailableBotTemplate({
    roleId: '3d-modeler',
    headSkillIds: ['unity'],
    handSkillIds: ['3d-animation'],
  }, [], '', overrides, 'custom-bot'), false);
});

test('QA testing skill remains available despite a stale disabled override', () => {
  const skill = botSkills.find(item => item.id === 'qa-testing')!;
  const overrides = parseBotAvailabilityOverrides({
    skills: { 'qa-testing': false },
  });

  assert.equal(isUnavailableBotSkill(skill), false);
  assert.equal(isUnavailableBotSkill(skill, overrides), false);
});

test('knowledge packages include each selected skill and legacy single-skill templates remain supported', () => {
  assert.deepEqual(
    getBotKnowledgePackageIds({
      roleId: '3d-modeler',
      headSkillIds: ['blender', 'unreal-engine'],
      handSkillIds: ['low-poly-modeling', 'asset-pipeline'],
    }),
    [
      'role:3d-modeler',
      'skill:blender',
      'skill:unreal-engine',
      'skill:low-poly-modeling',
      'skill:asset-pipeline',
    ],
  );
  assert.deepEqual(
    getBotKnowledgePackageIds({
      roleId: '3d-modeler',
      headSkillId: 'blender',
      handSkillId: 'low-poly-modeling',
    }),
    ['role:3d-modeler', 'skill:blender', 'skill:low-poly-modeling'],
  );
});

test('low-poly modeling requires Blender knowledge and rejects C++', () => {
  assert.deepEqual(
    validateBotTemplate(configuration('3d-modeler', 'blender', 'low-poly-modeling')),
    [],
  );
  assert.match(
    validateBotTemplate(configuration('3d-modeler', 'cpp', 'low-poly-modeling')).join(' '),
    /wymaga wiedzy Blender/,
  );
});

test('catalog API shape contains role and skill manifests without fabricated scores', () => {
  const catalog = getBotCatalog();
  assert.equal(catalog.version, 1);
  assert.equal(catalog.knowledgeBase.skillGuideCount, botSkills.length);
  assert.equal(catalog.knowledgeBase.roleGuideCount, botRoles.length);
  assert.ok(catalog.roles.length >= 30);
  assert.ok(catalog.skills.length >= 30);
  assert.ok(catalog.skills.every(skill => !('qualityScore' in skill)));
});

test('all catalog skills have versioned, source-backed knowledge guides', async () => {
  await validateSkillKnowledgeCoverage();
  const catalog = await getBotCatalogWithKnowledge();
  assert.ok(catalog.skills.every(skill => skill.officialSources.length >= 2));
});

test('selected role and skill guides are assembled into bounded runtime context', async () => {
  const context = await buildBotSkillKnowledgeContext({
    roleId: '3d-modeler',
    headSkillId: 'blender',
    handSkillId: 'low-poly-modeling',
  });
  assert.match(context, /Pakiety: role:3d-modeler, skill:blender, skill:low-poly-modeling/);
  assert.match(context, /Pakiet roli: 3d-modeler · SHA-256 [a-f0-9]{64}/);
  assert.match(context, /Pakiet roli: Modelarz 3D/);
  assert.match(context, /Pakiet skilla: blender · SHA-256 [a-f0-9]{64}/);
  assert.match(context, /Pakiet skilla: low-poly-modeling · SHA-256 [a-f0-9]{64}/);
  assert.match(context, /## Źródła/);
});

test('multi-skill profile loads every selected guide into runtime context', async () => {
  const profile = generateBotSkillCoverageProfiles().find(
    item => item.headSkills.length > 1 && item.handSkills.length > 1,
  );
  assert.ok(profile, 'Expected generated profiles to combine skills per slot.');
  const context = await buildBotSkillKnowledgeContext({
    roleId: profile.role.id,
    headSkillIds: profile.headSkills.map(skill => skill.id),
    handSkillIds: profile.handSkills.map(skill => skill.id),
  });
  for (const skill of [...profile.headSkills, ...profile.handSkills]) {
    assert.match(context, new RegExp(`Pakiet skilla: ${skill.id} · SHA-256`));
  }
  assert.match(context, /role:.*skill:.*skill:.*skill:/);
});

test('materials coverage reflects configured and complete role and skill packages', async () => {
  const complete = configuration('3d-modeler', 'blender', 'low-poly-modeling');
  complete.knowledgePackages = [
    'role:3d-modeler',
    'skill:blender',
    'skill:low-poly-modeling',
  ];
  assert.equal(await getBotMaterialsCoverage(complete), 100);
  assert.equal(await getBotMaterialsCoverage({
    ...complete,
    knowledgePackages: ['role:3d-modeler', 'skill:blender'],
  }), 67);
});

test('invalid legacy templates do not break coverage metrics', async () => {
  const invalidTemplate = {};
  assert.equal(await getBotMaterialsCoverage(invalidTemplate), 0);
  await assert.rejects(
    buildBotSkillKnowledgeContext(invalidTemplate),
    { message: 'BOT_KNOWLEDGE_TEMPLATE_INVALID' },
  );
});

test('every role can resolve its catalog guide and compatible skill packages', async () => {
  for (const role of botRoles) {
    const combination = role.compatibleHeadSkills.flatMap(headSkillId =>
      role.compatibleHandSkills.map(handSkillId => ({ headSkillId, handSkillId })),
    ).find(({ headSkillId, handSkillId }) =>
      validateBotTemplate(configuration(role.id, headSkillId, handSkillId)).length === 0,
    );
    assert.ok(combination, `Role ${role.id} has no compatible guide combination.`);
    const template = withBotPracticeMaterial({
      roleId: role.id,
      headSkillId: combination.headSkillId,
      handSkillId: combination.handSkillId,
    });

    assert.equal(template.documents.length, 1);
    assert.deepEqual(withBotPracticeMaterial(template), template);
    assert.match(template.documents[0]!.text, /Dane ćwiczenia/);
    assert.match(template.documents[0]!.text, /Oczekiwane kontrole/);
    const context = await buildBotSkillKnowledgeContext(template);
    assert.ok(context.includes(`role:${role.id}`), `Role ${role.id} has no runtime guide.`);
    assert.match(context, /Ćwiczenia i sprawdzanie odpowiedzi/);
  }
});

test('official API exercises include a complete contract and boundary cases in runtime context', async () => {
  const profile = generateBotSkillCoverageProfiles().find(item =>
    item.handSkills.some(skill => skill.id === 'backend-api'));
  assert.ok(profile);
  const template = withBotPracticeMaterial({
    roleId: profile.role.id,
    headSkillIds: profile.headSkills.map(skill => skill.id),
    handSkillIds: profile.handSkills.map(skill => skill.id),
  });
  const material = template.documents[0]!.text;
  const yaml = /```yaml\n([\s\S]*?)\n```/.exec(material)?.[1];
  assert.ok(yaml);
  const contract = parseYaml(yaml);
  const post = contract.paths['/v1/orders'].post;
  const body = post.requestBody.content['application/json'].schema;
  assert.deepEqual(body.required, ['quantity']);
  assert.equal(body.additionalProperties, false);
  assert.deepEqual(body.properties.quantity, { type: 'integer', minimum: 1, maximum: 10 });
  assert.deepEqual(Object.keys(post.responses).sort(), ['201', '401', '403', '409', '422']);
  assert.deepEqual(contract.components.responses.Error.content['application/json'].schema.required, ['code', 'message']);
  const context = await buildBotSkillKnowledgeContext(template);
  assert.ok(context.includes(yaml), 'The complete contract must reach the knowledge test.');
  assert.ok(Buffer.byteLength(context) <= 96 * 1024);
});
