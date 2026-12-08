import 'package:flutter/material.dart';

import 'bot_catalog.dart';
import 'workspace_search.dart';

const workspaceRoleSearchFields = [
  WorkspaceSearchField('q', 'Dowolny szczegół', Icons.search),
  WorkspaceSearchField('name', 'Nazwa roli', Icons.badge_outlined),
  WorkspaceSearchField('category', 'Kategoria', Icons.category_outlined),
  WorkspaceSearchField('description', 'Opis roli', Icons.description_outlined),
  WorkspaceSearchField('skill', 'Zgodny skill', Icons.auto_awesome_outlined),
  WorkspaceSearchField('requirements', 'Wymagania', Icons.checklist),
  WorkspaceSearchField(
    'availability',
    'Dostępność',
    Icons.lock_outline,
    options: {'available': 'Dostępne', 'blocked': 'Zablokowane'},
  ),
];

const workspaceSkillSearchFields = [
  WorkspaceSearchField('q', 'Dowolny szczegół', Icons.search),
  WorkspaceSearchField('name', 'Nazwa skilla', Icons.auto_awesome_outlined),
  WorkspaceSearchField('category', 'Kategoria', Icons.category_outlined),
  WorkspaceSearchField(
    'description',
    'Opis skilla',
    Icons.description_outlined,
  ),
  WorkspaceSearchField('technology', 'Technologia', Icons.code),
  WorkspaceSearchField('role', 'Zgodna rola', Icons.badge_outlined),
  WorkspaceSearchField('tools', 'Narzędzia', Icons.handyman_outlined),
  WorkspaceSearchField('version', 'Obsługiwana wersja', Icons.history),
  WorkspaceSearchField('topics', 'Tematy wiedzy', Icons.school_outlined),
  WorkspaceSearchField(
    'availability',
    'Dostępność',
    Icons.lock_outline,
    options: {'available': 'Dostępne', 'blocked': 'Zablokowane'},
  ),
];

bool matchesWorkspaceRoleSearch(
  WorkspaceSearchQuery query,
  BotRoleManifest role,
  BotCatalog catalog,
) {
  final skillIds = [...role.compatibleHeadSkills, ...role.compatibleHandSkills];
  final fields = <String, Iterable<String>>{
    'name': [role.id, role.name],
    'category': [role.category],
    'description': [role.description],
    'requirements': role.requirements,
    'skill': [
      ...skillIds,
      ...catalog.skills
          .where((skill) => skillIds.contains(skill.id))
          .map((skill) => skill.name),
    ],
  };
  return query.matches({
    ...fields,
    'q': fields.values.expand((values) => values),
    'availability': [
      isUnavailableBotRole(role, catalog) ? 'blocked' : 'available',
    ],
  });
}

bool matchesWorkspaceSkillSearch(
  WorkspaceSearchQuery query,
  BotSkillManifest skill,
  BotCatalog catalog,
) {
  final fields = <String, Iterable<String>>{
    'name': [skill.id, skill.name],
    'category': [skill.category],
    'description': [skill.description],
    'technology': [...skill.technologyIds, ...skill.requiredTechnologyIds],
    'role': [
      ...skill.compatibleRoleIds,
      ...catalog.roles
          .where(
            (role) =>
                role.compatibleHeadSkills.contains(skill.id) ||
                role.compatibleHandSkills.contains(skill.id) ||
                skill.compatibleRoleIds.contains(role.id),
          )
          .map((role) => role.name),
    ],
    'tools': skill.tools,
    'version': skill.supportedVersions,
    'topics': skill.knowledgeTopics,
  };
  return query.matches({
    ...fields,
    'q': fields.values.expand((values) => values),
    'availability': [
      isUnavailableBotSkill(skill, catalog) ? 'blocked' : 'available',
    ],
  });
}
