import 'dart:math';

import '../../core/api.dart';
import 'workspace_data.dart';

const _unavailableBotSkillPattern =
    r'\b(?:unity|unreal|blender|3d)\b|rigging|rigger|mesh|retopolog|low[- ]poly|sculpt|rzeźb';

bool _isUnavailableLabel(String? value) =>
    value != null &&
    RegExp(_unavailableBotSkillPattern, caseSensitive: false).hasMatch(value);

bool isUnavailableBotSkill(BotSkillManifest skill, [BotCatalog? catalog]) {
  if (skill.id == 'qa-testing') return false;
  final override = catalog?.availabilityOverrides['skills']?[skill.id];
  if (override is bool) return !override;
  return _isUnavailableLabel('${skill.id} ${skill.name}') ||
      [
        ...skill.technologyIds,
        ...skill.requiredTechnologyIds,
      ].any((id) => id == 'unity' || id == 'unreal-engine');
}

bool isUnavailableBotRole(BotRoleManifest role, [BotCatalog? catalog]) {
  final override = catalog?.availabilityOverrides['roles']?[role.id];
  if (override is bool) return !override;
  if (_isUnavailableLabel('${role.id} ${role.name}')) return true;
  if (catalog == null) return false;
  bool hasAvailableSkill(List<String> ids) => ids.any((id) {
    final skill = catalog.skills.where((item) => item.id == id).firstOrNull;
    return skill != null && !isUnavailableBotSkill(skill, catalog);
  });
  return !hasAvailableSkill(role.compatibleHeadSkills) ||
      !hasAvailableSkill(role.compatibleHandSkills);
}

bool isUnavailableBotDefinition(
  WorkspaceRole definition, [
  BotCatalog? catalog,
]) {
  final unavailable = definition.template?['_unavailable'];
  if (unavailable is bool) return unavailable;
  final sourceId = definition.template?['_sourceDefinitionId'];
  final sourceOverride = sourceId is String
      ? (catalog?.availabilityOverrides['definitions']?[sourceId])
      : null;
  if (sourceOverride is bool) return !sourceOverride;
  final botOverride =
      catalog?.availabilityOverrides['definitions']?[definition.id];
  if (botOverride is bool) return !botOverride;
  final template = definition.template;
  final roleManifest = template?['roleManifest'];
  final roleId = template?['roleId'];
  final roleWasEnabled =
      roleId is String &&
      catalog?.availabilityOverrides['roles']?[roleId] == true;
  if (roleManifest is Map) {
    final name = roleManifest['name'];
    if (!roleWasEnabled && _isUnavailableLabel(name is String ? name : null)) {
      return true;
    }
  }
  final fallbackRole = catalog?.roles
      .where(
        (item) => item.id == definition.role || item.name == definition.role,
      )
      .firstOrNull;
  if (!roleWasEnabled &&
      ((roleId is String && _isUnavailableLabel(roleId)) ||
          (fallbackRole != null
              ? isUnavailableBotRole(fallbackRole, catalog)
              : _isUnavailableLabel(definition.role)))) {
    return true;
  }
  final role = roleId is String
      ? catalog?.roles.where((item) => item.id == roleId).firstOrNull
      : null;
  if (role != null && isUnavailableBotRole(role, catalog)) return true;
  final selectedIds = [
    if (template?['headSkillIds'] is List)
      ...(template!['headSkillIds'] as List).whereType<String>(),
    if (template?['handSkillIds'] is List)
      ...(template!['handSkillIds'] as List).whereType<String>(),
  ];
  final manifests = template?['skillManifests'];
  if (manifests is List &&
      manifests.whereType<Map>().any((manifest) {
        final id = manifest['id'];
        final name = manifest['name'];
        final skill = id is String
            ? catalog?.skills.where((item) => item.id == id).firstOrNull
            : null;
        return skill != null
            ? isUnavailableBotSkill(skill, catalog)
            : _isUnavailableLabel('${id ?? ''} ${name ?? ''}');
      })) {
    return true;
  }
  if (selectedIds.any((id) {
    final skill = catalog?.skills.where((item) => item.id == id).firstOrNull;
    return skill != null
        ? isUnavailableBotSkill(skill, catalog)
        : _isUnavailableLabel(id);
  })) {
    return true;
  }
  return _isUnavailableLabel(definition.role) ||
      definition.skills.any((label) {
        final skill = catalog?.skills
            .where((item) => item.id == label || item.name == label)
            .firstOrNull;
        return skill != null
            ? isUnavailableBotSkill(skill, catalog)
            : _isUnavailableLabel(label);
      });
}

