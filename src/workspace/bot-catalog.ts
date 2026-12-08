export type BotSkillKind = 'HEAD' | 'HAND';

export type BotSkill = {
  id: string;
  name: string;
  kind: BotSkillKind;
  category: string;
  description: string;
  technologyIds: string[];
  requiredTechnologyIds: string[];
  compatibleRoleIds: string[];
  tools: string[];
  supportedVersions: string[];
  permissions: string[];
  knowledgeTopics: string[];
  procedures: string[];
  competencyTests: string[];
  validation: string[];
  officialSources: { name: string; url: string }[];
};

export type BotRole = {
  id: string;
  name: string;
  category: string;
  description: string;
  compatibleHeadSkills: string[];
  compatibleHandSkills: string[];
  requirements: string[];
  examples: string[];
  limitations: string[];
  competencyTests: string[];
};

export type BotTemplateConfiguration = {
  version: number;
  knowledgeVersion: string;
  roleId: string;
  headSkillIds: string[];
  handSkillIds: string[];
  language: string;
  communicationStyle: string;
  autonomy: 'ASSISTED' | 'SUPERVISED' | 'BOUNDED';
  permissions: string[];
  requiredTools: string[];
  knowledgePackages: string[];
  avatar: string;
};

export type BotSkillCoverageProfile = {
  role: BotRole;
  headSkills: BotSkill[];
  handSkills: BotSkill[];
};

export const botKnowledgeBaseVersion = '1.0.0';

const unavailableTechnologyIds = new Set(['unity', 'unreal-engine']);
const unavailableSkillPattern =
  /\b(?:unity|unreal|blender|3d)\b|rigging|rigger|mesh|retopolog|low[- ]poly|sculpt|rzeźb/i;

export type BotAvailabilityOverrides = {
  roles: Record<string, boolean>;
  skills: Record<string, boolean>;
  definitions: Record<string, boolean>;
};

export const emptyBotAvailabilityOverrides: BotAvailabilityOverrides = {
  roles: {},
  skills: {},
  definitions: {},
};

export function parseBotAvailabilityOverrides(value: unknown): BotAvailabilityOverrides {
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    return emptyBotAvailabilityOverrides;
  }
  const source = value as Record<string, unknown>;
  const group = (key: keyof BotAvailabilityOverrides): Record<string, boolean> => {
    const entries = source[key];
    if (!entries || typeof entries !== 'object' || Array.isArray(entries)) return {};
    return Object.fromEntries(
      Object.entries(entries).filter((entry): entry is [string, boolean] =>
        typeof entry[1] === 'boolean',
      ),
    );
  };
  return {
    roles: group('roles'),
    skills: group('skills'),
    definitions: group('definitions'),
  };
}

export function isUnavailableBotSkill(
  skill: BotSkill,
  overrides: BotAvailabilityOverrides = emptyBotAvailabilityOverrides,
): boolean {
  if (skill.id === 'qa-testing') return false;
  if (typeof overrides.skills[skill.id] === 'boolean') {
    return !overrides.skills[skill.id];
  }
  return skill.id === 'unity' ||
    skill.id.startsWith('unreal-') ||
    [...skill.technologyIds, ...skill.requiredTechnologyIds]
      .some(id => unavailableTechnologyIds.has(id)) ||
    unavailableSkillPattern.test(`${skill.id} ${skill.name}`);
}

export function isUnavailableBotRole(
  roleDefinition: BotRole,
  overrides: BotAvailabilityOverrides = emptyBotAvailabilityOverrides,
): boolean {
  if (typeof overrides.roles[roleDefinition.id] === 'boolean') {
    return !overrides.roles[roleDefinition.id];
  }
  if (unavailableSkillPattern.test(`${roleDefinition.id} ${roleDefinition.name}`)) {
    return true;
  }
  const hasAvailableSkill = (skillIds: readonly string[]) => skillIds.some(id => {
    const skill = botSkills.find(item => item.id === id);
    return skill && !isUnavailableBotSkill(skill, overrides);
  });
  return !hasAvailableSkill(roleDefinition.compatibleHeadSkills) ||
    !hasAvailableSkill(roleDefinition.compatibleHandSkills);
}

export function isUnavailableBotTemplate(
  value: unknown,
  fallbackSkills: readonly string[] = [],
  fallbackRole = '',
  overrides: BotAvailabilityOverrides = emptyBotAvailabilityOverrides,
  definitionId?: string,
): boolean {
  if (definitionId && typeof overrides.definitions[definitionId] === 'boolean') {
    return !overrides.definitions[definitionId];
  }
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    return unavailableSkillPattern.test(`${fallbackRole} ${fallbackSkills.join(' ')}`);
  }
  const template = value as Record<string, unknown>;
  const roleManifest = template.roleManifest &&
      typeof template.roleManifest === 'object' &&
      !Array.isArray(template.roleManifest)
    ? template.roleManifest as Partial<BotRole>
    : undefined;
  const roleId = typeof template.roleId === 'string' ? template.roleId : '';
  const roleName = typeof roleManifest?.name === 'string' ? roleManifest.name : '';
  const role = botRoles.find(item => item.id === roleId);
  const roleWasEnabled = overrides.roles[roleId] === true;
  const fallbackRoleDefinition = botRoles.find(item =>
    item.id === fallbackRole || item.name === fallbackRole,
  );
  if ((role && isUnavailableBotRole(role, overrides)) ||
      (!roleWasEnabled && (unavailableSkillPattern.test(`${roleId} ${roleName}`) ||
        (fallbackRoleDefinition
          ? isUnavailableBotRole(fallbackRoleDefinition, overrides)
          : unavailableSkillPattern.test(fallbackRole))))) {
    return true;
  }
  const embeddedSkills = Array.isArray(template.skillManifests)
    ? template.skillManifests.filter((item): item is BotSkill =>
        Boolean(item) && typeof item === 'object' && !Array.isArray(item) &&
        typeof (item as BotSkill).id === 'string' &&
        typeof (item as BotSkill).name === 'string' &&
        typeof (item as BotSkill).category === 'string' &&
        Array.isArray((item as BotSkill).technologyIds) &&
        Array.isArray((item as BotSkill).requiredTechnologyIds))
    : [];
  if (embeddedSkills.some(skill => isUnavailableBotSkill(skill, overrides))) return true;
  const selectedIds = getBotTemplateSkillIds({
    roleId,
    headSkillIds: Array.isArray(template.headSkillIds)
      ? template.headSkillIds.filter((id): id is string => typeof id === 'string')
      : [],
    handSkillIds: Array.isArray(template.handSkillIds)
      ? template.handSkillIds.filter((id): id is string => typeof id === 'string')
      : [],
  });
  return [...selectedIds.headSkillIds, ...selectedIds.handSkillIds].some(id => {
    const skill = botSkills.find(item => item.id === id) ??
      embeddedSkills.find(item => item.id === id);
    return skill ? isUnavailableBotSkill(skill, overrides) : unavailableSkillPattern.test(id);
  }) || fallbackSkills.some(label => {
    const skill = botSkills.find(item => item.id === label || item.name === label);
    return skill
      ? isUnavailableBotSkill(skill, overrides)
      : unavailableSkillPattern.test(label);
  });
}

type BotTemplateSkillSelection = Pick<BotTemplateConfiguration, 'roleId'> & {
  headSkillIds?: readonly string[];
  handSkillIds?: readonly string[];
  headSkillId?: string;
  handSkillId?: string;
};

export function getBotTemplateSkillIds(
  configuration: BotTemplateSkillSelection,
): { headSkillIds: string[]; handSkillIds: string[] } {
  return {
    headSkillIds: [...new Set(configuration.headSkillIds ??
      (configuration.headSkillId ? [configuration.headSkillId] : []))],
    handSkillIds: [...new Set(configuration.handSkillIds ??
      (configuration.handSkillId ? [configuration.handSkillId] : []))],
  };
}

export function getBotKnowledgePackageIds(
  configuration: BotTemplateSkillSelection,
): string[] {
  const { headSkillIds, handSkillIds } = getBotTemplateSkillIds(configuration);
  return [
    `role:${configuration.roleId}`,
    ...headSkillIds.map(id => `skill:${id}`),
    ...handSkillIds.map(id => `skill:${id}`),
  ];
}

const headSkill = (
  id: string,
  name: string,
  category: string,
  description: string,
  technologyIds: string[],
  topics: string[],
  officialSources: BotSkill['officialSources'],
  supportedVersions: string[] = [],
): BotSkill => ({
  id, name, kind: 'HEAD', category, description, technologyIds,
  requiredTechnologyIds: [], compatibleRoleIds: [], tools: [],
  supportedVersions, permissions: [], knowledgeTopics: topics,
  procedures: [
    `Rozpoznaj wersję i kontekst ${name} przed dobraniem rozwiązania.`,
    `Weryfikuj rekomendacje względem oficjalnej dokumentacji ${name}.`,
    'Oddzielaj potwierdzone fakty od niezweryfikowanych założeń.',
  ],
  competencyTests: [
    `Wyjaśnij podstawowe pojęcia ${name} na podstawie wskazanych źródeł.`,
    `Zdiagnozuj przykładowy problem dotyczący ${name} i uzasadnij kroki.`,
  ],
  validation: [
    'Weryfikacja odpowiedzi przez kryteria testu i wskazane źródła.',
    'Brak środowiska wykonawczego oznacza test niewykonany.',
  ],
  officialSources,
});

