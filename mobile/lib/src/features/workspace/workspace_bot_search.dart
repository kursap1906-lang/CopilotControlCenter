import 'package:flutter/material.dart';

import 'bot_catalog.dart';
import 'workspace_data.dart';
import 'workspace_search.dart';

const workspaceBotSearchScope =
    'Wszystkie podane kryteria muszą być spełnione. Zakresy „od–do” są włączne. '
    'Boty bez testu wiedzy lub ocen nie pasują do zakresu nieznanego wskaźnika.';

const workspaceBotSearchFields = [
  WorkspaceSearchField('q', 'Dowolny szczegół', Icons.search),
  WorkspaceSearchField('name', 'Nazwa bota', Icons.smart_toy_outlined),
  WorkspaceSearchField('role', 'Rola', Icons.badge_outlined),
  WorkspaceSearchField('category', 'Kategoria', Icons.category_outlined),
  WorkspaceSearchField(
    'skill',
    'Dowolny skill',
    Icons.auto_awesome_outlined,
    hint: 'Np. React TypeScript',
  ),
  WorkspaceSearchField(
    'head',
    'Skill HEAD — wiedza',
    Icons.psychology_outlined,
  ),
  WorkspaceSearchField(
    'hand',
    'Skill HAND — wykonanie',
    Icons.handyman_outlined,
  ),
  WorkspaceSearchField('technology', 'Technologia', Icons.code),
  WorkspaceSearchField('description', 'Opis', Icons.description_outlined),
  WorkspaceSearchField('author', 'Autor', Icons.person_outline),
  WorkspaceSearchField(
    'knowledgeCoverageMin',
    'Wskaźnik wiedzy od (%)',
    Icons.school_outlined,
    numeric: true,
    maximum: 100,
  ),
  WorkspaceSearchField(
    'knowledgeCoverageMax',
    'Wskaźnik wiedzy do (%)',
    Icons.school_outlined,
    numeric: true,
    maximum: 100,
  ),
  WorkspaceSearchField(
    'effectivenessMin',
    'Skuteczność od (%)',
    Icons.trending_up,
    numeric: true,
    maximum: 100,
  ),
  WorkspaceSearchField(
    'effectivenessMax',
    'Skuteczność do (%)',
    Icons.trending_up,
    numeric: true,
    maximum: 100,
  ),
  WorkspaceSearchField(
    'competencyIndexMin',
    'Indeks kompetencji od (%)',
    Icons.workspace_premium_outlined,
    numeric: true,
    maximum: 100,
  ),
  WorkspaceSearchField(
    'competencyIndexMax',
    'Indeks kompetencji do (%)',
    Icons.workspace_premium_outlined,
    numeric: true,
    maximum: 100,
  ),
  WorkspaceSearchField(
    'practiceCountMin',
    'Liczba użyć od',
    Icons.history,
    numeric: true,
    integer: true,
    maximum: 2147483647,
  ),
  WorkspaceSearchField(
    'practiceCountMax',
    'Liczba użyć do',
    Icons.history,
    numeric: true,
    integer: true,
    maximum: 2147483647,
  ),
  WorkspaceSearchField(
    'ratingCountMin',
    'Liczba ocen od',
    Icons.reviews_outlined,
    numeric: true,
    integer: true,
    maximum: 2147483647,
  ),
  WorkspaceSearchField(
    'ratingCountMax',
    'Liczba ocen do',
    Icons.reviews_outlined,
    numeric: true,
    integer: true,
    maximum: 2147483647,
  ),
];

List<WorkspaceSearchField> botSearchFields(BotCatalog? catalog) => [
  for (final field in workspaceBotSearchFields)
    WorkspaceSearchField(
      field.id,
      field.label,
      field.icon,
      hint: field.hint,
      numeric: field.numeric,
      maximum: field.maximum,
      integer: field.integer,
      suggestions: switch (field.id) {
        'role' => catalog?.roles.map((role) => role.name).toList() ?? [],
        'category' =>
          (catalog?.roles.map((role) => role.category).toSet().toList() ?? [])
            ..sort(),
        'skill' => catalog?.skills.map((skill) => skill.name).toList() ?? [],
        'head' =>
          catalog?.skills
                  .where((skill) => skill.kind == 'HEAD')
                  .map((skill) => skill.name)
                  .toList() ??
              [],
        'hand' =>
          catalog?.skills
                  .where((skill) => skill.kind == 'HAND')
                  .map((skill) => skill.name)
                  .toList() ??
              [],
        _ => [],
      },
    ),
];

