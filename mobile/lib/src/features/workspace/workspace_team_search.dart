import 'package:flutter/material.dart';

import 'workspace_bot_search.dart';
import 'workspace_data.dart';
import 'workspace_search.dart';

const workspaceTeamSearchFields = [
  WorkspaceSearchField('q', 'Dowolny szczegół', Icons.search),
  WorkspaceSearchField('name', 'Nazwa zespołu', Icons.groups_outlined),
  WorkspaceSearchField('description', 'Opis', Icons.description_outlined),
  WorkspaceSearchField('bot', 'Bot w zespole', Icons.smart_toy_outlined),
  WorkspaceSearchField('role', 'Rola bota w zespole', Icons.badge_outlined),
  WorkspaceSearchField(
    'skill',
    'Skill bota w zespole',
    Icons.auto_awesome_outlined,
  ),
  WorkspaceSearchField(
    'source',
    'Źródło zespołu',
    Icons.folder_copy_outlined,
    options: {'template': 'Szablon', 'project': 'Projekt'},
  ),
  WorkspaceSearchField(
    'status',
    'Stan pracy',
    Icons.pending_actions,
    options: {'working': 'Pracuje', 'idle': 'Nie pracuje'},
  ),
  WorkspaceSearchField(
    'botCountMin',
    'Liczba botów od',
    Icons.groups_outlined,
    numeric: true,
    integer: true,
    maximum: 2147483647,
  ),
  WorkspaceSearchField(
    'botCountMax',
    'Liczba botów do',
    Icons.groups_outlined,
    numeric: true,
    integer: true,
    maximum: 2147483647,
  ),
];

bool matchesWorkspaceTeamSearch(
  WorkspaceSearchQuery query,
  WorkspaceTeam team,
  List<WorkspaceRole> roles,
) {
  final ids = team.members.isNotEmpty
      ? team.members
            .map((member) => member.definitionId)
            .whereType<String>()
            .toSet()
      : team.templateBotIds.toSet();
  final definitions = roles.where((role) => ids.contains(role.id)).toList();
  final botFields = definitions
      .map((bot) => workspaceBotSearchData(bot, null))
      .toList();
  final botNames = [
    ...team.members.map((member) => member.name),
    ...definitions.map((bot) => bot.name),
  ];
  final roleNames = botFields
      .expand((fields) => fields['role'] ?? const <String>[])
      .toList();
  final skills = botFields
      .expand((fields) => fields['skill'] ?? const <String>[])
      .toList();
  return query.matches(
    {
      'q': [team.name, team.description, ...botNames, ...roleNames, ...skills],
      'name': [team.name],
      'description': [team.description],
      'bot': botNames,
      'role': roleNames,
      'skill': skills,
      'source': [team.projectId == null ? 'template' : 'project'],
      'status': [team.isWorking ? 'working' : 'idle'],
    },
    numbers: {
      'botCount': team.members.isNotEmpty
          ? team.members.length
          : team.templateBotIds.length,
    },
  );
}