const handSkill = (
  id: string,
  name: string,
  category: string,
  description: string,
  requiredTechnologyIds: string[],
  compatibleRoleIds: string[],
  tools: string[],
  permissions: string[],
  topics: string[],
  procedures: string[],
  competencyTests: string[],
  validation: string[],
): BotSkill => ({
  id, name, kind: 'HAND', category, description, technologyIds: [],
  requiredTechnologyIds, compatibleRoleIds, tools, supportedVersions: [],
  permissions, knowledgeTopics: topics, procedures, competencyTests,
  validation, officialSources: [],
});

const role = (
  id: string,
  name: string,
  category: string,
  description: string,
  compatibleHeadSkills: string[],
  compatibleHandSkills: string[],
  requirements: string[],
  examples: string[],
  limitations: string[],
  competencyTests: string[],
): BotRole => ({
  id, name, category, description, compatibleHeadSkills, compatibleHandSkills,
  requirements, examples, limitations, competencyTests,
});

export const botSkills: BotSkill[] = [
  headSkill('blender', 'Blender', 'Gry i 3D', 'Wiedza o Blenderze, jego API, modelowaniu, materiałach i eksporcie.', ['blender'], ['interfejs i sceny', 'mesh i topologia', 'UV i materiały', 'modyfikatory', 'rigging i animacja', 'Python API bpy', 'eksport i optymalizacja', 'debugowanie'], [{ name: 'Blender Manual', url: 'https://docs.blender.org/manual/en/latest/' }, { name: 'Blender Python API', url: 'https://docs.blender.org/api/current/' }]),
  headSkill('unreal-engine', 'Unreal Engine', 'Gry i 3D', 'Wiedza o edytorze Unreal, Blueprintach, C++ i automatyzacji.', ['unreal-engine'], ['projekty i poziomy', 'Blueprints', 'C++', 'Python Editor Scripting', 'assety i materiały', 'animacje', 'automatyzacja i testy', 'wydajność i wersje'], [{ name: 'Unreal Engine Documentation', url: 'https://dev.epicgames.com/documentation/en-us/unreal-engine' }]),
  headSkill('unity', 'Unity', 'Gry i 3D', 'Wiedza o edytorze Unity, C#, assetach i workflow gier.', ['unity'], ['sceny i prefaby', 'C# i API', 'UI', 'materiały i grafika', 'animacje', 'testowanie', 'optymalizacja'], [{ name: 'Unity Manual', url: 'https://docs.unity3d.com/Manual/' }, { name: 'Unity Scripting API', url: 'https://docs.unity3d.com/ScriptReference/' }]),
  headSkill('cpp', 'C++', 'Programowanie', 'C++17/20/23, STL, pamięć, współbieżność, testowanie i narzędzia.', ['cpp'], ['C++17/20/23', 'STL', 'pamięć i RAII', 'szablony', 'wielowątkowość', 'CMake', 'testy i debugowanie', 'profilowanie i bezpieczeństwo'], [{ name: 'C++ reference', url: 'https://en.cppreference.com/w/' }, { name: 'CMake Documentation', url: 'https://cmake.org/documentation/' }], ['C++17', 'C++20', 'C++23']),
  headSkill('csharp', 'C#', 'Programowanie', 'C#, .NET, typowanie, asynchroniczność, testowanie i bezpieczeństwo.', ['csharp'], ['C#', '.NET', 'async/await', 'kolekcje', 'testy', 'bezpieczeństwo'], [{ name: '.NET Documentation', url: 'https://learn.microsoft.com/en-us/dotnet/' }]),
  headSkill('javascript', 'JavaScript', 'Programowanie', 'JavaScript, platforma webowa, asynchroniczność i testowanie.', ['javascript'], ['ECMAScript', 'DOM', 'asynchroniczność', 'moduły', 'testy', 'bezpieczeństwo'], [{ name: 'MDN JavaScript Guide', url: 'https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide' }]),
  headSkill('nodejs', 'Node.js', 'Programowanie', 'Node.js, moduły, usługi backendowe, bezpieczeństwo i wydajność.', ['nodejs'], ['API Node.js', 'moduły', 'strumienie', 'testowanie', 'bezpieczeństwo', 'wydajność'], [{ name: 'Node.js Documentation', url: 'https://nodejs.org/docs/latest/api/' }]),
  headSkill('python', 'Python', 'Programowanie', 'Python, biblioteka standardowa, typowanie, testowanie i narzędzia.', ['python'], ['składnia i typowanie', 'biblioteka standardowa', 'pakiety i środowiska', 'testy', 'asynchroniczność', 'bezpieczeństwo', 'profilowanie'], [{ name: 'Python Documentation', url: 'https://docs.python.org/3/' }]),
  headSkill('react', 'React', 'Programowanie', 'React, komponenty, hooki, dostępność, testowanie i wydajność UI.', ['react'], ['komponenty i JSX', 'hooki', 'formularze i stan', 'routing', 'dostępność', 'testowanie', 'wydajność'], [{ name: 'React Documentation', url: 'https://react.dev/learn' }]),
  headSkill('flutter', 'Flutter', 'Programowanie', 'Flutter i Dart, architektura UI, testowanie oraz publikacja.', ['flutter'], ['Dart', 'widgety i layout', 'nawigacja i stan', 'dostępność', 'testy', 'integracja platformowa', 'buildy'], [{ name: 'Flutter Documentation', url: 'https://docs.flutter.dev/' }, { name: 'Dart Documentation', url: 'https://dart.dev/guides' }]),
  headSkill('figma', 'Figma', 'Grafika i multimedia', 'Figma, projektowanie interfejsów, komponenty i prototypowanie.', ['figma'], ['komponenty i warianty', 'auto layout', 'prototypy', 'tokeny projektowe', 'dostępność', 'handoff'], [{ name: 'Figma Help Center', url: 'https://help.figma.com/' }]),
  headSkill('photoshop', 'Adobe Photoshop', 'Grafika i multimedia', 'Photoshop, warstwy, maski, retusz i przygotowanie assetów.', ['photoshop'], ['warstwy i maski', 'retusz', 'kolor', 'eksport', 'automatyzacja'], [{ name: 'Adobe Photoshop User Guide', url: 'https://helpx.adobe.com/photoshop/user-guide.html' }]),
  headSkill('postgresql', 'PostgreSQL', 'Programowanie', 'PostgreSQL, projektowanie schematów, SQL, indeksy i diagnostyka.', ['postgresql'], ['SQL', 'schematy i migracje', 'indeksy', 'transakcje', 'bezpieczeństwo', 'backup i diagnostyka'], [{ name: 'PostgreSQL Documentation', url: 'https://www.postgresql.org/docs/' }]),
  headSkill('typescript', 'TypeScript', 'Programowanie', 'TypeScript, typowanie, moduły, testy i narzędzia kompilacji.', ['typescript'], ['typy i generyki', 'moduły', 'asynchroniczność', 'testowanie', 'konfiguracja kompilatora', 'bezpieczeństwo'], [{ name: 'TypeScript Handbook', url: 'https://www.typescriptlang.org/docs/handbook/intro.html' }]),
  headSkill('web-platform', 'HTML, CSS i Web APIs', 'Programowanie', 'Standardy webowe, semantyka, CSS, sieć i dostępność.', ['web-platform'], ['HTML semantyczny', 'CSS i responsywność', 'DOM', 'formularze', 'bezpieczeństwo web', 'WCAG', 'wydajność'], [{ name: 'MDN Web Docs', url: 'https://developer.mozilla.org/en-US/docs/Web' }, { name: 'W3C Standards', url: 'https://www.w3.org/standards/' }]),
  headSkill('docker', 'Docker', 'Infrastruktura', 'Obrazy, kontenery, sieci, wolumeny i bezpieczne wdrożenia.', ['docker'], ['Dockerfile', 'obrazy i cache', 'sieci i wolumeny', 'Compose', 'bezpieczeństwo', 'diagnostyka'], [{ name: 'Docker Documentation', url: 'https://docs.docker.com/' }]),
  headSkill('blender-python', 'Blender Python API', 'Gry i 3D', 'Automatyzacja Blendera przez bpy i walidacja plików.', ['blender'], ['bpy', 'dane i kontekst', 'mesh', 'materiały', 'zapis i eksport', 'uruchamianie headless', 'obsługa błędów'], [{ name: 'Blender Python API', url: 'https://docs.blender.org/api/current/' }]),
  headSkill('unreal-python', 'Unreal Editor Python', 'Gry i 3D', 'Automatyzacja edytora Unreal przez oficjalne API Pythona.', ['unreal-engine'], ['Editor Scripting', 'asset registry', 'import i eksport', 'transakcje edytora', 'wersje i ograniczenia'], [{ name: 'Unreal Python API', url: 'https://dev.epicgames.com/documentation/en-us/unreal-engine/python-api' }]),
  headSkill('davinci-resolve', 'DaVinci Resolve', 'Grafika i multimedia', 'Wiedza o montażu, kolorze, Fairlight i automatyzacji Resolve.', ['davinci-resolve'], ['timeline', 'montaż', 'kolor', 'Fairlight', 'render i eksport', 'scripting i wersje'], [{ name: 'DaVinci Resolve Support', url: 'https://www.blackmagicdesign.com/support/' }]),
  headSkill('audacity', 'Audacity', 'Grafika i multimedia', 'Edycja, analiza i eksport audio w Audacity.', ['audacity'], ['edycja i efekty', 'spektrogram', 'formaty audio', 'makra', 'eksport'], [{ name: 'Audacity Manual', url: 'https://manual.audacityteam.org/' }]),
];