bool matchesWorkspaceBotSearch(
  WorkspaceSearchQuery query,
  WorkspaceRole bot,
  BotCatalog? catalog,
) => query.matches(
  workspaceBotSearchData(bot, catalog),
  numbers: {
    for (final key in [
      'knowledgeCoverage',
      'effectiveness',
      'competencyIndex',
      'practiceCount',
      'ratingCount',
    ])
      key: key == 'knowledgeCoverage' && bot.metrics?['knowledgeTested'] != true
          ? null
          : bot.metrics?[key] is num
          ? bot.metrics![key] as num
          : null,
  },
);

Map<String, Iterable<String>> workspaceBotSearchData(
  WorkspaceRole bot,
  BotCatalog? catalog,
) {
  final template = bot.template;
  final effectiveCatalog = catalog?.forDefinition(template);
  final role = effectiveCatalog?.roles
      .where((role) => role.id == template?['roleId'] || role.name == bot.role)
      .firstOrNull;
  List<String> ids(String plural, String singular) {
    final list = template?[plural];
    if (list is List) return list.whereType<String>().toList();
    final value = template?[singular];
    return value is String ? [value] : [];
  }

  final headIds = ids('headSkillIds', 'headSkillId');
  final handIds = ids('handSkillIds', 'handSkillId');
  final rawSkills = template?['skillManifests'];
  final manifests = rawSkills is List
      ? rawSkills.whereType<Map>()
      : const <Map>[];
  Iterable<String> manifestNames(String kind) => manifests
      .where((skill) => skill['kind'] == kind)
      .map((skill) => skill['name'])
      .whereType<String>();
  final roleManifest = template?['roleManifest'];
  final rawRole = roleManifest is Map ? roleManifest : const {};
  final skills =
      effectiveCatalog?.skills
          .where(
            (skill) =>
                headIds.contains(skill.id) ||
                handIds.contains(skill.id) ||
                bot.skills.contains(skill.name) ||
                bot.skills.contains(skill.id),
          )
          .toList() ??
      [];
  final fields = <String, Iterable<String>>{
    'name': [bot.name],
    'role': [
      bot.role,
      if (template?['roleId'] is String) template!['roleId'] as String,
      if (rawRole['name'] is String) rawRole['name'] as String,
      if (role != null) role.name,
    ],
    'category': [
      if (template?['category'] is String) template!['category'] as String,
      if (role != null) role.category,
      if (rawRole['category'] is String) rawRole['category'] as String,
    ],
    'description': [bot.description],
    'skill': [
      ...bot.skills,
      ...headIds,
      ...handIds,
      ...skills.map((skill) => skill.name),
      ...manifestNames('HEAD'),
      ...manifestNames('HAND'),
    ],
    'head': [
      ...headIds,
      ...manifestNames('HEAD'),
      ...skills
          .where((skill) => skill.kind == 'HEAD')
          .map((skill) => skill.name),
    ],
    'hand': [
      ...handIds,
      ...manifestNames('HAND'),
      ...skills
          .where((skill) => skill.kind == 'HAND')
          .map((skill) => skill.name),
    ],
    'technology': [
      for (final manifest in manifests)
        for (final key in ['technologyIds', 'requiredTechnologyIds'])
          if (manifest[key] is List)
            ...(manifest[key] as List).whereType<String>(),
      for (final skill in skills) ...[
        ...skill.technologyIds,
        ...skill.requiredTechnologyIds,
      ],
    ],
    'author': [
      if (template?['_author'] is String) template!['_author'] as String,
    ],
  };
  return {...fields, 'q': fields.values.expand((values) => values)};
}
