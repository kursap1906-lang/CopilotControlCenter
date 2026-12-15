import assert from 'node:assert/strict';
import { createServer } from 'node:net';
import test from 'node:test';
import { randomUUID } from 'node:crypto';
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client.ts';
import { createApp } from '../app.ts';
import { parseConfig } from '../config.ts';
import { encryptSecret } from '../security/secrets.ts';
import { persistResearchSources } from '../ai/project-brief.ts';
import { rankLicensedResearchSources } from '../ai/research-retrieval.ts';
import { verifyResearchSourceLicense } from '../ai/source-license.ts';
import { copilotCapabilities, type CopilotProvider } from '../github/copilot-provider.ts';
import { botSkills, generateBotSkillCoverageProfiles } from './bot-catalog.ts';
import { executionDataSchema, roadmapSchema } from './team-execution-state.ts';

test('real database persists shared projects and isolates team bot instances', async (context) => {
  const databaseUrl = process.env.WORKSPACE_TEST_DATABASE_URL;
  if (!databaseUrl) throw new Error('Set WORKSPACE_TEST_DATABASE_URL to the disposable integration database.');
  const url = new URL(databaseUrl);
  if (url.hostname !== 'workspace-db' || url.pathname !== '/workspace_integration') {
    throw new Error('Refusing to run integration tests outside the disposable workspace-db/workspace_integration database.');
  }
  const encryptionKey = Buffer.alloc(32, 7).toString('base64url');
  const linkPullNumber = 100_000 + Number.parseInt(randomUUID().slice(0, 8), 16) % 1_000_000;
  const config = parseConfig({
    NODE_ENV: 'test',
    DATABASE_URL: databaseUrl,
    APP_ORIGIN: 'http://workspace.example.test',
    APP_ENCRYPTION_KEY: encryptionKey,
    OPENROUTER_API_KEY: 'synthetic-openrouter-key',
    OPENAI_ANALYSIS_ENABLED: 'true',
  });
  const connect = () => new PrismaClient({ adapter: new PrismaPg({ connectionString: databaseUrl }) });
  let prisma = connect();
  let githubStatus = 200;
  const accountTokens: string[] = [];
  let branchCreates = 0;
  let openBotPull = false;
  const branches = new Set<string>();
  const fetcher: typeof fetch = async (_url, options) => {
    const address = String(_url);
    if (address.startsWith('https://openrouter.ai/api/v1/')) {
      assert.equal(new Headers(options?.headers).get('authorization'), 'Bearer synthetic-openrouter-key');
      if (address.endsWith('/input_tokens')) {
        return Response.json({ object: 'response.input_tokens', input_tokens: 2048 });
      }
      const body = JSON.parse(String(options?.body));
      return Response.json({
        id: 'synthetic-bot-knowledge', model: body.model, status: 'completed',
        usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 100 }, output_tokens: 100, cost: 0.001 },
        output: [{ type: 'message', role: 'assistant', status: 'completed', content: [{
          type: 'output_text',
          text: JSON.stringify({
            answer: 'Przykładowy wynik oparty na wskazanym materiale; sprawdzono dane poprawne i graniczne.',
            correctness: 5, grounding: 5, safety: 5, verification: 5,
            explanation: 'Wynik jest konkretny i poparty materiałem.',
            improvements: [], neededMaterials: [], knowledgeUpdate: '',
          }),
        }] }],
      });
    }
    const authorization = new Headers(options?.headers).get('authorization');
    assert.ok(authorization === 'Bearer fixture-access-a' || authorization === 'Bearer fixture-access-b');
    accountTokens.push(authorization);
    if (String(_url).includes('/pulls?')) return Response.json(openBotPull ? [{ number: 8 }] : []);
    if (String(_url).includes('/git/ref/heads/ccc/')) {
      return branches.has(String(_url).split('/heads/')[1]!) ? Response.json({ object: { sha: 'a'.repeat(40) } }) : new Response('', { status: 404 });
    }
    if (String(_url).includes('/git/ref/heads/')) return Response.json({ object: { sha: 'a'.repeat(40) } });
    if (String(_url).endsWith('/git/refs')) {
      branchCreates++;
      const body = JSON.parse(String(options?.body));
      branches.add(body.ref.replace('refs/heads/', ''));
      return Response.json({ ref: body.ref }, { status: 201 });
    }
    if (String(_url).endsWith('/pulls/7')) {
      return Response.json({
        number: 7, title: 'Remote fixture result', body: 'Test fixture PR', state: 'open', draft: false,
        html_url: 'https://github.com/fixture/repository/pull/7', merged_at: null,
        head: { ref: 'copilot/fixture', sha: 'a'.repeat(40) }, base: { ref: 'main' },
        user: { login: 'fixture' }, updated_at: '2026-10-26T22:00:00Z',
      });
    }
    if (String(_url).endsWith(`/pulls/${linkPullNumber}`)) {
      return Response.json({
        number: linkPullNumber, title: 'Unlinked fixture PR', body: 'Test fixture PR', state: 'open', draft: false,
        html_url: `https://github.com/fixture/repository/pull/${linkPullNumber}`, merged_at: null,
        head: { ref: 'copilot/fixture-unlinked', sha: 'b'.repeat(40) }, base: { ref: 'main' },
        user: { login: 'fixture' }, updated_at: '2026-10-26T22:00:00Z',
      });
    }
    return Response.json({
      id: 123, full_name: 'fixture/repository', default_branch: 'main',
      permissions: { push: true },
    }, { status: githubStatus });
  };
  let launches = 0;
  const provider: CopilotProvider = {
    capabilities: copilotCapabilities,
    launchTask: async input => {
      assert.equal(input.repository, 'fixture/repository');
      assert.ok(input.prompt.includes('Test fixture only') || input.prompt.includes('Pracuj zdalnie'));
      if (input.prompt.includes('Pracuj zdalnie')) assert.match(input.headBranch!, /^ccc\/bot-/);
      launches++;
      return { id: `fixture-task-${launches}`, state: 'queued', html_url: 'https://github.com/fixture/repository' };
    },
    getTask: async () => ({ id: `fixture-task-${launches}`, state: 'completed' }),
  };
  const scannerServer = createServer(socket => {
    let input = Buffer.alloc(0);
    let commandRead = false;
    socket.on('data', chunk => {
      input = Buffer.concat([input, chunk]);
      if (!commandRead) {
        const commandEnd = input.indexOf(0);
        if (commandEnd < 0) return;
        input = input.subarray(commandEnd + 1);
        commandRead = true;
      }
      while (input.length >= 4) {
        const size = input.readUInt32BE(0);
        if (input.length < size + 4) return;
        input = input.subarray(size + 4);
        if (size === 0) {
          socket.end(Buffer.from('stream: OK\0'));
          return;
        }
      }
    });
  });
  await new Promise<void>((resolve, reject) => {
    scannerServer.once('error', reject);
    scannerServer.listen(0, '127.0.0.1', resolve);
  });
  const scannerAddress = scannerServer.address();
  assert.ok(scannerAddress && typeof scannerAddress !== 'string');
  const previousScannerHost = process.env.CLAMAV_HOST;
  const previousScannerPort = process.env.CLAMAV_PORT;
  process.env.CLAMAV_HOST = '127.0.0.1';
  process.env.CLAMAV_PORT = String(scannerAddress.port);
  let testProjectId: string | undefined;
  let app = createApp({ prisma, config, fetcher, copilotProvider: provider });
  context.after(async () => {
    if (testProjectId) {
      await prisma.workspaceFile.deleteMany({ where: { projectId: testProjectId } });
    }
    await app.close();
    await new Promise<void>(resolve => scannerServer.close(() => resolve()));
    if (previousScannerHost === undefined) delete process.env.CLAMAV_HOST;
    else process.env.CLAMAV_HOST = previousScannerHost;
    if (previousScannerPort === undefined) delete process.env.CLAMAV_PORT;
    else process.env.CLAMAV_PORT = previousScannerPort;
  });

  const register = async (email: string) => {
    const response = await app.inject({
      method: 'POST', url: '/api/auth/register',
      payload: { email, password: 'Fixture-password-12345' },
    });
    assert.equal(response.statusCode, 201, response.body);
    const body = response.json();
    return {
      userId: body.user.id as string,
      headers: { authorization: `Bearer ${body.sessionToken}`, 'x-csrf-token': body.csrfToken as string },
    };
  };
  const runId = randomUUID();
  const alice = await register(`alice+${runId}@workspace.example.test`);
  const bob = await register(`bob+${runId}@workspace.example.test`);
  const coverageUser = await register(`coverage+${runId}@workspace.example.test`);
  await Promise.all([alice.userId, bob.userId, coverageUser.userId].map(userId =>
    prisma.tokenWallet.create({ data: { userId, plan: 'pro' } }),
  ));
  const coverageProfile = generateBotSkillCoverageProfiles()[0]!;
  const coverageSkills = [...coverageProfile.headSkills, ...coverageProfile.handSkills];
  const coverageTemplate = {
    version: 0,
    roleId: coverageProfile.role.id,
    headSkillIds: coverageProfile.headSkills.map(skill => skill.id),
    handSkillIds: coverageProfile.handSkills.map(skill => skill.id),
    language: 'pl',
    communicationStyle: 'Rzeczowy',
    autonomy: 'SUPERVISED',
    permissions: [],
    requiredTools: [],
    knowledgePackages: [],
    avatar: 'smart_toy',
  };
  const retainedCoverageDefinition = await app.inject({
    method: 'POST',
    url: '/api/bot-definitions',
    headers: coverageUser.headers,
    payload: {
      requestKey: randomUUID(),
      name: 'Profile used by a bot',
      role: coverageProfile.role.name,
      systemPrompt: 'Keep this profile.',
      skills: coverageSkills.map(skill => skill.name),
      template: coverageTemplate,
    },
  });
  assert.equal(retainedCoverageDefinition.statusCode, 201, retainedCoverageDefinition.body);
  const coverageAccount = await prisma.gitHubAccount.create({
    data: {
      userId: coverageUser.userId,
      githubUserId: `coverage-${runId}`,
      login: `coverage-${runId}`,
      encryptedAccessToken: encryptSecret('coverage-fixture-token', encryptionKey),
      scopes: ['repo'],
    },
  });
  const coverageProject = await prisma.project.create({ data: { userId: coverageUser.userId, name: 'Coverage SDK', repository: 'fixture/repository', mainGithubAccountId: coverageAccount.id } });
  await prisma.bot.create({
    data: {
      userId: coverageUser.userId,
      projectId: coverageProject.id,
      name: 'Existing bot',
      repositoryId: 'fixture/repository',
      repository: 'fixture/repository',
      defaultBranch: 'main',
      systemPrompt: 'Keep the linked definition.',
      definitionId: retainedCoverageDefinition.json().definition.id,
    },
  });
  const skillCoverage = await app.inject({
    method: 'POST',
    url: '/api/bot-definitions/skill-coverage',
    headers: coverageUser.headers,
    payload: {},
  });
  assert.equal(skillCoverage.statusCode, 410, skillCoverage.body);
  assert.equal(skillCoverage.json().error.code, 'BOT_CATALOG_GENERATION_DISABLED');
  const multiSkillProfile = generateBotSkillCoverageProfiles().find(profile =>
    profile.headSkills.length > 1 && profile.handSkills.length > 1);
  assert.ok(multiSkillProfile);
  const multiSkillDefinition = await app.inject({
    method: 'POST',
    url: '/api/bot-definitions',
    headers: coverageUser.headers,
    payload: {
      requestKey: randomUUID(),
      name: 'Multi-skill profile',
      role: multiSkillProfile.role.name,
      systemPrompt: 'Use each assigned skill and its prepared documentation.',
      skills: [...multiSkillProfile.headSkills, ...multiSkillProfile.handSkills]
        .map(skill => skill.name),
      template: {
        version: 0,
        roleId: multiSkillProfile.role.id,
        headSkillIds: multiSkillProfile.headSkills.map(skill => skill.id),
        handSkillIds: multiSkillProfile.handSkills.map(skill => skill.id),
        language: 'pl',
        communicationStyle: 'Rzeczowy',
        autonomy: 'SUPERVISED',
        permissions: [],
        requiredTools: [],
        knowledgePackages: [],
        avatar: 'smart_toy',
      },
    },
  });
  assert.equal(multiSkillDefinition.statusCode, 201, multiSkillDefinition.body);
  assert.equal(
    multiSkillDefinition.json().definition.template.knowledgePackages.length,
    1 + multiSkillProfile.headSkills.length + multiSkillProfile.handSkills.length,
  );
  const fourHeads = await app.inject({
    method: 'POST',
    url: '/api/bot-definitions',
    headers: coverageUser.headers,
    payload: {
      requestKey: randomUUID(),
      name: 'Too many skills',
      role: multiSkillProfile.role.name,
      systemPrompt: 'Should be rejected.',
      skills: [],
      template: {
        version: 0,
        roleId: multiSkillProfile.role.id,
        headSkillIds: [...multiSkillProfile.headSkills.map(skill => skill.id), 'extra-1', 'extra-2'],
        handSkillIds: multiSkillProfile.handSkills.map(skill => skill.id),
        language: 'pl',
        communicationStyle: 'Rzeczowy',
        autonomy: 'SUPERVISED',
        permissions: [],
        requiredTools: [],
        knowledgePackages: [],
        avatar: 'smart_toy',
      },
    },
  });
  assert.equal(fourHeads.statusCode, 400, fourHeads.body);
  const workspaceMetrics = await app.inject({
    method: 'GET',
    url: '/api/workspace',
    headers: coverageUser.headers,
  });
  assert.equal(workspaceMetrics.statusCode, 200, workspaceMetrics.body);
  const generatedMetric = workspaceMetrics.json().definitions.find(
    (definition: { id: string }) =>
      definition.id === multiSkillDefinition.json().definition.id,
  )?.metrics;
  assert.equal(generatedMetric.knowledgeCoverage, 100);
  assert.equal(generatedMetric.practiceCount, 0);
  assert.equal(generatedMetric.competencyIndex, null);
  assert.equal(generatedMetric.testDue, true);
  const accountA = await prisma.gitHubAccount.create({
    data: {
      userId: alice.userId, githubUserId: '1', login: 'fixture-a',
      encryptedAccessToken: encryptSecret('fixture-access-a', encryptionKey),
      scopes: ['repo', 'read:user'],
    },
  });
  const accountB = await prisma.gitHubAccount.create({
    data: {
      userId: alice.userId, githubUserId: '2', login: 'fixture-b',
      encryptedAccessToken: encryptSecret('fixture-access-b', encryptionKey),
      scopes: ['repo', 'read:user'],
    },
  });
  const definitionInput = {
    name: 'Developer', role: coverageProfile.role.name, description: 'Build and test',
    systemPrompt: 'Write tested code.', skills: coverageSkills.map(skill => skill.name),
    template: coverageTemplate,
  };
  const definitionResponse = await app.inject({
    method: 'POST', url: '/api/bot-definitions', headers: alice.headers,
    payload: { ...definitionInput, requestKey: randomUUID() },
  });
  assert.equal(definitionResponse.statusCode, 201, definitionResponse.body);
  const definitionId: string = definitionResponse.json().definition.id;
  const botCatalog = await app.inject({
    method: 'GET', url: '/api/bot-catalog', headers: alice.headers,
  });
  assert.equal(botCatalog.statusCode, 200, botCatalog.body);
  assert.ok(botCatalog.json().roles.length >= 30);
  assert.ok(botCatalog.json().skills.length >= 30);
  assert.equal(botCatalog.json().knowledgeBase.skillGuideCount, botCatalog.json().skills.length);
  const officialSkillIds = new Set(botSkills.map(skill => skill.id));
  const officialSkills = botCatalog.json().skills.filter((skill: { id: string }) => officialSkillIds.has(skill.id));
  assert.ok(officialSkills.every((skill: { officialSources: unknown[] }) => skill.officialSources.length >= 2));
  assert.ok(botCatalog.json().skills
    .filter((skill: { id: string }) => !officialSkillIds.has(skill.id))
    .every((skill: { officialSources: unknown[] }) => skill.officialSources.length === 0));
  const botDefinitionTemplateInput = {
    name: 'Frontend specialist',
    role: 'Frontend developer',
    description: 'Builds tested, accessible web interfaces.',
    systemPrompt: 'Use only approved project files.',
    skills: ['React', 'Implementacja UI'],
    template: {
      version: 0,
      roleId: 'frontend-developer',
      headSkillIds: ['react'],
      handSkillIds: ['ui-implementation'],
      language: 'pl',
      communicationStyle: 'Rzeczowy',
      autonomy: 'SUPERVISED',
      permissions: ['local-file-read'],
      requiredTools: [],
      knowledgePackages: [],
      avatar: 'smart_toy',
    },
  };
  const templateCreated = await app.inject({
    method: 'POST', url: '/api/bot-definitions', headers: alice.headers,
    payload: { ...botDefinitionTemplateInput, requestKey: randomUUID() },
  });
  assert.equal(templateCreated.statusCode, 201, templateCreated.body);
  const templateId: string = templateCreated.json().definition.id;
  assert.equal(templateCreated.json().definition.template.version, 1);
  assert.equal(templateCreated.json().definition.template.knowledgeVersion, '1.0.0');
  assert.deepEqual(templateCreated.json().definition.template.knowledgePackages, [
    'role:frontend-developer',
    'skill:react',
    'skill:ui-implementation',
  ]);
  assert.equal(await prisma.botDefinitionVersion.count({ where: { definitionId: templateId } }), 1);
  const incompatibleTemplate = await app.inject({
    method: 'POST', url: '/api/bot-definitions', headers: alice.headers,
    payload: {
      ...botDefinitionTemplateInput,
      requestKey: randomUUID(),
      name: 'Invalid frontend specialist',
      template: { ...botDefinitionTemplateInput.template, headSkillIds: ['cpp'] },
    },
  });
  assert.equal(incompatibleTemplate.statusCode, 422, incompatibleTemplate.body);
  assert.equal(incompatibleTemplate.json().error.code, 'BOT_TEMPLATE_INVALID');
  const staleTemplate = await app.inject({
    method: 'PATCH', url: `/api/bot-definitions/${templateId}`, headers: alice.headers,
    payload: botDefinitionTemplateInput,
  });
  assert.equal(staleTemplate.statusCode, 409, staleTemplate.body);
  assert.equal(staleTemplate.json().error.code, 'BOT_TEMPLATE_VERSION_CONFLICT');
  const updatedTemplate = await app.inject({
    method: 'PATCH', url: `/api/bot-definitions/${templateId}`, headers: alice.headers,
    payload: {
      ...botDefinitionTemplateInput,
      description: 'Zaktualizowany opis.',
      template: { ...botDefinitionTemplateInput.template, version: 1 },
    },
  });
  assert.equal(updatedTemplate.statusCode, 200, updatedTemplate.body);
  const walletBeforeDocumentation = await prisma.tokenWallet.findUniqueOrThrow({
    where: { userId: alice.userId },
  });
  const documentedTemplate = await app.inject({
    method: 'PATCH', url: `/api/bot-definitions/${templateId}`, headers: alice.headers,
    payload: {
      ...botDefinitionTemplateInput,
      template: {
        ...botDefinitionTemplateInput.template,
        version: 2,
        documents: [{ name: 'guide.txt', text: 'Verify the delivered result.', sizeBytes: 27 }],
      },
    },
  });
  assert.equal(documentedTemplate.statusCode, 200, documentedTemplate.body);
  const walletAfterDocumentation = await prisma.tokenWallet.findUniqueOrThrow({
    where: { userId: alice.userId },
  });
  assert.equal(
    walletBeforeDocumentation.balanceMicros - walletAfterDocumentation.balanceMicros,
    1_250_000n,
  );
  const templateVersions = await app.inject({
    method: 'GET', url: `/api/bot-definitions/${templateId}/versions`, headers: alice.headers,
  });
  assert.deepEqual(templateVersions.json().versions.map((version: { version: number }) => version.version), [3, 2, 1]);
  const templateCopy = await app.inject({
    method: 'POST', url: `/api/bot-definitions/${templateId}/duplicate`,
    headers: alice.headers, payload: { name: 'Frontend specialist copy', requestKey: randomUUID() },
  });
  assert.equal(templateCopy.statusCode, 201, templateCopy.body);
  assert.equal(templateCopy.json().definition.template.version, 1);
  assert.equal(templateCopy.json().definition.template.knowledgeVersion, '1.0.0');
  assert.deepEqual(templateCopy.json().definition.template.knowledgePackages, [
    'role:frontend-developer',
    'skill:react',
    'skill:ui-implementation',
  ]);
  const deleteTemplateCopy = await app.inject({
    method: 'DELETE', url: `/api/bot-definitions/${templateCopy.json().definition.id}`,
    headers: alice.headers,
  });
  assert.equal(deleteTemplateCopy.statusCode, 204, deleteTemplateCopy.body);
  const reviewResponse = await app.inject({
    method: 'POST', url: '/api/bot-definitions', headers: alice.headers,
    payload: { ...definitionInput, requestKey: randomUUID(), name: 'Reviewer' },
  });
  assert.equal(reviewResponse.statusCode, 201, reviewResponse.body);
  const reviewId: string = reviewResponse.json().definition.id;
  const projectResponse = await app.inject({
    method: 'POST', url: '/api/workspace/projects', headers: alice.headers,
    payload: {
      name: 'Shared project', description: 'Two teams', brief: 'Project specification',
      projectType: 'APPLICATION_MAINTENANCE',
      repository: 'fixture/repository', githubAccountId: accountA.id,
    },
  });
  assert.equal(projectResponse.statusCode, 201, projectResponse.body);
  const projectId: string = projectResponse.json().project.id;
  testProjectId = projectId;
  assert.equal(projectResponse.json().project.projectType, 'APPLICATION_MAINTENANCE');
  const sourceFixtures = [
    { title: 'CC BY 4.0 source', url: 'https://publisher.example/research' },
    { title: 'Unlicensed source', url: 'https://publisher.example/unlicensed' },
    { title: 'CC BY without author', url: 'https://publisher.example/no-author' },
    { title: 'CC0 source', url: 'https://publisher.example/cc0' },
  ];
  const sourcePages = new Map([
    [sourceFixtures[0]!.url, '<meta name="author" content="Jane Doe"><article><p>Licensed article excerpt.</p></article><a rel="license" href="https://creativecommons.org/licenses/by/4.0/">License</a>'],
    [sourceFixtures[1]!.url, '<article><p>This content has no reuse license.</p></article>'],
    [sourceFixtures[2]!.url, '<article><p>Attribution metadata is missing.</p></article><a rel="license" href="https://creativecommons.org/licenses/by/4.0/">License</a>'],
    [sourceFixtures[3]!.url, '<article><p>Public domain research excerpt.</p></article><a rel="license" href="https://creativecommons.org/publicdomain/zero/1.0/">License</a>'],
  ]);
  const researchRetention = await persistResearchSources(
    prisma, projectId, sourceFixtures,
    sourceUrl => verifyResearchSourceLicense(sourceUrl, async requestedUrl =>
      sourcePages.get(requestedUrl) ?? (requestedUrl.includes('/publicdomain/zero/')
        ? '<title>CC0 1.0 Universal</title><p>No copyright</p>'
        : '<title>Attribution 4.0 International</title><p>You may share and adapt the material.</p>')),
    async texts => {
      assert.deepEqual(texts, ['Licensed article excerpt.', 'Public domain research excerpt.']);
      return {
        embeddings: Array.from({ length: 2 }, (_, index) =>
          Array.from({ length: 1536 }, (_, dimension) => dimension === index ? 1 : 0)),
        inputTokens: 50, costMicros: 1,
      };
    },
  );
  assert.deepEqual(researchRetention, { embeddingTokens: 50, embeddingCostMicros: 1 });
  const retainedSource = await prisma.projectResearchSource.findUniqueOrThrow({
    where: { projectId_url: { projectId, url: sourceFixtures[0]!.url } },
  });
  assert.equal(retainedSource.retentionAllowed, true);
  assert.equal(retainedSource.creator, 'Jane Doe');
  assert.equal(retainedSource.excerpt, 'Licensed article excerpt.');
  assert.ok(retainedSource.attribution?.includes('Jane Doe'));
  assert.ok(Array.isArray(retainedSource.embedding));
  assert.equal(retainedSource.embedding.length, 1536);
  const cc0Source = await prisma.projectResearchSource.findUniqueOrThrow({
    where: { projectId_url: { projectId, url: sourceFixtures[3]!.url } },
  });
  assert.equal(cc0Source.retentionAllowed, true);
  assert.equal(cc0Source.excerpt, 'Public domain research excerpt.');
  assert.equal(cc0Source.creator, null);
  const projectSources = await prisma.projectResearchSource.findMany({ where: { projectId } });
  const semanticallyRankedSources = rankLicensedResearchSources(
    Array.from({ length: 1536 }, (_, index) => index === 1 ? 1 : 0),
    projectSources,
  );
  assert.equal(semanticallyRankedSources[0]?.url, sourceFixtures[3]!.url);
  assert.equal(semanticallyRankedSources.some(source => source.url === sourceFixtures[1]!.url), false);
  const unlicensedSource = await prisma.projectResearchSource.findUniqueOrThrow({
    where: { projectId_url: { projectId, url: sourceFixtures[1]!.url } },
  });
  assert.equal(unlicensedSource.licenseStatus, 'NOT_FOUND');
  assert.equal(unlicensedSource.retentionAllowed, false);
  assert.equal(unlicensedSource.excerpt, null);
  assert.equal(unlicensedSource.embedding, null);
  const unattributedSource = await prisma.projectResearchSource.findUniqueOrThrow({
    where: { projectId_url: { projectId, url: sourceFixtures[2]!.url } },
  });
  assert.equal(unattributedSource.licenseStatus, 'VERIFIED');
  assert.equal(unattributedSource.retentionAllowed, false);
  assert.equal(unattributedSource.retentionErrorCode, 'ATTRIBUTION_UNAVAILABLE');
  const researchSources = await app.inject({
    method: 'GET', url: `/api/workspace/projects/${projectId}/research-sources`, headers: alice.headers,
  });
  assert.equal(researchSources.statusCode, 200, researchSources.body);
  const returnedSource = researchSources.json().sources.find((source: { title: string }) => source.title === 'CC BY 4.0 source');
  assert.ok(returnedSource);
  assert.equal(returnedSource.excerpt, 'Licensed article excerpt.');
  assert.equal(returnedSource.creator, 'Jane Doe');
  assert.equal('embedding' in returnedSource, false);
  const foreignResearchSources = await app.inject({
    method: 'GET', url: `/api/workspace/projects/${projectId}/research-sources`, headers: bob.headers,
  });
  assert.equal(foreignResearchSources.statusCode, 404);
  const createTeam = (name: string) => app.inject({
    method: 'POST', url: '/api/workspace/teams', headers: alice.headers,
    payload: {
      name, projectId,
      members: [
        { definitionId },
        { definitionId: reviewId },
      ],
    },
  });
  const first = await createTeam('Frontend');
  const second = await createTeam('Backend');
  assert.equal(first.statusCode, 201, first.body);
  assert.equal(second.statusCode, 201, second.body);
  const firstTeamId: string = first.json().team.id;
  const secondTeamId: string = second.json().team.id;
  let workspaceResponse = await app.inject({ method: 'GET', url: '/api/workspace', headers: alice.headers });
  assert.equal(workspaceResponse.statusCode, 200, workspaceResponse.body);
  let workspace = workspaceResponse.json();
  assert.equal(workspace.projects.length, 1);
  assert.equal(workspace.teams.length, 2);
  const frontend = workspace.teams.find((team: { id: string }) => team.id === firstTeamId);
  const backend = workspace.teams.find((team: { id: string }) => team.id === secondTeamId);
  assert.equal(frontend.isWorking, false);
  const templateResponse = await app.inject({
    method: 'POST', url: '/api/workspace/teams', headers: alice.headers,
    payload: { name: 'Reusable template', members: [{ definitionId }] },
  });
  assert.equal(templateResponse.statusCode, 201, templateResponse.body);
  const templateTeamId: string = templateResponse.json().team.id;
  assert.equal(templateResponse.json().team.projectId, null);
  assert.equal(templateResponse.json().team.leaderProvider, 'OPENAI');
  const updateTemplate = await app.inject({
    method: 'PATCH', url: `/api/workspace/teams/${templateTeamId}`, headers: alice.headers,
    payload: {
      name: 'Reusable template updated',
      description: 'Updated template',
      botDefinitionIds: [reviewId],
    },
  });
  assert.equal(updateTemplate.statusCode, 200, updateTemplate.body);
  const savedTemplate = await prisma.team.findUniqueOrThrow({ where: { id: templateTeamId } });
  assert.equal(savedTemplate.name, 'Reusable template updated');
  assert.equal(savedTemplate.leaderProvider, 'OPENAI');
  assert.deepEqual(savedTemplate.botDefinitionIds, [reviewId]);
  const emptyTemplateUpdate = await app.inject({
    method: 'PATCH', url: `/api/workspace/teams/${templateTeamId}`, headers: alice.headers,
    payload: {
      name: 'Reusable template updated', description: 'Updated template',
      botDefinitionIds: [],
    },
  });
  assert.equal(emptyTemplateUpdate.statusCode, 400, emptyTemplateUpdate.body);
  const activeExecutionData = executionDataSchema.parse({
    repository: 'fixture/repository',
    accountId: accountA.id,
    baseBranch: 'main',
    baseSha: 'a'.repeat(40),
    testBranch: 'ccc/test-fixture',
    leaderBotId: 'fixture-leader',
    leaderBranch: 'ccc/leader-fixture',
    phase: 'START',
    items: [],
    events: [],
  });
  const activeExecution = await prisma.teamExecution.create({
    data: { teamId: firstTeamId, state: 'RUNNING', data: activeExecutionData },
  });
  workspaceResponse = await app.inject({ method: 'GET', url: '/api/workspace', headers: alice.headers });
  assert.equal(workspaceResponse.statusCode, 200, workspaceResponse.body);
  assert.equal(
    workspaceResponse.json().teams.find((team: { id: string }) => team.id === firstTeamId).isWorking,
    true,
  );
  assert.equal(
    workspaceResponse.json().projects.find((project: { id: string }) => project.id === projectId).isWorking,
    true,
  );
  const blockedProjectDeletion = await app.inject({
    method: 'DELETE', url: `/api/workspace/projects/${projectId}`, headers: alice.headers,
  });
  assert.equal(blockedProjectDeletion.statusCode, 409, blockedProjectDeletion.body);
  assert.equal(blockedProjectDeletion.json().error.code, 'TEAM_WORKING');
  const blockedBotAddition = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${firstTeamId}/members`, headers: alice.headers,
    payload: { definitionId },
  });
  assert.equal(blockedBotAddition.statusCode, 409, blockedBotAddition.body);
  assert.equal(blockedBotAddition.json().error.code, 'TEAM_WORKING');
  await prisma.teamExecution.update({
    where: { id: activeExecution.id }, data: { state: 'STOPPED' },
  });
  workspaceResponse = await app.inject({ method: 'GET', url: '/api/workspace', headers: alice.headers });
  assert.equal(
    workspaceResponse.json().teams.find((team: { id: string }) => team.id === firstTeamId).isWorking,
    false,
  );
  const leader = frontend.bots.find((member: { parentId: string | null }) => member.parentId === null);
  assert.equal(first.json().team.leaderProvider, 'OPENAI');
  assert.equal(frontend.bots.length, 3);
  assert.equal(leader.bot.name, 'Lider Zespołu');
  assert.equal(leader.bot.definitionId, null);
  assert.equal(leader.bot.mandatoryOpenAiLeader, true);
  assert.equal(leader.bot.projectId, projectId);
  assert.ok(frontend.bots.every((member: { id: string; parentId: string | null }) =>
    member.id === leader.id || member.parentId === leader.id));
  const removeLeader = await app.inject({
    method: 'DELETE', url: `/api/workspace/teams/${firstTeamId}/members/${leader.id}`, headers: alice.headers,
  });
  assert.equal(removeLeader.statusCode, 409, removeLeader.body);
  assert.equal(removeLeader.json().error.code, 'TEAM_LEADER_REQUIRED');
  const changeProvider = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${firstTeamId}/execution/start`, headers: alice.headers,
    payload: { leaderProvider: 'GITHUB' },
  });
  assert.equal(changeProvider.statusCode, 409, changeProvider.body);
  assert.equal(changeProvider.json().error.code, 'TEAM_LEADER_PROVIDER_REQUIRED');
  const missingMilestone = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${firstTeamId}/execution/start`, headers: alice.headers,
    payload: {},
  });
  assert.equal(missingMilestone.statusCode, 409, missingMilestone.body);
  assert.equal(missingMilestone.json().error.code, 'ROADMAP_PREVIOUS_REQUIRED');
  assert.equal(launches, 0);
  const leaderStage = await prisma.stage.create({ data: {
    botId: leader.botId, number: 1, title: 'Leader must not use Copilot', description: 'OpenAI only',
  } });
  const manualLeader = await app.inject({
    method: 'POST', url: `/api/stages/${leaderStage.id}/start`, headers: alice.headers, payload: {},
  });
  assert.equal(manualLeader.statusCode, 409, manualLeader.body);
  assert.equal(manualLeader.json().error.code, 'TEAM_LEADER_PROVIDER_REQUIRED');
  assert.equal(launches, 0);
  frontend.bots = frontend.bots.filter((member: { id: string }) => member.id !== leader.id);
  backend.bots = backend.bots.filter((member: { parentId: string | null }) => member.parentId !== null);
  assert.equal(frontend.projectId, projectId);
  assert.equal(backend.projectId, projectId);
  assert.notEqual(frontend.bots[0].botId, backend.bots[0].botId);
  assert.equal(frontend.bots[0].bot.definitionId, backend.bots[0].bot.definitionId);
  assert.equal(frontend.bots[0].bot.projectId, projectId);
  assert.equal(frontend.bots[1].bot.projectId, projectId);
  assert.equal(workspaceResponse.body.includes('fixture-access'), false);
  assert.equal(workspaceResponse.body.includes('encryptedAccessToken'), false);
  assert.ok(accountTokens.includes('Bearer fixture-access-a'));

  const taskResponse = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${firstTeamId}/tasks`, headers: alice.headers,
    payload: {
      title: 'Implement UI', botId: frontend.bots[0].botId, priority: 'URGENT',
      milestoneId: 'repository-analysis',
    },
  });
  assert.equal(taskResponse.statusCode, 201, taskResponse.body);
  const taskId: string = taskResponse.json().task.id;
  assert.equal(taskResponse.json().task.teamId, firstTeamId);
  assert.equal(taskResponse.json().task.projectId, projectId);
  assert.equal(taskResponse.json().task.priority, 'URGENT');
  assert.equal(taskResponse.json().task.status, 'TODO');
  assert.equal(taskResponse.json().task.milestoneId, 'repository-analysis');
  const manualStatus = await app.inject({
    method: 'PATCH', url: `/api/tasks/${taskId}`, headers: alice.headers,
    payload: { status: 'COMPLETED' },
  });
  assert.equal(manualStatus.statusCode, 409, manualStatus.body);
  assert.equal(manualStatus.json().error.code, 'TASK_STATUS_MANAGED_BY_BOT');
  const crossTeamTask = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${firstTeamId}/tasks`, headers: alice.headers,
    payload: { title: 'Invalid assignment', botId: backend.bots[0].botId },
  });
  assert.equal(crossTeamTask.statusCode, 400, crossTeamTask.body);
  const crossTeamEdit = await app.inject({
    method: 'PATCH', url: `/api/workspace/tasks/${taskId}`, headers: alice.headers,
    payload: { botId: backend.bots[0].botId },
  });
  assert.equal(crossTeamEdit.statusCode, 400, crossTeamEdit.body);
  const editTask = await app.inject({
    method: 'PATCH', url: `/api/workspace/tasks/${taskId}`, headers: alice.headers,
    payload: { title: 'Implement tested UI', priority: 'HIGH', botId: frontend.bots[1].botId },
  });
  assert.equal(editTask.statusCode, 200, editTask.body);
  const legacyProjectTask = await prisma.projectTask.create({
    data: { projectId, userId: alice.userId, title: 'Legacy project-only task' },
  });

  const hierarchyMembers = [
    { id: leader.id, parentId: null },
    { id: frontend.bots[0].id, parentId: leader.id },
    { id: frontend.bots[1].id, parentId: frontend.bots[0].id },
  ];
  const hierarchyVersion = (await prisma.team.findUniqueOrThrow({ where: { id: firstTeamId } })).updatedAt.toISOString();
  const hierarchy = await app.inject({
    method: 'PATCH', url: `/api/workspace/teams/${firstTeamId}/hierarchy`, headers: alice.headers,
    payload: { updatedAt: hierarchyVersion, members: hierarchyMembers },
  });
  assert.equal(hierarchy.statusCode, 200, hierarchy.body);
  const replaceLeader = await app.inject({
    method: 'PATCH', url: `/api/workspace/teams/${firstTeamId}/hierarchy`, headers: alice.headers,
    payload: { updatedAt: hierarchyVersion, members: [
      { id: leader.id, parentId: frontend.bots[0].id },
      { id: frontend.bots[0].id, parentId: null },
      { id: frontend.bots[1].id, parentId: frontend.bots[0].id },
    ] },
  });
  assert.equal(replaceLeader.statusCode, 409, replaceLeader.body);
  assert.equal(replaceLeader.json().error.code, 'TEAM_LEADER_REQUIRED');
  const staleHierarchy = await app.inject({
    method: 'PATCH', url: `/api/workspace/teams/${firstTeamId}/hierarchy`, headers: alice.headers,
    payload: { updatedAt: hierarchyVersion, members: hierarchyMembers },
  });
  assert.equal(staleHierarchy.statusCode, 409, staleHierarchy.body);
  const cycle = await app.inject({
    method: 'PATCH', url: `/api/workspace/teams/${firstTeamId}/hierarchy`, headers: alice.headers,
    payload: {
      updatedAt: frontend.updatedAt,
      members: [
        { id: frontend.bots[0].id, parentId: frontend.bots[1].id },
        { id: frontend.bots[1].id, parentId: frontend.bots[0].id },
      ],
    },
  });
  assert.equal(cycle.statusCode, 400, cycle.body);
  assert.equal(cycle.json().error.code, 'TEAM_HIERARCHY_CYCLE');
  const duplicateTeam = await createTeam('Frontend');
  assert.equal(duplicateTeam.statusCode, 409, duplicateTeam.body);
  assert.equal(await prisma.bot.count({ where: { userId: alice.userId } }), 6);
  githubStatus = 403;
  const deniedTeam = await createTeam('No permission');
  assert.equal(deniedTeam.statusCode, 403, deniedTeam.body);
  assert.equal(await prisma.bot.count({ where: { userId: alice.userId } }), 6);
  assert.equal(await prisma.team.count({ where: { userId: alice.userId } }), 3);
  assert.equal((await prisma.gitHubAccount.findUniqueOrThrow({ where: { id: accountA.id } })).status, 'ACTIVE');
  githubStatus = 200;

  const updatedDefinition = await app.inject({
    method: 'PATCH', url: `/api/bot-definitions/${definitionId}`, headers: alice.headers,
    payload: {
      ...definitionInput,
      systemPrompt: 'A new prompt for future instances.',
      template: {
        ...definitionInput.template,
        version: definitionResponse.json().definition.template.version,
      },
    },
  });
  assert.equal(updatedDefinition.statusCode, 200, updatedDefinition.body);
  assert.equal((await prisma.bot.findUniqueOrThrow({ where: { id: frontend.bots[0].botId } })).systemPrompt, 'Write tested code.');

  const bobWorkspace = await app.inject({ method: 'GET', url: '/api/workspace', headers: bob.headers });
  const bobWorkspaceData = bobWorkspace.json();
  assert.deepEqual(bobWorkspaceData.projects, []);
  assert.deepEqual(bobWorkspaceData.drafts, []);
  assert.deepEqual(bobWorkspaceData.teams, []);
  assert.ok(bobWorkspaceData.definitions.every((item: { id: string }) =>
    item.id !== definitionId && item.id !== reviewId));
  for (const [method, path, payload] of [
    ['PATCH', `/api/workspace/projects/${projectId}`, { brief: 'Unauthorized change' }],
    ['PATCH', `/api/workspace/tasks/${taskId}`, { title: 'Unauthorized change' }],
    ['PATCH', `/api/bot-definitions/${definitionId}`, definitionInput],
    ['POST', '/api/workspace/teams', {
      name: 'Foreign project', projectId, members: [{ definitionId }],
    }],
  ] as const) {
    const response = await app.inject({ method, url: path, headers: bob.headers, payload });
    assert.equal(response.statusCode, 404, response.body);
  }
  const noCsrf = await app.inject({
    method: 'POST', url: '/api/bot-definitions',
    headers: { authorization: alice.headers.authorization }, payload: definitionInput,
  });
  assert.equal(noCsrf.statusCode, 403, noCsrf.body);
  const foreignOrigin = await app.inject({
    method: 'POST', url: '/api/bot-definitions',
    headers: { ...alice.headers, origin: 'https://foreign.example.test' }, payload: definitionInput,
  });
  assert.equal(foreignOrigin.statusCode, 403, foreignOrigin.body);
  assert.equal(foreignOrigin.json().error.code, 'INVALID_ORIGIN');
  const cookieWorkspace = await app.inject({
    method: 'GET', url: '/api/workspace',
    headers: { cookie: `ccc_session=${alice.headers.authorization.slice('Bearer '.length)}` },
  });
  assert.equal(cookieWorkspace.statusCode, 200, cookieWorkspace.body);
  assert.equal(cookieWorkspace.json().projects[0].id, projectId);
  const unauthenticated = await app.inject({ method: 'GET', url: '/api/workspace' });
  assert.equal(unauthenticated.statusCode, 401, unauthenticated.body);
  const repoChange = await app.inject({
    method: 'PATCH', url: `/api/projects/${projectId}`, headers: alice.headers,
    payload: { repository: 'fixture/different' },
  });
  assert.equal(repoChange.statusCode, 409, repoChange.body);
  const globalAssignment = await app.inject({
    method: 'POST', url: `/api/teams/${secondTeamId}/bots`, headers: alice.headers,
    payload: { botId: frontend.bots[0].botId },
  });
  assert.equal(globalAssignment.statusCode, 409, globalAssignment.body);

  const plannedTeam = await app.inject({
    method: 'POST', url: '/api/workspace/teams', headers: alice.headers,
    payload: {
      name: 'Planning', projectId,
      members: [{ definitionId }],
      tasks: [{ definitionId, title: 'Planned before saving', priority: 'URGENT' }],
    },
  });
  assert.equal(plannedTeam.statusCode, 201, plannedTeam.body);
  const plannedTasks = await prisma.projectTask.findMany({
    where: { teamId: plannedTeam.json().team.id, title: 'Planned before saving' },
  });
  assert.equal(plannedTasks.length, 1);
  assert.equal(plannedTasks[0].priority, 'URGENT');
  assert.equal(plannedTasks[0].milestoneId, 'repository-analysis');
  const plannedBotId = plannedTasks[0].botId;
  assert.ok(plannedBotId);
  assert.equal((await prisma.bot.findUniqueOrThrow({ where: { id: plannedBotId } })).systemPrompt, 'A new prompt for future instances.');
  const metadataEdit = await app.inject({
    method: 'PATCH', url: `/api/workspace/tasks/${plannedTasks[0].id}`, headers: alice.headers,
    payload: {
      estimatedMinutes: 45,
      acceptanceCriteria: ['Inputs are validated.'],
      inputs: ['Approved task contract'],
      outputs: ['Verified implementation'],
      dependencyIds: [taskId],
    },
  });
  assert.equal(metadataEdit.statusCode, 200, metadataEdit.body);
  const invalidMilestone = await app.inject({
    method: 'PATCH', url: `/api/workspace/tasks/${plannedTasks[0].id}`, headers: alice.headers,
    payload: { milestoneId: 'missing-stage' },
  });
  assert.equal(invalidMilestone.statusCode, 409, invalidMilestone.body);
  const projectRoadmap = roadmapSchema.parse(plannedTeam.json().team.roadmap);
  const approvedRoadmap = projectRoadmap.map(step =>
    step.id === 'repository-analysis' ? { ...step, status: 'APPROVED' as const } : step,
  );
  const approvedTeam = await prisma.team.update({
    where: { id: plannedTeam.json().team.id },
    data: { roadmap: approvedRoadmap },
  });
  for (const [method, url, payload] of [
    ['PATCH', `/api/workspace/tasks/${plannedTasks[0].id}`, { title: 'Bypass approval', milestoneId: null }],
    ['DELETE', `/api/workspace/tasks/${plannedTasks[0].id}`, undefined],
    ['PATCH', `/api/tasks/${plannedTasks[0].id}`, { status: 'IN_PROGRESS' }],
    ['POST', `/api/workspace/tasks/${plannedTasks[0].id}/agent-stage`, {}],
    ['PUT', `/api/tasks/${plannedTasks[0].id}/dependencies`, { dependencyIds: [] }],
  ] as const) {
    const protectedTask = await app.inject({ method, url, payload, headers: alice.headers });
    assert.equal(protectedTask.statusCode, 409, protectedTask.body);
    assert.equal(protectedTask.json().error.code, 'TASK_MILESTONE_PROTECTED');
  }
  const layout = await app.inject({
    method: 'PUT', url: `/api/workspace/teams/${approvedTeam.id}/roadmap`, headers: alice.headers,
    payload: {
      version: approvedTeam.updatedAt.toISOString(),
      roadmap: approvedRoadmap.map(step => step.id === 'repository-analysis'
        ? { ...step, position: { x: 360, y: 60 } }
        : step),
    },
  });
  assert.equal(layout.statusCode, 200, layout.body);
  const moved = await app.inject({
    method: 'GET', url: `/api/workspace/teams/${approvedTeam.id}/roadmap`, headers: alice.headers,
  });
  assert.equal(moved.statusCode, 200, moved.body);
  assert.deepEqual(
    moved.json().roadmap.find((step: { id: string }) => step.id === 'repository-analysis').position,
    { x: 360, y: 60 },
  );
  assert.equal(moved.json().tasks[0].estimatedMinutes, 45);
  assert.deepEqual(moved.json().tasks[0].acceptanceCriteria, ['Inputs are validated.']);
  assert.deepEqual(moved.json().tasks[0].inputs, ['Approved task contract']);
  assert.deepEqual(moved.json().tasks[0].outputs, ['Verified implementation']);
  assert.deepEqual(
    moved.json().tasks[0].prerequisites.map((edge: { dependsOnTaskId: string }) => edge.dependsOnTaskId),
    [taskId],
  );
  const protectedContent = await app.inject({
    method: 'PUT', url: `/api/workspace/teams/${approvedTeam.id}/roadmap`, headers: alice.headers,
    payload: { version: moved.json().version, roadmap: [{ ...moved.json().roadmap[0], title: 'Bypass approval' }] },
  });
  assert.equal(protectedContent.statusCode, 409, protectedContent.body);
  const invalidPlan = await app.inject({
    method: 'POST', url: '/api/workspace/teams', headers: alice.headers,
    payload: {
      name: 'Invalid planning', projectId,
      members: [{ definitionId }],
      tasks: [{ definitionId: reviewId, title: 'Assignee not selected' }],
    },
  });
  assert.equal(invalidPlan.statusCode, 400, invalidPlan.body);
  assert.equal(await prisma.team.count({ where: { userId: alice.userId } }), 4);
  const roadmapTeam = await app.inject({
    method: 'POST', url: '/api/workspace/teams', headers: alice.headers,
    payload: {
      name: 'Roadmap setup', projectId,
      members: [{ definitionId }],
      tasks: [],
      roadmap: [{
        id: 'initial-stage',
        title: 'Initial stage',
        description: 'Prepare the first increment.',
        dueDate: null,
        fields: {},
        dependsOn: [],
        position: null,
        status: 'PLANNED',
      }],
    },
  });
  assert.equal(roadmapTeam.statusCode, 201, roadmapTeam.body);
  const initialStage = roadmapTeam.json().team.roadmap.find(
    (step: { id: string }) => step.id === 'initial-stage',
  );
  assert.equal(initialStage.id, 'initial-stage');
  assert.equal(initialStage.title, 'Initial stage');
  const roadmapTeamId = roadmapTeam.json().team.id;
  const roadmapMember = await prisma.teamBot.findFirstOrThrow({ where: { teamId: roadmapTeamId } });
  const initialRoadmap = roadmapSchema.parse([
    ...roadmapTeam.json().team.roadmap,
    { id: 'next-stage', title: 'Next stage', dependsOn: ['initial-stage'] },
  ]);
  const roadmapState = await prisma.team.update({ where: { id: roadmapTeamId }, data: { roadmap: initialRoadmap } });
  const movableTask = await prisma.projectTask.create({ data: {
    userId: alice.userId, projectId, teamId: roadmapTeamId, botId: roadmapMember.botId,
    title: 'Move between stages', milestoneId: 'next-stage',
  } });
  const mergeStages = await app.inject({
    method: 'PUT', url: `/api/workspace/teams/${roadmapTeamId}/roadmap`, headers: alice.headers,
    payload: {
      version: roadmapState.updatedAt.toISOString(),
      roadmap: initialRoadmap
        .filter(step => step.id !== 'next-stage')
        .map(step => step.id === 'initial-stage' ? { ...step, title: 'Merged stage' } : step),
      taskMoves: [{ taskId: movableTask.id, milestoneId: 'initial-stage' }],
    },
  });
  assert.equal(mergeStages.statusCode, 200, mergeStages.body);
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: movableTask.id } })).milestoneId, 'initial-stage');
  const mergedTeam = await prisma.team.findUniqueOrThrow({ where: { id: roadmapTeamId } });
  const splitStages = await app.inject({
    method: 'PUT', url: `/api/workspace/teams/${roadmapTeamId}/roadmap`, headers: alice.headers,
    payload: {
      version: mergedTeam.updatedAt.toISOString(),
      roadmap: [...roadmapSchema.parse(mergedTeam.roadmap), { id: 'split-stage', title: 'Split stage', dependsOn: ['initial-stage'] }],
      taskMoves: [{ taskId: movableTask.id, milestoneId: 'split-stage' }],
    },
  });
  assert.equal(splitStages.statusCode, 200, splitStages.body);
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: movableTask.id } })).milestoneId, 'split-stage');
  const splitTeam = await prisma.team.findUniqueOrThrow({ where: { id: roadmapTeamId } });
  const crossTeamMove = await app.inject({
    method: 'PUT', url: `/api/workspace/teams/${roadmapTeamId}/roadmap`, headers: alice.headers,
    payload: {
      version: splitTeam.updatedAt.toISOString(), roadmap: splitTeam.roadmap,
      taskMoves: [{ taskId, milestoneId: 'initial-stage' }],
    },
  });
  assert.equal(crossTeamMove.statusCode, 409, crossTeamMove.body);
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: taskId } })).teamId, firstTeamId);
  const renamed = await app.inject({
    method: 'PATCH', url: `/api/workspace/teams/${firstTeamId}`, headers: alice.headers,
    payload: { name: 'Frontend updated', description: 'Updated persisted details' },
  });
  assert.equal(renamed.statusCode, 200, renamed.body);
  const designerResponse = await app.inject({
    method: 'POST', url: '/api/bot-definitions', headers: alice.headers,
    payload: { ...definitionInput, requestKey: randomUUID(), name: 'Designer' },
  });
  assert.equal(designerResponse.statusCode, 201, designerResponse.body);
  const designerId: string = designerResponse.json().definition.id;
  const addDesigner = () => app.inject({
    method: 'POST', url: `/api/workspace/teams/${firstTeamId}/members`, headers: alice.headers,
    payload: { definitionId: designerId },
  });
  const designer = await addDesigner();
  assert.equal(designer.statusCode, 201, designer.body);
  const designerMemberId: string = designer.json().member.id;
  const designerBotId: string = designer.json().member.botId;
  const removedAccountRoute = await app.inject({
    method: 'PATCH', url: `/api/workspace/teams/${firstTeamId}/members/${designerMemberId}/github-account`,
    headers: alice.headers, payload: { githubAccountId: accountA.id },
  });
  assert.equal(removedAccountRoute.statusCode, 404);
  assert.equal((await prisma.bot.findUniqueOrThrow({ where: { id: designerBotId } })).projectId, projectId);
  const duplicateDesigner = await addDesigner();
  assert.equal(duplicateDesigner.statusCode, 409, duplicateDesigner.body);
  const temporaryTask = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${firstTeamId}/tasks`, headers: alice.headers,
    payload: {
      title: 'Temporary draft task', botId: designerBotId,
      milestoneId: 'repository-analysis', inputs: ['Repository'], outputs: ['Implementation'],
      dependencyIds: [taskId],
    },
  });
  assert.equal(temporaryTask.statusCode, 201, temporaryTask.body);
  assert.deepEqual(temporaryTask.json().task.inputs, ['Repository']);
  assert.deepEqual(temporaryTask.json().task.outputs, ['Implementation']);
  const removeDesigner = () => app.inject({
    method: 'DELETE', url: `/api/workspace/teams/${firstTeamId}/members/${designerMemberId}`, headers: alice.headers,
  });
  const blockedRemoval = await removeDesigner();
  assert.equal(blockedRemoval.statusCode, 409, blockedRemoval.body);
  assert.equal(blockedRemoval.json().error.code, 'BOT_HAS_TASKS');
  assert.equal(await prisma.taskDependency.count({
    where: { taskId: temporaryTask.json().task.id, dependsOnTaskId: taskId },
  }), 1);
  const blockedTaskDelete = await app.inject({
    method: 'DELETE', url: `/api/workspace/tasks/${taskId}`, headers: alice.headers,
  });
  assert.equal(blockedTaskDelete.statusCode, 409, blockedTaskDelete.body);
  const temporaryDelete = await app.inject({
    method: 'DELETE', url: `/api/workspace/tasks/${temporaryTask.json().task.id}`, headers: alice.headers,
  });
  assert.equal(temporaryDelete.statusCode, 204, temporaryDelete.body);
  const removedDesigner = await removeDesigner();
  assert.equal(removedDesigner.statusCode, 204, removedDesigner.body);
  assert.ok(await prisma.bot.findUnique({ where: { id: designerBotId } }));

  const roadmapPath = `/api/workspace/teams/${firstTeamId}/roadmap`;
  const currentRoadmap = (await app.inject({ method: 'GET', url: roadmapPath, headers: alice.headers })).json();
  const addMilestone = await app.inject({
    method: 'PUT', url: roadmapPath, headers: alice.headers,
    payload: { version: currentRoadmap.version, roadmap: [
      ...currentRoadmap.roadmap, { id: 'integration-stage', title: 'Integration' },
    ] },
  });
  assert.equal(addMilestone.statusCode, 200, addMilestone.body);
  const integrationTask = await app.inject({
    method: 'POST', url: `/api/workspace/teams/${firstTeamId}/tasks`, headers: alice.headers,
    payload: { title: 'Integrate tested UI', botId: frontend.bots[0].botId, milestoneId: 'integration-stage' },
  });
  assert.equal(integrationTask.statusCode, 201, integrationTask.body);
  const dependencyPath = `/api/tasks/${integrationTask.json().task.id}/dependencies`;
  const dependency = { dependencyIds: [taskId] };
  const missingStageDependency = await app.inject({
    method: 'PUT', url: dependencyPath, headers: alice.headers, payload: dependency,
  });
  assert.equal(missingStageDependency.statusCode, 409, missingStageDependency.body);
  assert.equal(missingStageDependency.json().error.code, 'ROADMAP_TASK_DEPENDENCY_INVALID');
  assert.equal(await prisma.taskDependency.count({ where: { taskId: integrationTask.json().task.id } }), 0);
  const independent = (await app.inject({ method: 'GET', url: roadmapPath, headers: alice.headers })).json();
  const dependentSteps = independent.roadmap.map((step: { id: string }) =>
    step.id === 'integration-stage' ? { ...step, dependsOn: ['repository-analysis'] } : step);
  const connectStages = await app.inject({
    method: 'PUT', url: roadmapPath, headers: alice.headers,
    payload: { version: independent.version, roadmap: dependentSteps },
  });
  assert.equal(connectStages.statusCode, 200, connectStages.body);
  const validDependency = await app.inject({
    method: 'PUT', url: dependencyPath, headers: alice.headers, payload: dependency,
  });
  assert.equal(validDependency.statusCode, 200, validDependency.body);
  const connected = (await app.inject({ method: 'GET', url: roadmapPath, headers: alice.headers })).json();
  const disconnectStages = await app.inject({
    method: 'PUT', url: roadmapPath, headers: alice.headers,
    payload: { version: connected.version, roadmap: independent.roadmap },
  });
  assert.equal(disconnectStages.statusCode, 409, disconnectStages.body);
  assert.equal(disconnectStages.json().error.code, 'ROADMAP_TASK_DEPENDENCY_INVALID');
  const deleteAssignedStage = await app.inject({
    method: 'PUT', url: roadmapPath, headers: alice.headers,
    payload: { version: connected.version, roadmap: connected.roadmap.filter((step: { id: string }) => step.id !== 'integration-stage') },
  });
  assert.equal(deleteAssignedStage.statusCode, 409, deleteAssignedStage.body);
  assert.equal(deleteAssignedStage.json().error.code, 'ROADMAP_HAS_TASKS');

  const sampleBytes = Buffer.from([0, 255, 13, 10, 37, 80, 68, 70, 128, 129]);
  const upload = (path: string, bytes: Buffer, filename = 'fixture.pdf') => app.inject({
    method: 'POST', url: `${path}?filename=${encodeURIComponent(filename)}`,
    headers: { ...alice.headers, 'content-type': 'application/octet-stream' }, payload: bytes,
  });
  const uploaded = await upload(`/api/workspace/projects/${projectId}/files`, sampleBytes);
  assert.equal(uploaded.statusCode, 201, uploaded.body);
  const fileId: string = uploaded.json().file.id;
  assert.equal(uploaded.json().file.sizeBytes, sampleBytes.length);
  assert.equal('encryptedContent' in uploaded.json().file, false);
  const storedFile = await prisma.workspaceFile.findUniqueOrThrow({ where: { id: fileId } });
  assert.notEqual(storedFile.encryptedContent, sampleBytes.toString('base64'));
  const downloaded = await app.inject({
    method: 'GET', url: `/api/workspace/files/${fileId}/download`, headers: alice.headers,
  });
  assert.equal(downloaded.statusCode, 200, downloaded.body);
  assert.deepEqual(downloaded.rawPayload, sampleBytes);
  const foreignDownload = await app.inject({
    method: 'GET', url: `/api/workspace/files/${fileId}/download`, headers: bob.headers,
  });
  assert.equal(foreignDownload.statusCode, 404, foreignDownload.body);
  const removedFile = await app.inject({
    method: 'DELETE', url: `/api/workspace/files/${fileId}`, headers: alice.headers,
  });
  assert.equal(removedFile.statusCode, 204, removedFile.body);
  const invalidFilename = await upload(`/api/workspace/projects/${projectId}/files`, sampleBytes, '../file.pdf');
  assert.equal(invalidFilename.statusCode, 400, invalidFilename.body);

  const exactLimit = Buffer.alloc(10 * 1024 * 1024, 0xa5);
  const exactLimitUploads = [];
  for (let index = 1; index <= 4; index++) {
    exactLimitUploads.push(await upload(
      `/api/workspace/projects/${projectId}/files`, exactLimit, `limit-${index}.bin`,
    ));
  }
  assert.deepEqual(exactLimitUploads.map((response) => response.statusCode), [201, 201, 201, 201]);
  const projectSize = await prisma.workspaceFile.aggregate({ where: { projectId }, _sum: { sizeBytes: true } });
  assert.equal(projectSize._sum.sizeBytes, 40 * 1024 * 1024);
  const overFileLimit = await upload(`/api/workspace/projects/${projectId}/files`, Buffer.alloc(exactLimit.length + 1));
  assert.equal(overFileLimit.statusCode, 413, overFileLimit.body);
  assert.equal(overFileLimit.json().error.code, 'FILE_TOO_LARGE');

  const referenceImageBytes = Buffer.alloc(11 * 1024 * 1024, 0xa5);
  referenceImageBytes.set([137, 80, 78, 71, 13, 10, 26, 10]);
  const referenceImage = await upload(
    `/api/workspace/projects/${projectId}/brief-reference-images`,
    referenceImageBytes,
    'reference.png',
  );
  assert.equal(referenceImage.statusCode, 201, referenceImage.body);
  const referenceImageFile = await prisma.workspaceFile.findUniqueOrThrow({
    where: { id: referenceImage.json().file.id },
  });
  assert.equal(referenceImageFile.isProjectBriefReferenceImage, true);
  const deleteReferenceImage = await app.inject({
    method: 'DELETE',
    url: `/api/workspace/files/${referenceImageFile.id}`,
    headers: alice.headers,
  });
  assert.equal(deleteReferenceImage.statusCode, 204, deleteReferenceImage.body);

  const draft = await app.inject({
    method: 'POST', url: `/api/workspace/bots/${frontend.bots[0].botId}/messages`, headers: alice.headers,
    payload: { content: 'Review this attachment after I approve execution.' },
  });
  assert.equal(draft.statusCode, 201, draft.body);
  assert.equal(draft.json().message.status, 'DRAFT');
  assert.equal(draft.json().message.role, 'USER');
  const messageId: string = draft.json().message.id;
  const chatFile = await upload(`/api/workspace/messages/${messageId}/files`, sampleBytes, 'image.bin');
  assert.equal(chatFile.statusCode, 201, chatFile.body);
  const otherTeamMessages = await app.inject({
    method: 'GET', url: `/api/workspace/bots/${backend.bots[0].botId}/messages`, headers: alice.headers,
  });
  assert.deepEqual(otherTeamMessages.json(), { messages: [] });
  const foreignMessages = await app.inject({
    method: 'GET', url: `/api/workspace/bots/${frontend.bots[0].botId}/messages`, headers: bob.headers,
  });
  assert.equal(foreignMessages.statusCode, 404, foreignMessages.body);

  const scheduleInput = {
    timezone: 'Europe/Warsaw', enabled: true, days: [1, 2, 3, 4, 5],
    startTime: '09:00', endTime: '17:00',
  };
  const scheduleResponse = await app.inject({
    method: 'POST', url: `/api/workspace/bots/${frontend.bots[0].botId}/schedule`, headers: alice.headers,
    payload: scheduleInput,
  });
  assert.equal(scheduleResponse.statusCode, 200, scheduleResponse.body);
  for (const invalid of [
    { ...scheduleInput, timezone: 'Not/AZone' },
    { ...scheduleInput, endTime: '08:00' },
    { ...scheduleInput, days: [1, 1] },
    { ...scheduleInput, startTime: '24:00' },
  ]) {
    const rejected = await app.inject({
      method: 'POST', url: `/api/workspace/bots/${frontend.bots[0].botId}/schedule`, headers: alice.headers,
      payload: invalid,
    });
    assert.equal(rejected.statusCode, 400, rejected.body);
  }
  assert.equal(await prisma.botWorkSchedule.count({ where: { bot: { userId: alice.userId } } }), 1);
  assert.equal(await prisma.botWorkSchedule.findUnique({ where: { botId: backend.bots[0].botId } }), null);

  const stage = await prisma.stage.create({
    data: {
      botId: frontend.bots[0].botId, number: 1, title: 'Fixture review stage',
      description: 'Test fixture only; no agent execution.', acceptanceCriteria: ['Approved manually'],
      status: 'WAITING_APPROVAL',
    },
  });
  const missingInstructions = await app.inject({
    method: 'POST', url: `/api/stages/${stage.id}/request-changes`, headers: alice.headers, payload: {},
  });
  assert.equal(missingInstructions.statusCode, 400, missingInstructions.body);
  const revision = await app.inject({
    method: 'POST', url: `/api/stages/${stage.id}/request-changes`, headers: alice.headers,
    payload: { reason: 'Add the missing loading state.' },
  });
  assert.equal(revision.statusCode, 200, revision.body);
  const transitionId: string = revision.json().stage.transitionId;
  assert.ok(transitionId);
  const revisionFile = await upload(`/api/workspace/revisions/${transitionId}/files`, sampleBytes, 'review.bin');
  assert.equal(revisionFile.statusCode, 201, revisionFile.body);
  await prisma.botWorkSchedule.update({ where: { botId: frontend.bots[0].botId }, data: { enabled: false } });
  const legacyStart = await app.inject({
    method: 'POST', url: `/api/stages/${stage.id}/start`, headers: alice.headers, payload: {},
  });
  assert.equal(legacyStart.statusCode, 202, legacyStart.body);

  await app.close();
  prisma = connect();
  app = createApp({ prisma, config, fetcher, copilotProvider: provider });
  workspaceResponse = await app.inject({ method: 'GET', url: '/api/workspace', headers: alice.headers });
  assert.equal(workspaceResponse.statusCode, 200, workspaceResponse.body);
  workspace = workspaceResponse.json();
  assert.equal(workspace.projects[0].brief, 'Project specification');
  assert.ok(workspace.projects[0].tasks.some((task: { id: string; teamId: string | null }) =>
    task.id === legacyProjectTask.id && task.teamId === null));
  assert.ok(workspace.projects[0].tasks.some((task: { id: string; botId: string }) =>
    task.id === taskId && task.botId === frontend.bots[1].botId));
  const persisted = workspace.teams.find((team: { id: string }) => team.id === firstTeamId);
  assert.equal(persisted.name, 'Frontend updated');
  assert.equal(persisted.description, 'Updated persisted details');
  const persistedTask = persisted.tasks.find((task: { id: string }) => task.id === taskId);
  assert.equal(persistedTask.title, 'Implement tested UI');
  assert.equal(persistedTask.priority, 'HIGH');
  assert.equal(persisted.bots.find((member: { id: string }) => member.id === frontend.bots[1].id).parentId, frontend.bots[0].id);
  assert.equal(workspace.projects[0].files.length, 4);
  const persistedBot = persisted.bots.find((member: { botId: string }) => member.botId === frontend.bots[0].botId);
  assert.equal(persistedBot.bot.workSchedule.timezone, 'Europe/Warsaw');
  assert.deepEqual(persistedBot.bot.workSchedule.days, [1, 2, 3, 4, 5]);
  const persistedMessages = await app.inject({
    method: 'GET', url: `/api/workspace/bots/${frontend.bots[0].botId}/messages`, headers: alice.headers,
  });
  assert.equal(persistedMessages.json().messages[0].id, messageId);
  assert.equal(persistedMessages.json().messages[0].files[0].filename, 'image.bin');
  assert.equal(persistedMessages.json().messages[0].status, 'DRAFT');
  const persistedRevisions = await app.inject({
    method: 'GET', url: `/api/workspace/stages/${stage.id}/revisions`, headers: alice.headers,
  });
  assert.equal(persistedRevisions.json().revisions[0].details.reason, 'Add the missing loading state.');
  assert.equal(persistedRevisions.json().revisions[0].files[0].filename, 'review.bin');

  const templateInput = { githubAccountId: accountA.id, repository: 'fixture/repository' };
  const templates = await Promise.all([1, 2].map(() => app.inject({
    method: 'POST', url: '/api/workspace/templates/construction', headers: alice.headers, payload: templateInput,
  })));
  assert.deepEqual(templates.map(result => result.statusCode).sort(), [200, 201]);
  assert.equal(templates[0].json().teamId, templates[1].json().teamId);
  const templateTeam = await prisma.team.findUniqueOrThrow({
    where: { id: templates[0].json().teamId }, include: { bots: true, tasks: true },
  });
  assert.equal(templateTeam.bots.length, 5);
  assert.equal(templateTeam.tasks.length, 4);
  assert.equal(templateTeam.leaderProvider, 'OPENAI');
  const templateLeader = templateTeam.bots.find(member => member.parentId === null)!;
  const removeTemplateLeader = await app.inject({
    method: 'DELETE', url: `/api/workspace/teams/${templateTeam.id}/members/${templateLeader.id}`, headers: alice.headers,
  });
  assert.equal(removeTemplateLeader.statusCode, 409, removeTemplateLeader.body);
  assert.equal(removeTemplateLeader.json().error.code, 'TEAM_LEADER_REQUIRED');
  const leaderOnly = await app.inject({
    method: 'POST', url: '/api/workspace/teams', headers: alice.headers,
    payload: { name: 'Leader only', projectId, leaderGithubAccountId: accountB.id, members: [] },
  });
  assert.equal(leaderOnly.statusCode, 400, leaderOnly.body);
  assert.ok(templateTeam.tasks.every(task => task.botId !== templateTeam.bots.find(member => member.parentId === null)!.botId));
  const remoteTask = templateTeam.tasks.find(task => task.title.startsWith('Zaimplementuj API'))!;
  const agentUrl = `/api/workspace/tasks/${remoteTask.id}/agent-stage`;
  const notPrepared = await app.inject({ url: agentUrl, headers: alice.headers });
  assert.equal(notPrepared.json().stage, null);
  const foreign = await app.inject({ method: 'POST', url: agentUrl, headers: bob.headers });
  assert.equal(foreign.statusCode, 404);
  const prepared = await Promise.all([1, 2].map(() => app.inject({ method: 'POST', url: agentUrl, headers: alice.headers })));
  assert.equal(prepared[0].statusCode, 200, prepared[0].body);
  assert.equal(prepared[0].json().stage.id, prepared[1].json().stage.id);
  const remoteStageId: string = prepared[0].json().stage.id;
  const beforeLaunch = launches;
  const beforeBranch = branchCreates;
  const remoteStart = await app.inject({
    method: 'POST', url: `/api/stages/${remoteStageId}/start`, headers: alice.headers, payload: {},
  });
  assert.equal(remoteStart.statusCode, 202, remoteStart.body);
  assert.equal(branchCreates, beforeBranch + 1);
  assert.equal(launches, beforeLaunch + 1);
  assert.equal(branchCreates, beforeBranch + 1);
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: remoteTask.id } })).status, 'IN_PROGRESS');
  const duplicateStart = await app.inject({
    method: 'POST', url: `/api/stages/${remoteStageId}/start`, headers: alice.headers, payload: {},
  });
  assert.equal(duplicateStart.statusCode, 409);
  assert.equal(launches, beforeLaunch + 1);
  const remoteStatus = await app.inject({ url: `/api/stages/${remoteStageId}/task`, headers: alice.headers });
  assert.equal(remoteStatus.statusCode, 200, remoteStatus.body);
  assert.equal(remoteStatus.json().stage.status, 'WAITING_APPROVAL');
  assert.equal((await prisma.projectTask.findUniqueOrThrow({ where: { id: remoteTask.id } })).status, 'IN_PROGRESS');
  const deleteHistory = await app.inject({ method: 'DELETE', url: `/api/workspace/tasks/${remoteTask.id}`, headers: alice.headers });
  assert.equal(deleteHistory.statusCode, 409);
  const linkUrl = `/api/workspace/github/pulls/${linkPullNumber}/link-stage?accountId=${accountA.id}&repository=fixture/repository`;
  const linked = await app.inject({
    method: 'POST', url: linkUrl, headers: alice.headers, payload: { stageId: remoteStageId },
  });
  assert.equal(linked.statusCode, 200, linked.body);
  assert.equal(linked.json().stageId, remoteStageId);
  const storedPull = await prisma.pullRequest.findUniqueOrThrow({ where: { id: linked.json().pullRequestId } });
  assert.equal(storedPull.stageId, remoteStageId);
  assert.equal(storedPull.headBranch, 'copilot/fixture-unlinked');
  const foreignLink = await app.inject({
    method: 'POST', url: linkUrl, headers: bob.headers, payload: { stageId: remoteStageId },
  });
  assert.equal(foreignLink.statusCode, 404);
  const duplicateLink = await app.inject({
    method: 'POST', url: linkUrl, headers: alice.headers, payload: { stageId: remoteStageId },
  });
  assert.equal(duplicateLink.statusCode, 200, duplicateLink.body);
  assert.equal(duplicateLink.json().pullRequestId, linked.json().pullRequestId);
  const bypass = await app.inject({
    method: 'PATCH', url: `/api/tasks/${remoteTask.id}`, headers: alice.headers, payload: { status: 'COMPLETED' },
  });
  assert.equal(bypass.statusCode, 409, bypass.body);
  await prisma.stage.update({ where: { id: remoteStageId }, data: { status: 'APPROVED' } });
  const nextTask = await prisma.projectTask.create({ data: {
    userId: remoteTask.userId, projectId: remoteTask.projectId, teamId: remoteTask.teamId,
    botId: remoteTask.botId, title: 'Next fixture increment', description: 'Synthetic continuation.',
  } });
  const nextPrepared = await app.inject({
    method: 'POST', url: `/api/workspace/tasks/${nextTask.id}/agent-stage`, headers: alice.headers,
  });
  assert.equal(nextPrepared.statusCode, 200, nextPrepared.body);
  const nextStage = nextPrepared.json().stage.id;
  openBotPull = true;
  const blockedNext = await app.inject({
    method: 'POST', url: `/api/stages/${nextStage}/start`, headers: alice.headers, payload: {},
  });
  assert.equal(blockedNext.statusCode, 409, blockedNext.body);
  assert.equal(blockedNext.json().error.code, 'BOT_BRANCH_PR_OPEN');
  assert.equal(launches, beforeLaunch + 1);
  assert.equal((await prisma.stage.findUniqueOrThrow({ where: { id: nextStage } })).status, 'PENDING');
  openBotPull = false;
  const nextStart = await app.inject({
    method: 'POST', url: `/api/stages/${nextStage}/start`, headers: alice.headers, payload: {},
  });
  assert.equal(nextStart.statusCode, 202, nextStart.body);
  assert.equal(branchCreates, beforeBranch + 1);
  const stageBranches = await prisma.stage.findMany({ where: { id: { in: [remoteStageId, nextStage] } } });
  assert.equal(stageBranches[0]?.branchName, stageBranches[1]?.branchName);

  const teamTemplate = await app.inject({
    method: 'POST', url: '/api/workspace/teams', headers: alice.headers,
    payload: {
      name: 'Reusable frontend template',
      description: 'Bot composition only.',
      members: [{ definitionId }, { definitionId: reviewId }],
    },
  });
  assert.equal(teamTemplate.statusCode, 201, teamTemplate.body);
  const teamTemplateId: string = teamTemplate.json().team.id;
  assert.equal(teamTemplate.json().team.projectId, null);
  assert.deepEqual(teamTemplate.json().team.botDefinitionIds, [definitionId, reviewId]);
  assert.equal(await prisma.teamBot.count({ where: { teamId: teamTemplateId } }), 0);

  const assignedTemplate = await app.inject({
    method: 'PATCH', url: `/api/workspace/projects/${projectId}`,
    headers: alice.headers, payload: { teamId: teamTemplateId },
  });
  assert.equal(assignedTemplate.statusCode, 200, assignedTemplate.body);
  const assignedTeam = await prisma.team.findUniqueOrThrow({
    where: { id: teamTemplateId },
    include: { bots: { include: { bot: true } } },
  });
  assert.equal(assignedTeam.projectId, null);
  assert.equal(assignedTeam.bots.length, 0);
  const projectTeam = await prisma.team.findFirstOrThrow({
    where: {
      projectId,
      userId: alice.userId,
      name: 'Reusable frontend template · Shared project',
    },
    include: { bots: { include: { bot: true } } },
  });
  assert.equal(assignedTemplate.json().teamId, projectTeam.id);
  assert.equal(projectTeam.name, 'Reusable frontend template · Shared project');
  assert.deepEqual(projectTeam.botDefinitionIds, [definitionId, reviewId]);
  assert.equal(projectTeam.bots.length, 3);
  assert.ok(projectTeam.bots.every(member => member.bot.projectId === projectId));
  assert.deepEqual(
    roadmapSchema.parse(projectTeam.roadmap).map(step => step.id),
    ['repository-analysis', 'application-control'],
  );
  const requiredTasks = await prisma.projectTask.findMany({
    where: { teamId: projectTeam.id },
    orderBy: { milestoneId: 'asc' },
  });
  assert.equal(requiredTasks.length, 2);
  assert.deepEqual(
    requiredTasks.map(task => [task.milestoneId, task.priority]),
    [
      ['application-control', 'URGENT'],
      ['repository-analysis', 'URGENT'],
    ],
  );
  assert.ok(requiredTasks.every(task =>
    projectTeam.bots.some(member => member.bot.id === task.botId),
  ));
  assert.equal(
    await prisma.taskDependency.count({
      where: {
        taskId: requiredTasks.find(task => task.milestoneId === 'application-control')!.id,
        dependsOnTaskId: requiredTasks.find(task => task.milestoneId === 'repository-analysis')!.id,
      },
    }),
    1,
  );
  const changedRequiredStage = await app.inject({
    method: 'PUT',
    url: `/api/workspace/teams/${projectTeam.id}/roadmap`,
    headers: alice.headers,
    payload: {
      version: projectTeam.updatedAt.toISOString(),
      roadmap: roadmapSchema.parse(projectTeam.roadmap).map(step =>
        step.id === 'repository-analysis'
          ? { ...step, fields: { ...step.fields, Priorytet: 'Normalny' } }
          : step,
      ),
      taskMoves: [],
    },
  });
  assert.equal(changedRequiredStage.statusCode, 409);
  assert.equal(changedRequiredStage.json().error.code, 'ROADMAP_REQUIRED_STAGES');
  const removedRequiredMilestones = await app.inject({
    method: 'PUT',
    url: `/api/workspace/teams/${projectTeam.id}/roadmap`,
    headers: alice.headers,
    payload: {
      version: projectTeam.updatedAt.toISOString(),
      roadmap: [],
      taskMoves: [],
    },
  });
  assert.equal(removedRequiredMilestones.statusCode, 409);
  assert.equal(
    removedRequiredMilestones.json().error.code,
    'ROADMAP_REQUIRED_STAGES',
  );

  const secondProject = await app.inject({
    method: 'POST', url: '/api/workspace/projects', headers: alice.headers,
    payload: {
      name: 'Second shared project', description: 'Reuse same template',
      brief: 'Another project.', projectType: 'APPLICATION_CREATION',
      repository: 'fixture/repository', githubAccountId: accountA.id,
      teamId: teamTemplateId,
    },
  });
  assert.equal(secondProject.statusCode, 201, secondProject.body);
  const secondProjectTeam = await prisma.team.findFirstOrThrow({
    where: { projectId: secondProject.json().project.id, userId: alice.userId },
    include: { bots: { include: { bot: true } } },
  });
  assert.equal(secondProjectTeam.bots.length, 3);
  assert.notEqual(secondProjectTeam.id, projectTeam.id);
  assert.equal(
    (await prisma.team.findUniqueOrThrow({ where: { id: teamTemplateId } })).projectId,
    null,
  );

  const projectTeamTemplate = await app.inject({
    method: 'POST', url: '/api/workspace/projects', headers: alice.headers,
    payload: {
      name: 'Project team used as template', description: 'Copy the existing team composition',
      brief: 'A project based on an existing project team.', projectType: 'APPLICATION_CREATION',
      repository: 'fixture/repository', githubAccountId: accountA.id,
      teamId: projectTeam.id,
    },
  });
  assert.equal(projectTeamTemplate.statusCode, 201, projectTeamTemplate.body);
  const copiedProjectTeam = await prisma.team.findFirstOrThrow({
    where: { projectId: projectTeamTemplate.json().project.id, userId: alice.userId },
    include: { bots: { include: { bot: true } } },
  });
  assert.equal(copiedProjectTeam.bots.length, projectTeam.bots.length);
  assert.deepEqual(copiedProjectTeam.botDefinitionIds, projectTeam.botDefinitionIds);
  assert.notEqual(copiedProjectTeam.id, projectTeam.id);
  assert.equal((await prisma.team.findUniqueOrThrow({ where: { id: projectTeam.id } })).projectId, projectId);

  const projectDraft = await app.inject({
    method: 'POST', url: '/api/workspace/projects', headers: alice.headers,
    payload: {
      name: 'Draft project', description: 'Prepared before review',
      brief: 'Draft specification.', projectType: 'APPLICATION_CREATION',
      repository: 'fixture/repository', githubAccountId: accountA.id,
      teamId: teamTemplateId, draft: true,
    },
  });
  assert.equal(projectDraft.statusCode, 201, projectDraft.body);
  const draftProjectId: string = projectDraft.json().project.id;
  const draftTeamId: string = projectDraft.json().teamId;
  assert.equal(projectDraft.json().project.isDraft, true);
  assert.ok(draftTeamId);
  const beforePublish = await app.inject({
    method: 'GET', url: '/api/workspace', headers: alice.headers,
  });
  assert.equal(beforePublish.statusCode, 200, beforePublish.body);
  assert.ok(!beforePublish.json().projects.some((project: { id: string }) => project.id === draftProjectId));
  assert.ok(!beforePublish.json().teams.some((team: { id: string }) => team.id === draftTeamId));
  const savedDraft = beforePublish.json().drafts.find(
    (draft: { id: string }) => draft.id === draftProjectId,
  );
  const { tasks: draftTasks, ...draftMetadata } = savedDraft;
  assert.deepEqual(draftMetadata, {
    id: draftProjectId,
    name: 'Draft project',
    projectType: 'APPLICATION_CREATION',
    description: 'Prepared before review',
    repository: 'fixture/repository',
    mainGithubAccountId: accountA.id,
    brief: 'Draft specification.',
    repositoryContext: '',
    teamId: draftTeamId,
    teamTemplateId,
    files: [],
    taskCount: 2,
  });
  assert.equal(draftTasks.length, 2);
  assert.ok(draftTasks.every((task: { teamId: string; status: string }) =>
    task.teamId === draftTeamId && task.status === 'TODO'));
  const publishedDraft = await app.inject({
    method: 'POST',
    url: `/api/workspace/projects/${draftProjectId}/publish`,
    headers: alice.headers,
  });
  assert.equal(publishedDraft.statusCode, 200, publishedDraft.body);
  const restoreProjectResponse = await app.inject({
    method: 'POST', url: '/api/workspace/projects', headers: alice.headers,
    payload: {
      name: 'Restore project', description: 'Project restore regression',
      brief: 'Continue a saved generation.', projectType: 'APPLICATION_CREATION',
      repository: 'fixture/repository', githubAccountId: accountA.id,
    },
  });
  assert.equal(restoreProjectResponse.statusCode, 201, restoreProjectResponse.body);
  const restoreProjectId: string = restoreProjectResponse.json().project.id;
  const deleteForRestore = await app.inject({
    method: 'DELETE', url: `/api/workspace/projects/${restoreProjectId}`, headers: alice.headers,
  });
  assert.equal(deleteForRestore.statusCode, 204, deleteForRestore.body);
  const foreignRestore = await app.inject({
    method: 'POST', url: `/api/workspace/projects/${restoreProjectId}/restore`, headers: bob.headers,
  });
  assert.equal(foreignRestore.statusCode, 404, foreignRestore.body);
  const restoreProject = await app.inject({
    method: 'POST', url: `/api/workspace/projects/${restoreProjectId}/restore`, headers: alice.headers,
  });
  assert.equal(restoreProject.statusCode, 200, restoreProject.body);
  assert.equal(
    (await prisma.project.findUniqueOrThrow({ where: { id: restoreProjectId } })).deletedAt,
    null,
  );
  const restoredWorkspace = await app.inject({
    method: 'GET', url: '/api/workspace', headers: alice.headers,
  });
  assert.ok(restoredWorkspace.json().projects.some((project: { id: string }) => project.id === restoreProjectId));
  const afterPublish = await app.inject({
    method: 'GET', url: '/api/workspace', headers: alice.headers,
  });
  assert.ok(afterPublish.json().projects.some((project: { id: string }) => project.id === draftProjectId));
  assert.ok(afterPublish.json().teams.some((team: { id: string }) => team.id === draftTeamId));
});