botSkills.push(
  handSkill('gameplay-programming', 'Programowanie gameplay', 'Gry i 3D', 'Implementacja mechanik i zachowań runtime gry.', ['unreal-engine', 'unity', 'cpp', 'python'], ['game-designer', 'gameplay-programmer', 'game-tester', 'audio-engineer'], ['Edytor gry lub toolchain C++'], ['Odczyt i zapis zatwierdzonego projektu'], ['mechanika', 'zdarzenia', 'stan gry', 'testy runtime'], ['Odtwórz wymagania jako małą, testowalną mechanikę.', 'Uruchom testy lub oznacz brak środowiska.'], ['Implementacja mechaniki w projekcie testowym.', 'Test zachowania mechaniki.'], ['Wymaga uruchomienia gry lub testu automatycznego.', 'Zapisz log wyniku testu.']),
  handSkill('level-design', 'Projektowanie poziomów', 'Gry i 3D', 'Projektowanie przestrzeni, przepływu gracza i czytelności poziomu.', ['unreal-engine', 'unity'], ['game-designer', 'level-designer'], ['Edytor silnika gry'], ['Odczyt i zapis zatwierdzonego projektu'], ['layout', 'nawigacja', 'cele poziomu', 'punkty kontrolne'], ['Przygotuj greybox zgodny z briefem.', 'Sprawdź przejścia i warunki celu.'], ['Walidacja struktury poziomu.', 'Test nawigacji w uruchomionej grze.'], ['Test runtime wymaga dostępnego silnika.', 'Weryfikuj wynik na docelowej scenie.']),
  handSkill('low-poly-modeling', 'Modelowanie low-poly', 'Gry i 3D', 'Tworzenie zoptymalizowanej siatki o ograniczonej liczbie wielokątów.', ['blender'], ['3d-modeler', 'technical-artist'], ['Blender'], ['Uruchomienie zatwierdzonego Blendera', 'Zapis w zatwierdzonym katalogu'], ['planowanie budżetu polygonów', 'topologia', 'normalne', 'pivot', 'eksport'], ['Utwórz obiekt z geometrią zgodną z budżetem.', 'Sprawdź normalne, pivot i nazwę assetu.'], ['Generowanie modelu low-poly.', 'Walidacja liczby ścian i zapisu pliku.'], ['Wymaga dostępnego Blendera i zatwierdzonej ścieżki.', 'Wynik waliduj przez odczyt pliku.']),
  handSkill('high-poly-sculpting', 'Rzeźba high-poly', 'Gry i 3D', 'Tworzenie detali rzeźbiarskich i przygotowanie siatki high-poly.', ['blender'], ['3d-modeler', 'hard-surface-modeler', '3d-sculptor'], ['Blender'], ['Uruchomienie zatwierdzonego Blendera', 'Zapis w zatwierdzonym katalogu'], ['rzeźbienie', 'gęstość siatki', 'detal', 'retopologia'], ['Przygotuj scenę i bazową siatkę.', 'Zastosuj zatwierdzone etapy rzeźbienia.'], ['Utworzenie i ponowne otwarcie pliku testowego.', 'Walidacja geometrii.'], ['Wymaga dostępnego Blendera.', 'Wynik wizualny wymaga kontroli człowieka.']),
  handSkill('hard-surface-modeling', 'Modelowanie hard-surface', 'Gry i 3D', 'Budowanie modeli twardych powierzchni z kontrolą wymiarów i siatki.', ['blender'], ['hard-surface-modeler', '3d-modeler'], ['Blender'], ['Uruchomienie zatwierdzonego Blendera', 'Zapis w zatwierdzonym katalogu'], ['wymiary', 'bevel i normalne', 'topologia', 'warianty LOD'], ['Zbuduj bryłę bazową z podanych wymiarów.', 'Zweryfikuj bevel i normalne.'], ['Walidacja wymiarów obiektu.', 'Sprawdzenie topologii i zapisu.'], ['Wymaga referencji lub parametrów.', 'Ocena estetyczna wymaga kontroli wizualnej.']),
  handSkill('retopology', 'Retopologia', 'Gry i 3D', 'Przygotowanie kontrolowanej siatki low-poly na bazie high-poly.', ['blender'], ['3d-sculptor', '3d-modeler'], ['Blender'], ['Zapis w zatwierdzonym katalogu'], ['edge flow', 'gęstość siatki', 'deformacja', 'UV'], ['Ustal budżet siatki.', 'Zachowaj przepływ krawędzi wokół deformacji.'], ['Sprawdzenie liczby wielokątów.', 'Test deformacji na wskazanej pozie.'], ['Wymaga istniejącej siatki źródłowej.', 'Nie zatwierdzaj jakości deformacji bez testu.']),
  handSkill('uv-unwrapping', 'Rozwijanie UV', 'Gry i 3D', 'Tworzenie i walidacja map UV dla assetów 3D.', ['blender'], ['3d-modeler', 'hard-surface-modeler', 'texture-designer'], ['Blender'], ['Zapis w zatwierdzonym katalogu'], ['seams', 'texel density', 'overlap', 'pakowanie wysp'], ['Oznacz szwy i wygeneruj UV.', 'Sprawdź nakładanie i zakres UV.'], ['Test UV overlap.', 'Walidacja obecności i zakresu mapy.'], ['Wymaga siatki mesh.', 'Wynik artystyczny wymaga przeglądu tekstury.']),
  handSkill('pbr-texturing', 'Teksturowanie PBR', 'Gry i 3D', 'Przygotowanie materiałów i map PBR zgodnych z docelowym pipeline.', ['blender', 'photoshop'], ['3d-modeler', 'hard-surface-modeler', 'texture-designer', 'technical-artist', 'vfx-designer'], ['Blender lub Photoshop'], ['Odczyt materiałów wejściowych', 'Zapis w zatwierdzonym katalogu'], ['base color', 'roughness', 'metallic', 'normal map', 'kolor i format'], ['Zdefiniuj docelowy workflow PBR.', 'Zweryfikuj nazwy, kanały i format map.'], ['Walidacja wymaganych map.', 'Otworzenie materiału w docelowym programie.'], ['Wymaga wskazanego workflow i źródłowych materiałów.', 'Nie używaj zasobów bez ustalonej licencji.']),
  handSkill('rigging', 'Rigging', 'Gry i 3D', 'Tworzenie szkieletu i kontrolerów oraz walidacja deformacji.', ['blender'], ['3d-animator', 'rigger'], ['Blender'], ['Zapis w zatwierdzonym katalogu'], ['hierarchia kości', 'waga vertex groups', 'kontrolery', 'testy póz'], ['Utwórz rig zgodny ze specyfikacją.', 'Przetestuj skrajne pozy deformacji.'], ['Walidacja hierarchii kości.', 'Test deformacji siatki.'], ['Wymaga siatki i specyfikacji rig-u.', 'Poprawność deformacji wymaga testu.']),
  handSkill('3d-animation', 'Animacja 3D', 'Gry i 3D', 'Przygotowanie klatek kluczowych, animacji i eksportu.', ['blender', 'unreal-engine', 'unity'], ['3d-animator', 'rigger'], ['Blender lub zgodny silnik gry'], ['Zapis animacji w zatwierdzonym projekcie'], ['timeline', 'interpolacja', 'cykle', 'retargeting', 'eksport'], ['Zbuduj animację w granicach podanego zakresu klatek.', 'Zweryfikuj nazwy i ustawienia eksportu.'], ['Zapis i ponowne otwarcie animacji.', 'Kontrola zakresu klatek i kanałów.'], ['Wymaga rig-u lub obiektu.', 'Kontrola płynności wymaga odtworzenia animacji.']),
  handSkill('illustration', 'Ilustracja', 'Grafika i multimedia', 'Przygotowywanie ilustracji i assetów zgodnie z briefem.', ['photoshop', 'figma'], ['2d-graphic-designer', 'illustrator'], ['Photoshop lub Figma'], ['Zapis w zatwierdzonym katalogu'], ['brief', 'format i proporcje', 'kolor', 'warstwy', 'prawa do materiałów'], ['Zapisz elementy w edytowalnym formacie.', 'Sprawdź wymiary i eksport.'], ['Walidacja pliku i wymiarów.', 'Kontrola zgodności z checklistą briefu.'], ['Wymaga zatwierdzonych źródeł i praw.', 'Jakość estetyczna wymaga oceny człowieka.']),
  handSkill('image-editing', 'Edycja grafiki', 'Grafika i multimedia', 'Obróbka obrazów, warstw, masek i eksportu.', ['photoshop'], ['2d-graphic-designer', 'illustrator'], ['Photoshop'], ['Zapis w zatwierdzonym katalogu'], ['warstwy i maski', 'retusz', 'profil koloru', 'eksport'], ['Pracuj na kopii źródła.', 'Zweryfikuj profil i format eksportu.'], ['Sprawdzenie formatu i rozmiaru.', 'Ponowne otwarcie pliku wynikowego.'], ['Wymaga dostępnego programu i zatwierdzonej ścieżki.', 'Nie nadpisuj źródeł bez zgody.']),
  handSkill('ui-implementation', 'Implementacja UI', 'Programowanie', 'Wdrażanie interfejsu zgodnie z makietą i kryteriami dostępności.', ['react', 'javascript', 'flutter', 'web-platform', 'typescript'], ['ui-designer', 'frontend-developer', 'flutter-developer', 'accessibility-specialist'], ['Toolchain wybranej platformy'], ['Odczyt i zapis zatwierdzonego projektu'], ['komponenty', 'responsywność', 'stany UI', 'semantyka', 'testy'], ['Zaimplementuj mały zakres według kryteriów.', 'Uruchom analizę i testy.'], ['Build aplikacji.', 'Test widgetu/komponentu.'], ['Wymaga repozytorium i narzędzi projektu.', 'Podgląd wizualny wymaga uruchomienia aplikacji.']),
  handSkill('flutter-implementation', 'Implementacja Flutter', 'Programowanie', 'Implementacja widoków i integracji w aplikacjach Flutter.', ['flutter'], ['flutter-developer'], ['Flutter SDK i Dart'], ['Odczyt i zapis zatwierdzonego projektu'], ['widgety', 'nawigacja', 'stan', 'testy widgetów', 'build platformowy'], ['Zmodyfikuj wskazane widoki.', 'Uruchom analizę i testy widgetów.'], ['flutter analyze.', 'Test widgetu i build wybranego targetu.'], ['Wymaga lokalnego Flutter SDK.', 'Build platformowy jest niezweryfikowany bez właściwego toolchainu.']),
  handSkill('prototyping', 'Prototypowanie', 'Grafika i multimedia', 'Budowanie prototypów przepływów i interakcji.', ['figma'], ['ui-designer', 'ux-designer'], ['Figma'], ['Zapis w zatwierdzonym projekcie'], ['przepływy', 'stany', 'nawigacja', 'kryteria zadania'], ['Zmapuj ścieżkę użytkownika.', 'Dodaj interakcje i stany błędów.'], ['Test przejścia przez wszystkie ekrany.', 'Walidacja pokrycia ścieżki.'], ['Wymaga makiety lub specyfikacji.', 'Prototyp nie jest działającą implementacją.']),
  handSkill('motion-design', 'Motion design', 'Grafika i multimedia', 'Tworzenie animacji i eksport materiałów motion.', ['blender', 'davinci-resolve', 'figma'], ['motion-designer', '2d-graphic-designer', 'video-editor'], ['Blender, Resolve lub Figma'], ['Zapis w zatwierdzonym katalogu'], ['timeline', 'tempo', 'klatki', 'eksport', 'dostępność ruchu'], ['Zaplanuj ruch według briefu.', 'Weryfikuj długość i ustawienia eksportu.'], ['Walidacja metadanych renderu.', 'Podgląd odtwarzania.'], ['Wymaga programu do renderowania.', 'Kontrola jakości wymaga odtworzenia pliku.']),
  handSkill('ux-research', 'Badania UX', 'Jakość i produkt', 'Planowanie badań i synteza dostarczonych obserwacji.', ['figma'], ['ux-designer', 'product-analyst'], ['Figma lub materiały badawcze'], ['Dostęp wyłącznie do jawnie podanych danych'], ['hipotezy', 'scenariusze', 'obserwacje', 'synteza', 'prywatność'], ['Oddziel obserwacje od interpretacji.', 'Anonimizuj dane osobowe.'], ['Sprawdzenie śledzalności wniosków do danych.', 'Walidacja scenariusza badania.'], ['Nie wymyślaj wyników badań.', 'Dane uczestników muszą być legalnie udostępnione.']),
  handSkill('accessibility-audit', 'Audyt dostępności', 'Jakość i produkt', 'Kontrola interfejsu względem wskazanego standardu dostępności.', ['web-platform', 'react', 'flutter', 'figma'], ['ui-designer', 'ux-designer', 'frontend-developer', 'flutter-developer', 'qa-tester', 'accessibility-specialist', 'seo-specialist'], ['Automatyczne narzędzia testujące i przegląd manualny'], ['Odczyt interfejsu i raportowanie usterek'], ['WCAG', 'klawiatura', 'kontrast', 'etykiety', 'czytniki ekranu'], ['Uruchom automatyczne testy.', 'Zapisz oddzielnie wyniki manualne i automatyczne.'], ['Test kontrastu.', 'Test klawiatury, jeśli został faktycznie wykonany.'], ['Automatyczny audyt nie potwierdza pełnej zgodności.', 'Testy manualne nie mogą być fikcyjne.']),
  handSkill('audio-editing', 'Edycja audio', 'Grafika i multimedia', 'Edycja, czyszczenie i eksport materiału dźwiękowego.', ['audacity', 'davinci-resolve'], ['audio-engineer', 'composer', 'video-editor'], ['Audacity lub DaVinci Resolve'], ['Odczyt i zapis zatwierdzonych plików audio'], ['formaty', 'częstotliwość próbkowania', 'poziom głośności', 'szum', 'eksport'], ['Zachowaj źródło i pracuj na kopii.', 'Sprawdź parametry pliku wynikowego.'], ['Walidacja formatu i metadanych.', 'Test clippingu dostępny w adapterze.'], ['Wymaga lokalnego programu i plików.', 'Ocena odsłuchowa wymaga rzeczywistego odsłuchu.']),
  handSkill('video-editing', 'Montaż wideo', 'Grafika i multimedia', 'Montaż i eksport wideo z weryfikacją parametrów pliku.', ['davinci-resolve'], ['video-editor', 'motion-designer'], ['DaVinci Resolve'], ['Zapis w zatwierdzonym katalogu'], ['timeline', 'kodeki', 'audio', 'napisy', 'render'], ['Zachowaj oryginalne materiały.', 'Waliduj render i synchronizację.'], ['Test metadanych pliku.', 'Odtworzenie renderu.'], ['Wymaga lokalnego edytora i wystarczającej przestrzeni.', 'Nie deklaruj poprawnego renderu przed walidacją.']),
  handSkill('cpp-implementation', 'Implementacja C++', 'Programowanie', 'Implementacja i budowanie kodu C++ z testami.', ['cpp'], ['cpp-programmer', 'gameplay-programmer', 'performance-engineer'], ['Kompilator C++ i system budowania'], ['Zapis w zatwierdzonym repozytorium'], ['standard C++', 'RAII', 'obsługa błędów', 'testy', 'sanitizery'], ['Zmień ograniczony zakres.', 'Uruchom build i testy projektu.'], ['Build C++.', 'Testy jednostkowe i sanitizery, jeśli skonfigurowane.'], ['Kompilacja musi być rzeczywiście wykonana.', 'Nie uruchamiaj niezaufanych binariów.']),
  handSkill('python-automation', 'Automatyzacja Python', 'Programowanie', 'Budowa skryptów automatyzujących z testami i ograniczeniami.', ['python'], ['python-programmer', 'gameplay-programmer', 'devops-engineer'], ['Python i izolowane środowisko'], ['Zapis w zatwierdzonym repozytorium'], ['argumenty', 'walidacja wejścia', 'logowanie', 'idempotencja', 'testy'], ['Waliduj argumenty i ścieżki.', 'Uruchom testy w środowisku izolowanym.'], ['Test jednostkowy.', 'Test idempotencji.'], ['Nie wykonuj niezatwierdzonych poleceń powłoki.', 'Sekrety nie mogą trafić do logów.']),
  handSkill('backend-api', 'API backendowe', 'Programowanie', 'Projektowanie i implementacja walidowanych endpointów API.', ['typescript', 'python', 'csharp', 'javascript', 'nodejs'], ['python-programmer', 'backend-developer', 'integration-engineer', 'ai-engineer'], ['Framework serwera i testy integracyjne'], ['Zapis kodu i testów w repozytorium'], ['walidacja', 'uwierzytelnianie', 'autoryzacja', 'limity', 'idempotencja'], ['Zdefiniuj kontrakt i kody błędów.', 'Testuj dostęp właściciela i przypadki brzegowe.'], ['Test kontraktu API.', 'Test odmowy nieautoryzowanego dostępu.'], ['Testy muszą używać odizolowanego środowiska.', 'Nie ujawniaj sekretów ani danych innych użytkowników.']),
  handSkill('database-design', 'Projektowanie baz danych', 'Programowanie', 'Projektowanie schematów i migracji z ochroną danych.', ['postgresql'], ['backend-developer', 'database-engineer', 'product-analyst'], ['PostgreSQL lub zatwierdzona baza projektu'], ['Migracje wyłącznie w kontrolowanym środowisku'], ['normalizacja', 'indeksy', 'migracje', 'transakcje', 'retencja'], ['Zachowaj kompatybilność istniejących danych.', 'Testuj migrację w pustej i wypełnionej bazie.'], ['Walidacja schematu.', 'Test round-trip migracji na bazie testowej.'], ['Migracje produkcyjne wymagają zatwierdzenia.', 'Nie niszcz ani nie eksportuj danych bez zgody.']),
  handSkill('qa-testing', 'Testowanie QA', 'Jakość i produkt', 'Przygotowywanie i wykonywanie testów z raportem dowodów.', ['typescript', 'python', 'cpp', 'flutter', 'unreal-engine', 'unity', 'react', 'web-platform', 'postgresql', 'docker', 'csharp'], ['game-designer', 'gameplay-programmer', 'game-tester', 'frontend-developer', 'backend-developer', 'flutter-developer', 'database-engineer', 'integration-engineer', 'ai-engineer', 'qa-tester', 'performance-engineer', 'cpp-programmer'], ['Runner testów i środowisko izolowane'], ['Odczyt kodu oraz zapis raportów testów'], ['test wiedzy', 'test procedury', 'test narzędzia', 'test rezultatu'], ['Uruchom testy i zachowaj status oraz wynik.', 'Oznacz brakujące narzędzie jako niewykonane.'], ['Test jednostkowy.', 'Test integracyjny na izolowanych danych.'], ['Nie zaliczaj testów niewykonanych.', 'Raport musi zawierać wersję i czas wykonania.']),
  handSkill('performance-optimization', 'Optymalizacja wydajności', 'Jakość i produkt', 'Pomiar i poprawa wydajności z porównywalnymi benchmarkami.', ['cpp', 'python', 'typescript', 'postgresql', 'unreal-engine', 'unity', 'blender'], ['gameplay-programmer', '3d-modeler', 'technical-artist', 'vfx-designer', 'cpp-programmer', 'database-engineer', 'devops-engineer', 'performance-engineer'], ['Profiler lub powtarzalny benchmark'], ['Odczyt wyników benchmarku i zmiany w zatwierdzonym kodzie'], ['baseline', 'powtarzalność', 'profilowanie', 'regresja'], ['Zapisz baseline przed zmianą.', 'Powtórz pomiar w porównywalnych warunkach.'], ['Benchmark przed i po.', 'Test regresji funkcjonalnej.'], ['Nie deklaruj wzrostu bez wyników pomiaru.', 'Zapisz konfigurację środowiska.']),
  handSkill('devops-automation', 'Automatyzacja DevOps', 'Infrastruktura', 'Tworzenie bezpiecznych pipeline’ów i konfiguracji wdrożeń.', ['docker', 'python', 'typescript'], ['devops-engineer'], ['CI runner lub środowisko lokalne'], ['Zmiana konfiguracji wyłącznie w zatwierdzonym repozytorium'], ['CI/CD', 'sekrety', 'artefakty', 'health-check', 'rollback'], ['Waliduj konfigurację przed wdrożeniem.', 'Używaj sekretów z systemowego magazynu CI.'], ['Build pipeline.', 'Test artefaktu i procedury rollback.'], ['Nie wykonuj produkcyjnego deploy bez jawnej zgody.', 'Nie wypisuj sekretów.']),
  handSkill('desktop-integration', 'Integracja desktopowa', 'Programowanie', 'Bezpieczna integracja z programami i systemem operacyjnym.', ['typescript', 'python', 'cpp', 'flutter', 'blender', 'unreal-engine'], ['desktop-developer', 'integration-engineer'], ['Adapter allowlisty i proces uprawnień'], ['Uruchomienie wyłącznie zatwierdzonego programu'], ['allowlista', 'walidacja argumentów', 'katalogi dozwolone', 'audyt', 'anulowanie'], ['Sprawdź program i wersję.', 'Zweryfikuj uprawnienie przed każdą operacją.'], ['Test dostępności adaptera.', 'Test blokady ścieżki poza allowlistą.'], ['Nie uruchamiaj dowolnych poleceń systemowych.', 'Test na systemie docelowym jest wymagany.']),
  handSkill('security-review', 'Przegląd bezpieczeństwa', 'Jakość i produkt', 'Weryfikacja granic zaufania i kontroli bezpieczeństwa w zatwierdzonym zakresie.', ['typescript', 'python', 'cpp', 'postgresql', 'docker'], ['backend-developer', 'devops-engineer', 'desktop-developer', 'integration-engineer', 'ai-engineer', 'security-engineer'], ['Zakres przeglądu i upoważnienie właściciela'], ['Analiza kodu i testy wyłącznie we wskazanym projekcie'], ['walidacja wejścia', 'autoryzacja', 'sekrety', 'ścieżki', 'zależności'], ['Ogranicz przegląd do wskazanych zasobów.', 'Udokumentuj dowody i ograniczenia.'], ['Test kontroli dostępu.', 'Test walidacji wejścia w środowisku testowym.'], ['Nie testuj systemów osób trzecich bez zgody.', 'Nie ujawniaj poświadczeń.']),
  handSkill('asset-pipeline', 'Pipeline assetów', 'Gry i 3D', 'Automatyzacja walidacji i eksportu assetów do silnika.', ['blender', 'unreal-engine', 'unity', 'python'], ['technical-artist', '3d-modeler'], ['Zatwierdzony program DCC lub silnik'], ['Odczyt i zapis tylko zatwierdzonych plików'], ['formaty', 'nazewnictwo', 'skala', 'LOD', 'import'], ['Waliduj asset przed eksportem.', 'Zapisuj raport bez binarnych plików w logach.'], ['Test importu assetu.', 'Walidacja manifestu i hashy.'], ['Wymaga dostępnego adaptera.', 'Pliki pozostają w zatwierdzonym miejscu.']),
  handSkill('technical-documentation', 'Dokumentacja techniczna', 'Jakość i produkt', 'Tworzenie i walidacja dokumentacji technicznej.', ['typescript', 'python', 'web-platform'], ['technical-writer', 'scriptwriter'], ['Źródła i zweryfikowany zakres funkcji'], ['Zapis dokumentacji w repozytorium'], ['źródła', 'wersje', 'przykłady', 'linki', 'dostępność'], ['Cytuj źródła.', 'Oznacz funkcje niezweryfikowane jako takie.'], ['Sprawdzenie linków.', 'Weryfikacja przykładów w środowisku docelowym.'], ['Nie przedstawiaj planowanej funkcji jako dostępnej.', 'Nie kopiuj materiałów niezgodnie z licencją.']),
  handSkill('seo-audit', 'Audyt SEO', 'Jakość i produkt', 'Kontrola technicznych elementów SEO i struktury treści.', ['web-platform'], ['seo-specialist'], ['Dostępny serwis testowy lub dostarczony HTML'], ['Odczyt stron w zatwierdzonym zakresie'], ['metadane', 'nagłówki', 'linki', 'robots', 'dane strukturalne'], ['Oddziel wyniki crawlera od rekomendacji.', 'Sprawdzaj wyłącznie wskazaną domenę.'], ['Walidacja metadanych.', 'Test dostępności strony i robots.txt.'], ['Nie gwarantuj pozycji w wyszukiwarkach.', 'Nie skanuj niepowiązanych domen.']),
  handSkill('vfx-authoring', 'Tworzenie VFX', 'Gry i 3D', 'Przygotowanie efektów wizualnych w ramach budżetu platformy.', ['unreal-engine', 'unity', 'blender'], ['vfx-designer', 'technical-artist'], ['Edytor silnika lub Blendera'], ['Uruchomienie zatwierdzonego programu', 'Zapis w zatwierdzonym projekcie'], ['system cząsteczek', 'materiały', 'budżet GPU', 'warianty jakości'], ['Utwórz efekt z określonym czasem i parametrami.', 'Zmierz koszt na docelowej platformie.'], ['Test uruchomienia efektu.', 'Pomiar budżetu cząsteczek.'], ['Wymaga dostępnego silnika.', 'Nie przedstawiaj szacowania jako pomiaru.']),
);