String newBotRequestKey() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class BotCatalog {
  const BotCatalog({
    required this.roles,
    required this.skills,
    required this.knowledgeBaseVersion,
    required this.roleGuideCount,
    required this.skillGuideCount,
    this.canCreate = false,
    this.customElements = const [],
    this.availabilityOverrides = const {},
  });

  final List<BotRoleManifest> roles;
  final List<BotSkillManifest> skills;
  final String knowledgeBaseVersion;
  final int roleGuideCount;
  final int skillGuideCount;
  final bool canCreate;
  final List<Map<String, dynamic>> customElements;
  final Map<String, Map<String, bool>> availabilityOverrides;

  bool get hasPreparedKnowledge =>
      roleGuideCount == roles.length && skillGuideCount == skills.length;

  BotCatalog forDefinition(Map<String, dynamic>? template) {
    final rawRole = template?['roleManifest'];
    final rawSkills = template?['skillManifests'];
    if (rawRole == null || rawSkills is! List) return this;
    final role = BotRoleManifest.parse(rawRole);
    final selected = rawSkills.map(BotSkillManifest.parse).toList();
    final mergedRoles = [...roles.where((item) => item.id != role.id), role];
    final mergedSkills = [
      ...skills.where((item) => !selected.any((skill) => skill.id == item.id)),
      ...selected,
    ];
    return BotCatalog(
      roles: mergedRoles,
      skills: mergedSkills,
      knowledgeBaseVersion: knowledgeBaseVersion,
      roleGuideCount: mergedRoles.length,
      skillGuideCount: mergedSkills.length,
      canCreate: canCreate,
      customElements: customElements,
      availabilityOverrides: availabilityOverrides,
    );
  }

  factory BotCatalog.parse(Object? value) {
    final catalog = _asMap(value);
    if (catalog['version'] != 1) _invalidCatalog();
    final knowledgeBase = _asMap(catalog['knowledgeBase']);
    return BotCatalog(
      roles: _asList(catalog['roles'], BotRoleManifest.parse),
      skills: _asList(catalog['skills'], BotSkillManifest.parse),
      knowledgeBaseVersion: _asText(knowledgeBase['version']),
      roleGuideCount: _asInteger(knowledgeBase['roleGuideCount']),
      skillGuideCount: _asInteger(knowledgeBase['skillGuideCount']),
      canCreate: catalog['canCreate'] == true,
      customElements: catalog['customElements'] == null
          ? const []
          : _asList(catalog['customElements'], _asMap),
      availabilityOverrides: _availabilityOverrides(
        catalog['availabilityOverrides'],
      ),
    );
  }
}

Map<String, Map<String, bool>> _availabilityOverrides(Object? value) {
  final raw = value is Map ? value : const {};
  Map<String, bool> group(String key) {
    final entries = raw[key];
    if (entries is! Map) return const {};
    return {
      for (final entry in entries.entries)
        if (entry.key is String && entry.value is bool)
          entry.key as String: entry.value as bool,
    };
  }

  return {
    'roles': group('roles'),
    'skills': group('skills'),
    'definitions': group('definitions'),
  };
}