export const botRoles: BotRole[] = [
  role('game-designer', 'Projektant rozgrywki', 'Gry i 3D', 'Projektuje systemy, pętle rozgrywki i kryteria balansu.', ['unreal-engine', 'unity'], ['gameplay-programming', 'level-design', 'qa-testing'], ['Cel projektu i docelowy gracz', 'Mierzalne kryteria rozgrywki'], ['Specyfikacja mechaniki', 'Plan testów balansu'], ['Nie zastępuje testów z graczami ani decyzji produktowych.'], ['Oceń spójność mechaniki z wymaganiami.', 'Przygotuj przypadki testowe balansu.']),
  role('gameplay-programmer', 'Programista gameplay', 'Gry i 3D', 'Implementuje i weryfikuje zachowania gry w silniku.', ['unreal-engine', 'unreal-python', 'unity', 'cpp', 'python'], ['gameplay-programming', 'qa-testing', 'performance-optimization'], ['Kompatybilny projekt i wersja silnika'], ['Implementacja mechaniki', 'Naprawa błędu rozgrywki'], ['Nie uruchamia dowolnych poleceń systemowych.'], ['Zaimplementuj izolowaną mechanikę i sprawdź testy.', 'Zweryfikuj zachowanie w projekcie.']),
  role('3d-modeler', 'Modelarz 3D', 'Gry i 3D', 'Tworzy i weryfikuje modele 3D w wybranym środowisku.', ['blender', 'blender-python', 'unreal-engine'], ['low-poly-modeling', 'high-poly-sculpting', 'pbr-texturing', 'uv-unwrapping'], ['Dostęp do zatwierdzonego projektu 3D'], ['Model low-poly', 'Asset gotowy do eksportu'], ['Wymaga działającego programu i jawnego dostępu do plików.'], ['Utwórz model zgodny z podanym limitem geometrii.', 'Zweryfikuj UV i eksport.']),
  role('hard-surface-modeler', 'Modelarz hard-surface', 'Gry i 3D', 'Buduje precyzyjne modele obiektów twardych powierzchni.', ['blender', 'blender-python'], ['hard-surface-modeling', 'high-poly-sculpting', 'pbr-texturing', 'uv-unwrapping'], ['Wymagania wymiarowe i referencje'], ['Model produktu', 'Element wyposażenia gry'], ['Nie potwierdza zgodności fizycznej bez danych i walidacji.'], ['Zweryfikuj siatkę i wymiary.', 'Przygotuj wariant high/low poly.']),
  role('3d-sculptor', 'Rzeźbiarz 3D', 'Gry i 3D', 'Tworzy organiczne formy i przygotowuje je do dalszego pipeline.', ['blender'], ['high-poly-sculpting', 'retopology', 'pbr-texturing'], ['Referencje i docelowa topologia'], ['Rzeźba postaci', 'Model organiczny'], ['Nie gwarantuje jakości artystycznej bez oceny człowieka.'], ['Przygotuj rzeźbę zgodnie z briefem.', 'Oceń gotowość do retopologii.']),
  role('3d-animator', 'Animator 3D', 'Gry i 3D', 'Przygotowuje i sprawdza animacje obiektów oraz postaci.', ['blender', 'unreal-engine', 'unity'], ['3d-animation', 'rigging'], ['Rig lub specyfikacja animacji'], ['Animacja cyklu chodu', 'Eksport animacji do silnika'], ['Ocena jakości ruchu wymaga kontroli wizualnej.'], ['Zweryfikuj klatki kluczowe i zakres animacji.', 'Przygotuj eksport zgodny z wymaganiami.']),
  role('rigger', 'Rigger', 'Gry i 3D', 'Tworzy i weryfikuje rig oraz hierarchię kości.', ['blender', 'unreal-engine', 'unity'], ['rigging', '3d-animation'], ['Poprawna topologia i wymagania szkieletu'], ['Rig postaci', 'Kontrola deformacji'], ['Wynik zależy od siatki i wymaga testu deformacji.'], ['Sprawdź hierarchię kości.', 'Przetestuj deformacje na zadanych pozach.']),
  role('texture-designer', 'Projektant tekstur', 'Gry i 3D', 'Przygotowuje tekstury i materiały PBR dla assetów.', ['blender', 'photoshop'], ['pbr-texturing', 'uv-unwrapping'], ['UV i docelowy standard tekstur'], ['Materiał PBR', 'Zestaw tekstur assetu'], ['Nie generuje licencjonowanych assetów bez uprawnień.'], ['Sprawdź komplet map PBR.', 'Zweryfikuj rozdzielczość i format.']),
  role('level-designer', 'Projektant poziomów', 'Gry i 3D', 'Projektuje układ poziomów i sprawdza ich czytelność oraz nawigację.', ['unreal-engine', 'unity'], ['level-design', 'gameplay-programming', 'qa-testing'], ['Brief poziomu i ograniczenia silnika'], ['Greybox poziomu', 'Przegląd przepływu gracza'], ['Testy nawigacji wymagają uruchomienia gry.'], ['Oceń pokrycie celów poziomu.', 'Przygotuj checklistę playtestu.']),
  role('technical-artist', 'Technical Artist', 'Gry i 3D', 'Łączy pipeline artystyczny z narzędziami, shaderami i wydajnością.', ['blender', 'unreal-engine', 'unreal-python', 'unity', 'python'], ['pbr-texturing', 'asset-pipeline', 'performance-optimization'], ['Zdefiniowane wymagania silnika i platformy'], ['Walidacja assetów', 'Automatyzacja importu'], ['Optymalizację potwierdzają pomiary na docelowej platformie.'], ['Zweryfikuj pipeline importu.', 'Zmierz zgodność z budżetem assetu.']),
  role('vfx-designer', 'Projektant VFX', 'Gry i 3D', 'Przygotowuje efekty wizualne i waliduje je w silniku.', ['unreal-engine', 'unity', 'blender'], ['vfx-authoring', 'pbr-texturing', 'performance-optimization'], ['Opis efektu i budżet wydajności'], ['Efekt cząsteczkowy', 'Przegląd efektu w grze'], ['Jakość i wydajność wymagają oceny uruchomionego efektu.'], ['Sprawdź ustawienia efektu.', 'Oceń budżet cząsteczek.']),
  role('game-tester', 'Tester gier', 'Gry i 3D', 'Projektuje i wykonuje testy gier oraz raportuje reprodukowalne błędy.', ['unreal-engine', 'unity', 'cpp', 'python'], ['qa-testing', 'gameplay-programming'], ['Wersja builda i kryteria akceptacji'], ['Test regresji', 'Raport błędu z krokami reprodukcji'], ['Nie oznacza testów niewykonanych jako zaliczone.'], ['Wykonaj checklistę testową.', 'Zweryfikuj reprodukowalność błędu.']),
  role('2d-graphic-designer', 'Grafik 2D', 'Grafika i multimedia', 'Projektuje materiały graficzne i przygotowuje pliki do publikacji.', ['photoshop', 'figma'], ['illustration', 'image-editing', 'motion-design'], ['Brief, format i prawa do materiałów'], ['Grafika kampanii', 'Zestaw assetów UI'], ['Nie potwierdza praw do niezweryfikowanych materiałów.'], ['Sprawdź formaty eksportu.', 'Zweryfikuj zgodność z briefem.']),
  role('illustrator', 'Ilustrator', 'Grafika i multimedia', 'Tworzy ilustracje zgodnie z briefem i określonym stylem.', ['photoshop', 'figma'], ['illustration', 'image-editing'], ['Brief i dozwolone materiały referencyjne'], ['Ilustracja postaci', 'Ikony produktu'], ['Wymaga oceny wizualnej i weryfikacji praw do assetów.'], ['Oceń kompletność elementów briefu.', 'Sprawdź przygotowanie pliku.']),
  role('ui-designer', 'Projektant UI', 'Grafika i multimedia', 'Projektuje interfejsy, komponenty oraz stany UI.', ['figma', 'web-platform', 'flutter', 'react'], ['ui-implementation', 'accessibility-audit', 'prototyping'], ['Platforma, widoki i wymagania dostępności'], ['Biblioteka komponentów', 'Responsywny ekran'], ['Makieta nie jest równoznaczna z wdrożonym interfejsem.'], ['Sprawdź stany komponentów.', 'Zweryfikuj layout w docelowych rozmiarach.']),
  role('ux-designer', 'Projektant UX', 'Grafika i multimedia', 'Analizuje przepływy użytkownika i projektuje użyteczność.', ['figma'], ['ux-research', 'prototyping', 'accessibility-audit'], ['Cele użytkowników i kontekst badania'], ['Mapa przepływu', 'Prototyp zadania'], ['Nie przedstawia hipotez jako wyników badań użytkowników.'], ['Zweryfikuj kompletność ścieżki.', 'Oznacz hipotezy wymagające badań.']),
  role('motion-designer', 'Motion Designer', 'Grafika i multimedia', 'Tworzy animowane materiały i specyfikuje ruch interfejsu.', ['blender', 'photoshop', 'figma'], ['motion-design', 'video-editing'], ['Format wyjściowy, czas i platforma'], ['Animacja UI', 'Klip promocyjny'], ['Wynik wymaga renderu i oceny wizualnej.'], ['Sprawdź timeline i ustawienia eksportu.', 'Zweryfikuj płynność animacji.']),
  role('audio-engineer', 'Dźwiękowiec', 'Grafika i multimedia', 'Edytuje i waliduje ścieżki audio oraz ich parametry.', ['audacity', 'davinci-resolve'], ['audio-editing'], ['Źródłowe pliki audio i specyfikacja docelowa'], ['Czyszczenie nagrania', 'Eksport assetu audio'], ['Nie deklaruje odsłuchu, jeśli audio nie było przetworzone.'], ['Sprawdź parametry pliku.', 'Zweryfikuj brak clippingu dostępnym testem.']),
  role('composer', 'Kompozytor', 'Grafika i multimedia', 'Przygotowuje strukturę i materiały muzyczne do produkcji.', ['audacity', 'davinci-resolve'], ['audio-editing'], ['Brief, tempo, format i zakres licencji'], ['Plan motywu', 'Przygotowanie stemów'], ['Wymaga DAW i kontroli odsłuchowej dla rezultatu audio.'], ['Sprawdź długość i strukturę eksportu.', 'Zweryfikuj prawa do źródeł.']),
  role('video-editor', 'Montażysta wideo', 'Grafika i multimedia', 'Montażuje, organizuje i weryfikuje materiał wideo.', ['davinci-resolve', 'audacity'], ['video-editing', 'motion-design', 'audio-editing'], ['Materiał źródłowy, kodek i format publikacji'], ['Montaż klipu', 'Przygotowanie napisów'], ['Render wymaga dostępnego programu i miejsca na pliki.'], ['Zweryfikuj kodek i metadane renderu.', 'Sprawdź synchronizację audio.']),
  role('cpp-programmer', 'Programista C++', 'Programowanie', 'Projektuje, implementuje i testuje oprogramowanie w C++.', ['cpp'], ['cpp-implementation', 'qa-testing', 'performance-optimization'], ['Kompilator, standard języka i kryteria testów'], ['Biblioteka C++', 'Naprawa błędu pamięci'], ['Nie deklaruje kompilacji bez wykonania kompilatora.'], ['Zbuduj projekt i uruchom testy.', 'Sprawdź diagnostykę statyczną.']),
  role('python-programmer', 'Programista Python', 'Programowanie', 'Buduje i testuje skrypty oraz usługi w Pythonie.', ['python'], ['python-automation', 'backend-api', 'qa-testing'], ['Wersja Pythona i zależności projektu'], ['Automatyzacja workflow', 'Usługa backendowa'], ['Nie instaluje pakietów ani nie uruchamia kodu bez zgody środowiska.'], ['Uruchom testy i linter.', 'Zweryfikuj obsługę błędów.']),
  role('frontend-developer', 'Frontend Developer', 'Programowanie', 'Implementuje dostępne i responsywne interfejsy webowe.', ['react', 'javascript', 'typescript', 'web-platform', 'figma'], ['ui-implementation', 'accessibility-audit', 'qa-testing'], ['Makieta lub kryteria akceptacji'], ['Widok aplikacji', 'Komponent interaktywny'], ['Ocena zachowania wymaga testu w przeglądarce.'], ['Uruchom build i testy UI.', 'Sprawdź stany mobilne.']),
  role('backend-developer', 'Backend Developer', 'Programowanie', 'Projektuje API i bezpieczne usługi backendowe.', ['typescript', 'python', 'csharp', 'javascript', 'nodejs', 'postgresql'], ['backend-api', 'database-design', 'qa-testing', 'security-review'], ['Kontrakt API i wymagania bezpieczeństwa'], ['Endpoint API', 'Usługa przetwarzania danych'], ['Nie deklaruje przeglądu bezpieczeństwa bez dowodów testowych.'], ['Uruchom testy API.', 'Zweryfikuj walidację danych i uprawnienia.']),
  role('flutter-developer', 'Flutter Developer', 'Programowanie', 'Buduje aplikacje Flutter dla urządzeń mobilnych i desktopowych.', ['flutter'], ['flutter-implementation', 'ui-implementation', 'qa-testing', 'accessibility-audit'], ['Wersja Flutter i docelowe platformy'], ['Ekran aplikacji', 'Integracja API'], ['Build dla danej platformy wymaga dostępnego toolchainu.'], ['Uruchom analizę Dart i testy widgetów.', 'Sprawdź wskazane targety.']),
  role('desktop-developer', 'Desktop Developer', 'Programowanie', 'Projektuje aplikacje desktopowe, integracje systemowe i instalatory.', ['typescript', 'python', 'cpp', 'flutter'], ['desktop-integration', 'qa-testing', 'security-review'], ['System operacyjny i model uprawnień'], ['Aplikacja desktopowa', 'Instalator'], ['Build/podpis wymaga platformowych toolchainów i certyfikatów.'], ['Zweryfikuj działanie na docelowym OS.', 'Sprawdź manifest wydania.']),
  role('database-engineer', 'Database Engineer', 'Programowanie', 'Projektuje schematy danych, migracje i strategie zapytań.', ['postgresql', 'typescript', 'python'], ['database-design', 'backend-api', 'performance-optimization'], ['Model danych i wymagania retencji'], ['Migracja schematu', 'Optymalizacja zapytania'], ['Zmiany wymagają testu na kopii danych.'], ['Uruchom walidację migracji.', 'Sprawdź plan zapytania.']),
  role('devops-engineer', 'DevOps Engineer', 'Programowanie', 'Automatyzuje buildy, wdrożenia, obserwowalność i niezawodność.', ['docker', 'python', 'typescript'], ['devops-automation', 'security-review', 'performance-optimization'], ['Konfiguracja środowiska i granice uprawnień'], ['Pipeline CI', 'Kontener aplikacji'], ['Nie wykonuje wdrożeń produkcyjnych bez zgody.'], ['Uruchom walidację pipeline.', 'Sprawdź health-check i rollback.']),
  role('integration-engineer', 'Integration Engineer', 'Programowanie', 'Łączy systemy przez wersjonowane kontrakty i bezpieczne API.', ['typescript', 'python'], ['backend-api', 'desktop-integration', 'qa-testing'], ['Dokumentacja API i dane testowe'], ['Integracja webhook', 'Adapter API'], ['Nie ujawnia sekretów i nie używa środowiska produkcyjnego bez zgody.'], ['Uruchom test kontraktu.', 'Zweryfikuj retry i idempotencję.']),
  role('ai-engineer', 'AI Engineer', 'Programowanie', 'Projektuje integracje modeli, ewaluacje i bezpieczne przepływy AI.', ['python', 'typescript'], ['backend-api', 'qa-testing', 'security-review'], ['Dostępne modele, limity i kryteria oceny'], ['Pipeline RAG', 'Ewaluacja odpowiedzi'], ['Nie utożsamia pobrania wiedzy z treningiem modelu.'], ['Uruchom zestaw ewaluacyjny.', 'Sprawdź cytowania i przypadki brzegowe.']),
  role('qa-tester', 'Tester QA', 'Jakość i produkt', 'Projektuje testy i raportuje wyniki na podstawie faktycznych wykonań.', ['typescript', 'python', 'web-platform', 'unreal-engine', 'unity'], ['qa-testing', 'accessibility-audit'], ['Kryteria akceptacji i środowisko testowe'], ['Test regresji', 'Test API'], ['Test niedostępny pozostaje niewykonany.'], ['Uruchom testy i zachowaj wyniki.', 'Powiąż błąd z kryterium.']),
  role('security-engineer', 'Security Engineer', 'Jakość i produkt', 'Ocenia granice zaufania i bezpieczne przetwarzanie danych.', ['typescript', 'python', 'cpp', 'postgresql', 'docker'], ['security-review', 'qa-testing'], ['Model zagrożeń i zakres testu'], ['Przegląd kontroli dostępu', 'Test walidacji wejścia'], ['Nie przeprowadza nieautoryzowanych testów na zewnętrznych systemach.'], ['Zweryfikuj kontrolę uprawnień.', 'Udokumentuj dowody i ograniczenia.']),
  role('performance-engineer', 'Performance Engineer', 'Jakość i produkt', 'Mierzy wydajność, identyfikuje regresje i waliduje optymalizacje.', ['cpp', 'python', 'typescript', 'unreal-engine', 'unity', 'postgresql'], ['performance-optimization', 'qa-testing'], ['Powtarzalny benchmark i środowisko docelowe'], ['Profilowanie zapytania', 'Pomiar wydajności gry'], ['Nie deklaruje poprawy bez porównywalnego pomiaru.'], ['Wykonaj benchmark przed i po.', 'Sprawdź regresje.']),
  role('product-analyst', 'Analityk produktu', 'Jakość i produkt', 'Przekształca wymagania w mierzalne hipotezy i scenariusze produktu.', ['python', 'postgresql'], ['ux-research', 'database-design'], ['Definicje metryk i źródła danych'], ['Analiza lejka', 'Specyfikacja zdarzeń'], ['Nie przedstawia hipotez jako potwierdzonych faktów.'], ['Sprawdź definicje metryk.', 'Oznacz luki i niepewność.']),
  role('technical-writer', 'Technical Writer', 'Jakość i produkt', 'Tworzy dokumentację techniczną zgodną z działającą funkcjonalnością.', ['typescript', 'python', 'web-platform'], ['technical-documentation'], ['Potwierdzone zachowanie i źródła'], ['Instrukcja API', 'Przewodnik wdrożenia'], ['Nie dokumentuje niezweryfikowanych funkcji jako dostępnych.'], ['Zweryfikuj linki i przykłady.', 'Porównaj opis z rzeczywistym interfejsem.']),
  role('seo-specialist', 'Specjalista SEO', 'Jakość i produkt', 'Analizuje strukturę treści, metadane i techniczne podstawy SEO.', ['web-platform', 'typescript'], ['seo-audit', 'accessibility-audit'], ['Dostęp do treści i kryteriów indeksowania'], ['Audyt metadanych', 'Rekomendacje struktury'], ['Nie gwarantuje pozycji w wynikach wyszukiwania.'], ['Sprawdź metadane i linkowanie.', 'Oznacz rekomendacje do pomiaru.']),
  role('accessibility-specialist', 'Specjalista dostępności', 'Jakość i produkt', 'Weryfikuje interfejsy względem standardów dostępności.', ['web-platform', 'react', 'flutter', 'figma'], ['accessibility-audit', 'ui-implementation', 'qa-testing'], ['Docelowy standard i platforma'], ['Audyt klawiatury', 'Przegląd kontrastu'], ['Automatyczne testy nie zastępują testów z użytkownikami.'], ['Uruchom audyt narzędziowy.', 'Zapisz testy manualne jako wykonane tylko po wykonaniu.']),
  role('scriptwriter', 'Scenarzysta', 'Jakość i produkt', 'Opracowuje scenariusze, dialogi i strukturę narracyjną.', ['python'], ['technical-documentation'], ['Brief, format i ograniczenia świata'], ['Scenariusz interakcji', 'Dialog postaci'], ['Nie generuje treści wbrew ograniczeniom projektu.'], ['Sprawdź zgodność z briefem.', 'Wskaż niezweryfikowane założenia.']),
];

for (const skill of botSkills.filter(item => item.kind === 'HAND')) {
  skill.compatibleRoleIds = botRoles
    .filter(roleDefinition => roleDefinition.compatibleHandSkills.includes(skill.id))
    .map(roleDefinition => roleDefinition.id);
}

export const botTemplateDefaults: BotTemplateConfiguration = {
  version: 0,
  knowledgeVersion: botKnowledgeBaseVersion,
  roleId: '',
  headSkillIds: [],
  handSkillIds: [],
  language: 'pl',
  communicationStyle: 'Rzeczowy i klarowny',
  autonomy: 'SUPERVISED',
  permissions: [],
  requiredTools: [],
  knowledgePackages: [],
  avatar: 'smart_toy',
};

export function validateBotTemplate(
  configuration: BotTemplateSkillSelection,
  catalog: { roles: readonly BotRole[]; skills: readonly BotSkill[] } = { roles: botRoles, skills: botSkills },
): string[] {
  const roleDefinition = catalog.roles.find(item => item.id === configuration.roleId);
  const { headSkillIds, handSkillIds } = getBotTemplateSkillIds(configuration);
  const heads = headSkillIds.map(id => catalog.skills.find(item => item.id === id));
  const hands = handSkillIds.map(id => catalog.skills.find(item => item.id === id));
  const errors: string[] = [];

  if (!roleDefinition) errors.push('Wybierz prawidłową rolę z katalogu.');
  if (heads.length < 1 || heads.length > 3 || heads.some(skill => !skill || skill.kind !== 'HEAD')) {
    errors.push('Wybierz od jednego do trzech prawidłowych skilli umysłowych.');
  }
  if (hands.length < 1 || hands.length > 3 || hands.some(skill => !skill || skill.kind !== 'HAND')) {
    errors.push('Wybierz od jednego do trzech prawidłowych skilli praktycznych.');
  }
  if (new Set(headSkillIds).size !== headSkillIds.length ||
      new Set(handSkillIds).size !== handSkillIds.length) {
    errors.push('Nie można wybrać tego samego skilla więcej niż raz.');
  }
  if (!roleDefinition || heads.some(skill => !skill) || hands.some(skill => !skill)) return errors;

  const validHeads = heads.filter((skill): skill is BotSkill => skill !== undefined);
  const validHands = hands.filter((skill): skill is BotSkill => skill !== undefined);
  for (const head of validHeads) {
    if (!roleDefinition.compatibleHeadSkills.includes(head.id)) {
      errors.push(`${head.name} nie jest kompatybilny z rolą ${roleDefinition.name}.`);
    }
    if (head.compatibleRoleIds.length && !head.compatibleRoleIds.includes(roleDefinition.id)) {
      errors.push(`${head.name} nie jest przeznaczony dla roli ${roleDefinition.name}.`);
    }
  }
  for (const hand of validHands) {
    if (!roleDefinition.compatibleHandSkills.includes(hand.id)) {
      errors.push(`${hand.name} nie jest kompatybilny z rolą ${roleDefinition.name}.`);
    }
    if (hand.compatibleRoleIds.length && !hand.compatibleRoleIds.includes(roleDefinition.id)) {
      errors.push(`${hand.name} nie jest przeznaczony dla roli ${roleDefinition.name}.`);
    }
    if (!hand.requiredTechnologyIds.some(id =>
      validHeads.some(head => head.technologyIds.includes(id)))) {
      const required = hand.requiredTechnologyIds
        .map(id => catalog.skills.find(skill => skill.id === id)?.name ?? id)
        .join(' lub ');
      errors.push(`${hand.name} wymaga wiedzy ${required} lub innego kompatybilnego środowiska.`);
    }
  }
  return errors;
}