class BotRoleManifest {
  const BotRoleManifest({
    required this.id,
    required this.name,
    required this.category,
    required this.description,
    required this.compatibleHeadSkills,
    required this.compatibleHandSkills,
    required this.requirements,
    required this.examples,
    required this.limitations,
    required this.competencyTests,
  });

  final String id;
  final String name;
  final String category;
  final String description;
  final List<String> compatibleHeadSkills;
  final List<String> compatibleHandSkills;
  final List<String> requirements;
  final List<String> examples;
  final List<String> limitations;
  final List<String> competencyTests;

  factory BotRoleManifest.parse(Object? value) {
    final json = _asMap(value);
    return BotRoleManifest(
      id: _asText(json['id']),
      name: _asText(json['name']),
      category: _asText(json['category']),
      description: _asText(json['description']),
      compatibleHeadSkills: _asStrings(json['compatibleHeadSkills']),
      compatibleHandSkills: _asStrings(json['compatibleHandSkills']),
      requirements: _asStrings(json['requirements']),
      examples: _asStrings(json['examples']),
      limitations: _asStrings(json['limitations']),
      competencyTests: _asStrings(json['competencyTests']),
    );
  }
}

class BotSkillManifest {
  const BotSkillManifest({
    required this.id,
    required this.name,
    required this.kind,
    required this.category,
    required this.description,
    required this.technologyIds,
    required this.requiredTechnologyIds,
    required this.compatibleRoleIds,
    required this.tools,
    required this.supportedVersions,
    required this.permissions,
    required this.knowledgeTopics,
    required this.procedures,
    required this.competencyTests,
    required this.validation,
    required this.officialSources,
  });

  final String id;
  final String name;
  final String kind;
  final String category;
  final String description;
  final List<String> technologyIds;
  final List<String> requiredTechnologyIds;
  final List<String> compatibleRoleIds;
  final List<String> tools;
  final List<String> supportedVersions;
  final List<String> permissions;
  final List<String> knowledgeTopics;
  final List<String> procedures;
  final List<String> competencyTests;
  final List<String> validation;
  final List<({String name, String url})> officialSources;

  factory BotSkillManifest.parse(Object? value) {
    final json = _asMap(value);
    return BotSkillManifest(
      id: _asText(json['id']),
      name: _asText(json['name']),
      kind: _asText(json['kind']),
      category: _asText(json['category']),
      description: _asText(json['description']),
      technologyIds: _asStrings(json['technologyIds']),
      requiredTechnologyIds: _asStrings(json['requiredTechnologyIds']),
      compatibleRoleIds: _asStrings(json['compatibleRoleIds']),
      tools: _asStrings(json['tools']),
      supportedVersions: _asStrings(json['supportedVersions']),
      permissions: _asStrings(json['permissions']),
      knowledgeTopics: _asStrings(json['knowledgeTopics']),
      procedures: _asStrings(json['procedures']),
      competencyTests: _asStrings(json['competencyTests']),
      validation: _asStrings(json['validation']),
      officialSources: _asList(json['officialSources'], (value) {
        final source = _asMap(value);
        final name = _asText(source['name']);
        final url = _asText(source['url']);
        final uri = Uri.tryParse(url);
        if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
          _invalidCatalog();
        }
        return (name: name, url: url);
      }),
    );
  }
}

Map<String, dynamic> _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  _invalidCatalog();
}

List<T> _asList<T>(Object? value, T Function(Object?) parse) {
  if (value is! List) _invalidCatalog();
  return value.map(parse).toList(growable: false);
}

List<String> _asStrings(Object? value) =>
    _asList(value, (item) => _asText(item));

String _asText(Object? value) {
  if (value is String && value.trim().isNotEmpty) return value;
  _invalidCatalog();
}

int _asInteger(Object? value) {
  if (value is int && value >= 0) return value;
  _invalidCatalog();
}

Never _invalidCatalog() => throw const ApiException(
  'INVALID_BOT_CATALOG',
  'Serwer zwrócił nieprawidłowy katalog ról i skilli.',
);