export function generateBotSkillCoverageProfiles(): BotSkillCoverageProfile[] {
  const uncovered = new Set(botSkills.map(skill => skill.id));
  const profiles: BotSkillCoverageProfile[] = [];
  const validPair = (roleDefinition: BotRole, head: BotSkill, hand: BotSkill) =>
    roleDefinition.compatibleHeadSkills.includes(head.id) &&
    roleDefinition.compatibleHandSkills.includes(hand.id) &&
    (!hand.compatibleRoleIds.length || hand.compatibleRoleIds.includes(roleDefinition.id)) &&
    hand.requiredTechnologyIds.some(id => head.technologyIds.includes(id));

  while (uncovered.size > 0) {
    const seedCandidates = botRoles.flatMap(roleDefinition => {
      const heads = roleDefinition.compatibleHeadSkills
        .map(id => botSkills.find(skill => skill.id === id))
        .filter((skill): skill is BotSkill => skill?.kind === 'HEAD');
      const hands = roleDefinition.compatibleHandSkills
        .map(id => botSkills.find(skill => skill.id === id))
        .filter((skill): skill is BotSkill => skill?.kind === 'HAND');
      return heads.flatMap(head => hands
        .filter(hand => validPair(roleDefinition, head, hand))
        .map(hand => ({ role: roleDefinition, head, hand })));
    }).filter(({ head, hand }) => uncovered.has(head.id) || uncovered.has(hand.id))
      .sort((left, right) =>
        Number(uncovered.has(right.head.id)) + Number(uncovered.has(right.hand.id)) -
          Number(uncovered.has(left.head.id)) - Number(uncovered.has(left.hand.id)) ||
        left.role.id.localeCompare(right.role.id) ||
        left.head.id.localeCompare(right.head.id) ||
        left.hand.id.localeCompare(right.hand.id));

    const seed = seedCandidates[0];
    if (!seed) {
      throw new Error(`BOT_SKILL_COVERAGE_IMPOSSIBLE:${[...uncovered].join(',')}`);
    }
    const headSkills = [seed.head];
    const handSkills = [seed.hand];
    let changed = true;
    while (changed) {
      changed = false;
      if (headSkills.length < 3) {
        const head = seed.role.compatibleHeadSkills
          .map(id => botSkills.find(skill => skill.id === id))
          .find((skill): skill is BotSkill =>
            skill?.kind === 'HEAD' &&
            !headSkills.some(selected => selected.id === skill.id) &&
            handSkills.some(hand => validPair(seed.role, skill, hand)));
        if (head) {
          headSkills.push(head);
          changed = true;
        }
      }
      if (handSkills.length < 3) {
        const hand = seed.role.compatibleHandSkills
          .map(id => botSkills.find(skill => skill.id === id))
          .find((skill): skill is BotSkill =>
            skill?.kind === 'HAND' &&
            !handSkills.some(selected => selected.id === skill.id) &&
            headSkills.some(head => validPair(seed.role, head, skill)));
        if (hand) {
          handSkills.push(hand);
          changed = true;
        }
      }
      if (headSkills.length < 3 && handSkills.length < 3) {
        const pair = seed.role.compatibleHeadSkills
          .flatMap(headId => seed.role.compatibleHandSkills.map(handId => ({
            head: botSkills.find(skill => skill.id === headId),
            hand: botSkills.find(skill => skill.id === handId),
          })))
          .find(({ head, hand }) =>
            head?.kind === 'HEAD' &&
            hand?.kind === 'HAND' &&
            !headSkills.some(selected => selected.id === head.id) &&
            !handSkills.some(selected => selected.id === hand.id) &&
            validPair(seed.role, head, hand));
        if (pair?.head && pair.hand) {
          headSkills.push(pair.head);
          handSkills.push(pair.hand);
          changed = true;
        }
      }
    }

    profiles.push({ role: seed.role, headSkills, handSkills });
    for (const skill of [...headSkills, ...handSkills]) uncovered.delete(skill.id);
  }
  return profiles;
}

export function getBotCatalog() {
  return {
    version: 1,
    knowledgeBase: {
      version: botKnowledgeBaseVersion,
      roleGuideCount: botRoles.length,
      skillGuideCount: botSkills.length,
    },
    roles: botRoles,
    skills: botSkills,
  };
}
