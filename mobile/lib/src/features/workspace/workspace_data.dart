import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';

typedef WorkspaceRole = ({
  String id,
  String name,
  String role,
  String description,
  String systemPrompt,
  List<String> skills,
  Map<String, dynamic>? template,
  Map<String, dynamic>? metrics,
});

WorkspaceRole parseWorkspaceBotDefinition(Object? value) {
  final role = _object(value);
  final template = role['template'] == null ? null : _object(role['template']);
  return (
    id: _id(role['id']),
    name: _text(role['name']),
    role: _text(role['role']),
    description: _text(role['description']),
    systemPrompt: _text(role['systemPrompt']),
    skills: _list(role['skills'], _text),
    template: {
      ...?template,
      '_isOfficial': role['isOfficial'] != false,
      '_isPublic': role['isPublic'] == true,
      if (role['unavailable'] is bool) '_unavailable': role['unavailable'],
      '_sourceDefinitionId': role['sourceDefinitionId'],
      '_sourceDeleted': role['sourceDeleted'] == true,
      '_author': role['author'],
    },
    metrics: role['metrics'] == null ? null : _object(role['metrics']),
  );
}

typedef WorkspaceFile = ({String id, String filename, int sizeBytes});
typedef WorkspaceDocument = ({
  String id,
  String filename,
  int version,
  String? teamId,
});
typedef WorkspaceProject = ({
  String id,
  String name,
  String projectType,
  String description,
  String? repository,
  String? mainGithubAccountId,
  String brief,
  String repositoryContext,
  bool isWorking,
  List<WorkspaceFile> files,
  List<WorkspaceDocument> documents,
  List<WorkspaceTask> tasks,
});
typedef WorkspaceProjectDraft = ({
  String id,
  String name,
  String projectType,
  String description,
  String? repository,
  String? mainGithubAccountId,
  String brief,
  String repositoryContext,
  String? teamId,
  String? teamTemplateId,
  List<WorkspaceFile> files,
  int taskCount,
  List<WorkspaceTask> tasks,
});
typedef WorkspaceSchedule = ({
  String timezone,
  bool enabled,
  List<int> days,
  String startTime,
  String endTime,
  List<WorkspaceCalendarException> exceptions,
});
typedef WorkspaceTeamScheduleWindow = ({int day, String start, String end});
typedef WorkspaceTeamSchedule = ({
  String timezone,
  bool enabled,
  bool allTeams,
  List<String> teamIds,
  List<WorkspaceTeamScheduleWindow> windows,
  List<WorkspaceCalendarException> exceptions,
});
typedef WorkspaceCalendarActivity = ({
  String id,
  String date,
  String createdAt,
  String kind,
  String title,
  String status,
  String detail,
  String? teamName,
  String? projectName,
  int? credits,
});
typedef WorkspaceCalendarActivityResult = ({
  List<WorkspaceCalendarActivity> activities,
  bool truncated,
});

WorkspaceCalendarActivityResult parseWorkspaceCalendarActivityResult(
  Object? value,
) {
  final result = _object(value);
  return (
    activities: _list(result['activities'], (value) {
      final activity = _object(value);
      final date = _id(activity['date']);
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
          DateTime.tryParse(date)?.toIso8601String().substring(0, 10) != date) {
        _invalidResponse();
      }
      final credits = activity['credits'];
      return (
        id: _id(activity['id']),
        date: date,
        createdAt: _text(activity['createdAt']),
        kind: _id(activity['kind']),
        title: _text(activity['title']),
        status: _id(activity['status']),
        detail: _text(activity['detail']),
        teamName: _nullableText(activity['teamName']),
        projectName: _nullableText(activity['projectName']),
        credits: credits == null ? null : _integer(credits),
      );
    }),
    truncated: _boolean(result['truncated']),
  );
}

typedef WorkspaceCalendarException = ({
  String date,
  List<({String start, String end})> windows,
});

WorkspaceTeamSchedule parseWorkspaceTeamSchedule(Object? value) {
  final schedule = _object(value);
  final windows = _list(schedule['windows'], (value) {
    final window = _object(value);
    final day = _integer(window['day']);
    final start = _id(window['start']);
    final end = _id(window['end']);
    final time = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');
    if (day > 6 ||
        !time.hasMatch(start) ||
        !time.hasMatch(end) ||
        start.compareTo(end) >= 0) {
      _invalidResponse();
    }
    return (day: day, start: start, end: end);
  });
  if (windows.length > 28) _invalidResponse();
  final teamIds = _list(schedule['teamIds'] ?? <dynamic>[], _id);
  if (teamIds.length > 1000 || teamIds.toSet().length != teamIds.length) {
    _invalidResponse();
  }
  return (
    timezone: _id(schedule['timezone']),
    enabled: _boolean(schedule['enabled']),
    allTeams: schedule['allTeams'] == null
        ? true
        : _boolean(schedule['allTeams']),
    teamIds: teamIds,
    windows: windows,
    exceptions: parseWorkspaceCalendarExceptions(schedule['exceptions']),
  );
}

typedef WorkspaceCostTeamUsage = ({
  String? teamId,
  int spentMicros,
  int actionCount,
});
typedef WorkspaceCostForecastSchedules = ({
  WorkspaceTeamSchedule? global,
  Map<String, WorkspaceTeamSchedule> teams,
});

WorkspaceCostForecastSchedules? _parseCostForecastSchedules(Object? value) {
  if (value == null) return null;
  final schedules = _object(value);
  final global = schedules['global'] == null
      ? null
      : parseWorkspaceTeamSchedule(schedules['global']);
  return (
    global: global,
    teams: parseWorkspaceTeamSchedules(schedules['teams']),
  );
}

Map<String, WorkspaceTeamSchedule> parseWorkspaceTeamSchedules(Object? value) {
  final schedules = _object(value ?? <String, dynamic>{});
  final result = <String, WorkspaceTeamSchedule>{};
  for (final entry in schedules.entries) {
    final teamId = _id(entry.key);
    final schedule = _object(entry.value);
    result[teamId] = parseWorkspaceTeamSchedule({
      ...schedule,
      'allTeams': false,
      'teamIds': [teamId],
    });
  }
  return result;
}

List<Map<String, dynamic>> workspaceTeamScheduleWindowsJson(
  List<WorkspaceTeamScheduleWindow> windows,
) => [
  for (final window in windows)
    {'day': window.day, 'start': window.start, 'end': window.end},
];

List<WorkspaceCalendarException> parseWorkspaceCalendarExceptions(
  Object? value,
) {
  final dates = <String>{};
  final result = _list(value ?? <dynamic>[], (value) {
    final exception = _object(value);
    final date = _id(exception['date']);
    final parsed = DateTime.tryParse(date);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        parsed == null ||
        parsed.toIso8601String().substring(0, 10) != date ||
        !dates.add(date)) {
      _invalidResponse();
    }
    final windows = _list(exception['windows'], (value) {
      final window = _object(value);
      final start = _id(window['start']), end = _id(window['end']);
      final time = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');
      if (!time.hasMatch(start) ||
          !time.hasMatch(end) ||
          start.compareTo(end) >= 0) {
        _invalidResponse();
      }
      return (start: start, end: end);
    });
    if (windows.length > 4) _invalidResponse();
    return (date: date, windows: windows);
  });
  if (result.length > 366) _invalidResponse();
  return result;
}

List<Map<String, dynamic>> workspaceCalendarExceptionsJson(
  List<WorkspaceCalendarException> exceptions,
) => [
  for (final exception in exceptions)
    {
      'date': exception.date,
      'windows': [
        for (final window in exception.windows)
          {'start': window.start, 'end': window.end},
      ],
    },
];
typedef WorkspaceStage = ({String id, String title, String status});
typedef WorkspaceMember = ({
  String id,
  String botId,
  String? parentId,
  String? definitionId,
  String name,
  String status,
  WorkspaceSchedule? schedule,
  List<WorkspaceStage> stages,
});
typedef WorkspaceTask = ({
  String id,
  String title,
  String description,
  String? botId,
  String? teamId,
  String? milestoneId,
  String status,
  String priority,
  bool isStart,
  int? estimatedMinutes,
  List<String> acceptanceCriteria,
  List<String> fileScopes,
  List<String> inputs,
  List<String> outputs,
  List<String> dependencyIds,
  List<WorkspaceTaskConnection> connections,
  WorkspaceTaskPosition? canvasPosition,
  List<WorkspaceSubtask> subtasks,
});
typedef WorkspaceSubtask = ({
  String id,
  int number,
  String title,
  String description,
  String status,
  String priority,
  String? botId,
  String? executionPrompt,
  int? estimatedMinutes,
  List<String> acceptanceCriteria,
  List<String> fileScopes,
  List<String> inputs,
  List<String> outputs,
  List<String> dependencyIds,
});
typedef WorkspaceTaskConnection = ({
  String dependsOnTaskId,
  String outputPort,
  String inputPort,
});
typedef WorkspaceTaskPosition = ({double x, double y});
typedef WorkspaceTeam = ({
  String id,
  String name,
  String description,
  String? projectId,
  String leaderProvider,
  List<String> templateBotIds,
  String updatedAt,
  bool isWorking,
  List<WorkspaceMember> members,
  List<WorkspaceTask> tasks,
});
typedef WorkspaceRepository = ({String id, String fullName, bool canPush});
typedef WorkspaceRepositoryPage = ({
  List<WorkspaceRepository> repositories,
  int? nextPage,
});
typedef WorkspaceAccount = ({
  String id,
  String login,
  bool active,
  List<String> scopes,
});
typedef WorkspaceRepositoryEvidence = ({
  String branch,
  String commit,
  List<String> paths,
  bool partial,
});
typedef WorkspaceAnalysis = ({
  String id,
  String phase,
  String? parentAnalysisId,
  String requestKey,
  String status,
  String model,
  int? estimatedCostMicros,
  int reservationHeldMicros,
  String? errorMessage,
  String? summary,
  int? addedTaskCount,
  int updatedTaskCount,
  Map<String, dynamic>? proposal,
  String? sourceVersion,
  WorkspaceRepositoryEvidence? repositoryEvidence,
  bool applied,
  bool chatReply,
  String? instructions,
  String? scopeMilestoneId,
  List<String> attachmentNames,
  bool staged,
  int? batchIndex,
  int? batchTotal,
  int pendingStageCount,
  String? stagedError,
  List<({String phase, DateTime at})> events,
});
typedef WorkspaceAnalysisInfo = ({
  bool enabled,
  String model,
  int maximumCostMicros,
  int chatMaximumCostMicros,
  List<WorkspaceAnalysis> analyses,
});
typedef WorkspaceSdkPolicy = ({int monthlyExtraLimitMinor, String updatedAt});
typedef WorkspaceQuota = ({
  String name,
  bool unlimited,
  num entitlement,
  num used,
  num remainingPercentage,
  num overage,
  bool overageAllowed,
  String? resetDate,
});
typedef WorkspaceCreditAccount = ({
  String id,
  String login,
  bool active,
  String? refreshStatus,
  String? fetchedAt,
  bool? autoAvailable,
  bool quotaKnown,
  List<WorkspaceQuota> quotas,
  String? errorMessage,
});
typedef WorkspaceCosts = ({
  WorkspaceBotEarnings? botEarnings,
  WorkspaceCostEstimate? estimate,
  WorkspaceAiPolicy? aiPolicy,
  int? aiCalls,
  WorkspaceSdkPolicy? sdkPolicy,
  bool sdkExecutionAvailable,
  bool metadataEnabled,
  List<WorkspaceCreditAccount> accounts,
  String aiMonth,
  String aiModel,
  int aiSpentMicros,
  int aiReservedMicros,
  int aiUnknownCount,
  List<({String kind, String status, int? costMicros})> aiRecent,
  List<({String month, int spentMicros, int actionCount})> aiMonthlyHistory,
  List<({String kind, int spentMicros, int actionCount})> aiCompletedWorkByKind,
  List<WorkspaceCostTeamUsage> aiTeamUsage,
  WorkspaceCostForecastSchedules? aiForecastSchedules,
  WorkspaceCostForecast? aiForecast,
});
typedef WorkspaceBotEarnings = ({
  String date,
  String month,
  int todayMicros,
  int monthMicros,
  int todayRewardCount,
  int monthRewardCount,
  List<({String period, int earnedMicros, int rewardCount})> dailyHistory,
  List<({String period, int earnedMicros, int rewardCount})> monthlyHistory,
});

WorkspaceBotEarnings? _parseBotEarnings(Object? value) {
  if (value == null) return null;
  final earnings = _object(value);
  final date = _id(earnings['date']);
  final month = _id(earnings['month']);
  if (earnings['timezone'] != 'UTC' ||
      !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
      !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
      DateTime.tryParse('${date}T00:00:00Z')
              ?.toIso8601String()
              .substring(0, 10) !=
          date ||
      !date.startsWith('$month-')) {
    _invalidResponse();
  }
  List<({String period, int earnedMicros, int rewardCount})> history(
    String key,
    String periodKey,
  ) => _list(earnings[key], (value) {
    final row = _object(value);
    final period = _id(row[periodKey]);
    final valid = periodKey == 'date'
        ? RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(period) &&
              DateTime.tryParse('${period}T00:00:00Z')
                      ?.toIso8601String()
                      .substring(0, 10) ==
                  period &&
              period.startsWith('$month-') &&
              period.compareTo(date) <= 0
        : RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(period) &&
              period.compareTo(month) <= 0;
    if (!valid) _invalidResponse();
    return (
      period: period,
      earnedMicros: _integer(row['earnedMicros']),
      rewardCount: _integer(row['rewardCount']),
    );
  });
  final daily = history('dailyHistory', 'date');
  final monthly = history('monthlyHistory', 'month');
  final todayMicros = _integer(earnings['todayMicros']);
  final monthMicros = _integer(earnings['monthMicros']);
  final todayCount = _integer(earnings['todayRewardCount']);
  final monthCount = _integer(earnings['monthRewardCount']);
  final parsedDate = DateTime.parse('${date}T00:00:00Z');
  if (daily.length != parsedDate.day || monthly.length != 6) _invalidResponse();
  for (var i = 0; i < daily.length; i++) {
    if (daily[i].period != '$month-${(i + 1).toString().padLeft(2, '0')}') {
      _invalidResponse();
    }
  }
  for (var i = 0; i < monthly.length; i++) {
    final expected = DateTime.utc(
      parsedDate.year,
      parsedDate.month - 5 + i,
    ).toIso8601String().substring(0, 7);
    if (monthly[i].period != expected) _invalidResponse();
  }
  if (daily.last.earnedMicros != todayMicros ||
      daily.last.rewardCount != todayCount ||
      monthly.last.earnedMicros != monthMicros ||
      monthly.last.rewardCount != monthCount ||
      daily.fold<int>(0, (sum, row) => sum + row.earnedMicros) != monthMicros ||
      daily.fold<int>(0, (sum, row) => sum + row.rewardCount) != monthCount) {
    _invalidResponse();
  }
  return (
    date: date,
    month: month,
    todayMicros: todayMicros,
    monthMicros: monthMicros,
    todayRewardCount: todayCount,
    monthRewardCount: monthCount,
    dailyHistory: daily,
    monthlyHistory: monthly,
  );
}

typedef WorkspaceCostEstimate = ({
  int? monthlyLicenseMinor,
  int? extraUsageMinor,
  String month,
  String? updatedAt,
});

typedef WorkspaceCostForecast = ({
  int? endOfMonthMicros,
  int? nextMonthMicros,
  double? remainingHours,
  double? nextMonthHours,
  double sampleHours,
  int sampleCount,
  int borrowedRateTeams,
  List<String> missingTeamNames,
  List<String> unscheduledTeamNames,
  DateTime generatedAt,
});

WorkspaceCostForecast? _parseCostForecast(Object? value) {
  if (value == null) return null;
  final forecast = _object(value);
  if (forecast['method'] != 'OBSERVED_USAGE') _invalidResponse();
  int? amount(Object? value) => value == null ? null : _integer(value);
  double hours(Object? value) {
    if (value is! num || !value.isFinite || value < 0) _invalidResponse();
    return value.toDouble();
  }

  final generatedAt = DateTime.tryParse(_id(forecast['generatedAt']));
  if (generatedAt == null) _invalidResponse();
  return (
    endOfMonthMicros: amount(forecast['endOfMonthMicros']),
    nextMonthMicros: amount(forecast['nextMonthMicros']),
    remainingHours: forecast['remainingHours'] == null
        ? null
        : hours(forecast['remainingHours']),
    nextMonthHours: forecast['nextMonthHours'] == null
        ? null
        : hours(forecast['nextMonthHours']),
    sampleHours: hours(forecast['sampleHours']),
    sampleCount: _integer(forecast['sampleCount']),
    borrowedRateTeams: _integer(forecast['borrowedRateTeams']),
    missingTeamNames: _list(forecast['missingTeamNames'], _id),
    unscheduledTeamNames: _list(forecast['unscheduledTeamNames'], _id),
    generatedAt: generatedAt.toUtc(),
  );
}

WorkspaceCostForecast? forecastWorkspaceAiCosts(
  WorkspaceCosts data, {
  DateTime? now,
}) {
  final date = (now ?? DateTime.now()).toUtc();
  final forecast = data.aiForecast;
  final month = '${date.year}-${date.month.toString().padLeft(2, '0')}';
  if (data.aiMonth != month ||
      forecast == null ||
      forecast.generatedAt.year != date.year ||
      forecast.generatedAt.month != date.month) {
    return null;
  }
  return forecast;
}

String workspaceCostForecastExplanation(WorkspaceCosts data) {
  final forecast = forecastWorkspaceAiCosts(data);
  if (forecast == null) {
    return 'Odśwież raport, aby pobrać aktualną prognozę z serwera.';
  }
  if (forecast.endOfMonthMicros == null || forecast.nextMonthMicros == null) {
    return forecast.missingTeamNames.isEmpty
        ? 'Brak danych z pełnych dni do prognozy. Najpierw wykonaj i rozlicz pracę AI; bieżący dzień nie jest próbką pełnego dnia.'
        : 'Brak danych z pełnych dni pracy AI dla zespołów: ${forecast.missingTeamNames.join(', ')}. Sam harmonogram nie określa kosztu; nie przenosimy stawek innych zespołów ani ręcznych analiz.';
  }
  final costBasis = data.aiSpentMicros > 0
      ? 'Koszty prognozujemy z wydanych kredytów w bieżącym miesiącu; harmonogram wpływa tylko na szacowane godziny aktywności AI. '
      : 'Prognoza według rzeczywistego tempa rozliczonych kosztów, z uwzględnieniem przestojów, nie ciągłej pracy AI. ';
  return '$costBasis'
      'Próbka z pełnych dni w ostatnich 30 dniach: ${forecast.sampleCount} rozliczonych akcji, ${(forecast.sampleHours * 60).toStringAsFixed(1)} min zmierzonej pracy AI. '
      '${forecast.unscheduledTeamNames.isNotEmpty ? 'Bez harmonogramu (${forecast.unscheduledTeamNames.join(', ')}) stosujemy zaobserwowane tempo dzienne, a nie 24 h pracy/dobę. ' : ''}'
      'Godziny są szacunkiem aktywności AI, nie zaplanowanym czasem pracy zespołów. Mała próbka oznacza dużą niepewność. '
      'Obliczenia aktualizują się po rozliczeniu kosztów lub rozpoczęciu nowego dnia UTC, nie z upływem sekund. '
      'Ręczne akcje mają osobny trend. Prognoza nie obejmuje niezmierzonych opłat GitHub/SDK.';
}

WorkspaceCostEstimate parseWorkspaceCostEstimate(Object? value) {
  final estimate = _object(value);
  int? amount(Object? value) {
    if (value == null) return null;
    final result = _integer(value);
    if (result > 100000000) _invalidResponse();
    return result;
  }

  final month = _id(estimate['month']);
  final updatedAt = _nullableId(estimate['updatedAt']);
  if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
      (updatedAt != null && DateTime.tryParse(updatedAt) == null)) {
    _invalidResponse();
  }
  return (
    monthlyLicenseMinor: amount(estimate['monthlyLicenseMinor']),
    extraUsageMinor: amount(estimate['extraUsageMinor']),
    month: month,
    updatedAt: updatedAt,
  );
}

typedef WorkspaceAiPolicy = ({
  int chatActionLimitMicros,
  int pdfActionLimitMicros,
  int analysisActionLimitMicros,
  int inputTokenLimit,
  int outputTokenLimit,
  bool complexModelEnabled,
  String? updatedAt,
});

WorkspaceAiPolicy parseWorkspaceAiPolicy(Object? value) {
  final policy = _object(value);
  final chat = _integer(policy['chatActionLimitMicros']);
  final pdf = _integer(policy['pdfActionLimitMicros']);
  final analysis = _integer(policy['analysisActionLimitMicros']);
  final input = _integer(policy['inputTokenLimit']);
  final output = _integer(policy['outputTokenLimit']);
  final version = _nullableId(policy['updatedAt']);
  if ([chat, pdf, analysis].any((limit) => limit > 10000000) ||
      input < 1000 ||
      input > 272000 ||
      output < 256 ||
      output > 32768 ||
      (version != null && DateTime.tryParse(version) == null)) {
    _invalidResponse();
  }
  return (
    chatActionLimitMicros: chat,
    pdfActionLimitMicros: pdf,
    analysisActionLimitMicros: analysis,
    inputTokenLimit: input,
    outputTokenLimit: output,
    complexModelEnabled: _boolean(policy['complexModelEnabled']),
    updatedAt: version,
  );
}

Never _invalidResponse() => throw const ApiException(
  'INVALID_WORKSPACE_RESPONSE',
  'Serwer zwrócił nieprawidłowe dane obszaru roboczego.',
);

Map<String, dynamic> _object(Object? value) =>
    value is Map<String, dynamic> ? value : _invalidResponse();
String _text(Object? value) => value is String ? value : _invalidResponse();
String _id(Object? value) {
  final id = _text(value);
  return id.isNotEmpty ? id : _invalidResponse();
}

String? _nullableId(Object? value) => value == null ? null : _id(value);
String? _nullableText(Object? value) => value == null ? null : _text(value);
bool _boolean(Object? value) => value is bool ? value : _invalidResponse();
int _integer(Object? value) =>
    value is int && value >= 0 ? value : _invalidResponse();
List<T> _list<T>(Object? value, T Function(Object?) parse) => value is List
    ? value.map(parse).toList(growable: false)
    : _invalidResponse();
String _code(Object? value, Set<String> options) {
  final code = _text(value);
  return options.contains(code) ? code : _invalidResponse();
}

WorkspaceFile parseWorkspaceFile(Object? value) {
  final file = _object(value);
  return (
    id: _id(file['id']),
    filename: _text(file['filename']),
    sizeBytes: _integer(file['sizeBytes']),
  );
}

WorkspaceTask parseWorkspaceTask(Object? value) {
  final task = _object(value);
  final minutes = task['estimatedMinutes'] == null
      ? null
      : _integer(task['estimatedMinutes']);
  final criteria = _list(task['acceptanceCriteria'] ?? [], _text);
  final rawPosition = task['canvasPosition'];
  final position = rawPosition == null ? null : _object(rawPosition);
  final x = position?['x'];
  final y = position?['y'];
  if ((minutes != null && (minutes < 1 || minutes > 10080)) ||
      criteria.length > 10 ||
      criteria.any((item) => item.trim().isEmpty || item.length > 700) ||
      (position != null &&
          (x is! num ||
              y is! num ||
              !x.isFinite ||
              !y.isFinite ||
              x < 0 ||
              y < 0 ||
              x > 10000 ||
              y > 10000))) {
    _invalidResponse();
  }
  final connections = _list(task['prerequisites'] ?? [], (value) {
    final edge = _object(value);
    return (
      dependsOnTaskId: _id(edge['dependsOnTaskId']),
      outputPort: edge['outputPort'] is String
          ? edge['outputPort'] as String
          : 'Wyjście',
      inputPort: edge['inputPort'] is String
          ? edge['inputPort'] as String
          : 'Wejście',
    );
  });
  return (
    id: _id(task['id']),
    title: _text(task['title']),
    description: _text(task['description']),
    botId: _nullableId(task['botId']),
    teamId: _nullableId(task['teamId']),
    milestoneId: _nullableText(task['milestoneId']),
    status: _code(task['status'], {
      'TODO',
      'IN_PROGRESS',
      'BLOCKED',
      'COMPLETED',
    }),
    priority: _code(task['priority'], {'LOW', 'NORMAL', 'HIGH', 'URGENT'}),
    isStart: _boolean(task['isStart'] ?? false),
    estimatedMinutes: minutes,
    acceptanceCriteria: criteria,
    fileScopes: _list(task['fileScopes'] ?? [], _text),
    inputs: _list(task['inputs'] ?? [], _text),
    outputs: _list(task['outputs'] ?? [], _text),
    dependencyIds: connections
        .map((connection) => connection.dependsOnTaskId)
        .toList(),
    connections: connections,
    canvasPosition: position == null
        ? null
        : (x: (x as num).toDouble(), y: (y as num).toDouble()),
    subtasks: _list(task['subtasks'] ?? [], (value) {
      final subtask = _object(value);
      final estimatedMinutes = subtask['estimatedMinutes'] == null
          ? null
          : _integer(subtask['estimatedMinutes']);
      final acceptanceCriteria = _list(
        subtask['acceptanceCriteria'] ?? [],
        _text,
      );
      if ((estimatedMinutes != null &&
              (estimatedMinutes < 1 || estimatedMinutes > 10080)) ||
          acceptanceCriteria.length > 10 ||
          acceptanceCriteria.any(
            (item) => item.trim().isEmpty || item.length > 700,
          )) {
        _invalidResponse();
      }
      return (
        id: _id(subtask['id']),
        number: _integer(subtask['subtaskNumber']),
        title: _text(subtask['title']),
        description: _text(subtask['description']),
        status: _code(subtask['status'], {
          'TODO',
          'IN_PROGRESS',
          'BLOCKED',
          'COMPLETED',
        }),
        priority: _code(subtask['priority'], {
          'LOW',
          'NORMAL',
          'HIGH',
          'URGENT',
        }),
        botId: _nullableId(subtask['botId']),
        executionPrompt: _nullableText(subtask['executionPrompt']),
        estimatedMinutes: estimatedMinutes,
        acceptanceCriteria: acceptanceCriteria,
        fileScopes: _list(subtask['fileScopes'] ?? [], _text),
        inputs: _list(subtask['inputs'] ?? [], _text),
        outputs: _list(subtask['outputs'] ?? [], _text),
        dependencyIds: _list(subtask['prerequisites'] ?? [], (edge) {
          final dependency = _object(edge);
          return _id(dependency['dependsOnTaskId']);
        }),
      );
    }),
  );
}

String? workspaceTaskAssignmentWarning(WorkspaceTask task) {
  const marker = 'ZESPÓŁ NIEKOMPLETNY — DECYZJA LIDERA: ';
  final details = task.description
      .split('\n')
      .where((line) => line.startsWith(marker))
      .firstOrNull;
  if (details != null) return details.substring(marker.length);
  return task.botId == null
      ? 'Zespół niekompletny: task nie ma wykonawcy. Lider musi zdecydować o przydziale lub uzupełnieniu specjalizacji.'
      : null;
}

WorkspaceAnalysis parseWorkspaceAnalysis(
  Object? value, {
  required String teamId,
}) {
  final job = _object(value);
  if (job['kind'] != 'TEAM_TASKS' || job['teamId'] != teamId) {
    _invalidResponse();
  }
  final status = _code(job['status'], {
    'QUEUED',
    'RUNNING',
    'COMPLETED',
    'FAILED',
    'UNKNOWN',
    'PAUSED',
    'CANCELLED',
  });
  final cost = job['estimatedCostMicros'] == null
      ? null
      : _integer(job['estimatedCostMicros']);
  final reserved = _integer(job['reservationHeldMicros']);
  final pending = {'QUEUED', 'RUNNING', 'UNKNOWN'}.contains(status);
  if ((pending && (cost != null || reserved <= 0)) ||
      (!pending && (cost == null || reserved != 0))) {
    _invalidResponse();
  }
  final progressResult = job['result'] == null ? null : _object(job['result']);
  final events = _list(progressResult?['analysisEvents'] ?? [], (value) {
    final event = _object(value);
    final at = DateTime.tryParse(_id(event['at']));
    if (at == null) _invalidResponse();
    return (phase: _id(event['phase']), at: at);
  });
  if (events.length > 500) _invalidResponse();
  String? summary;
  int? added;
  var updated = 0;
  Map<String, dynamic>? proposal;
  String? sourceVersion;
  WorkspaceRepositoryEvidence? repositoryEvidence;
  var applied = false;
  var pendingStageCount = 0;
  String? stagedError;
  if (status == 'COMPLETED') {
    final result = _object(job['result']);
    pendingStageCount = result['stagedComplete'] == true
        ? 0
        : _list(result['pendingMilestoneIds'] ?? [], _id).length;
    stagedError = _nullableText(result['stagedError']);
    applied = result['appliedAt'] != null;
    if (result['repositoryContext'] != null) {
      final repository = _object(result['repositoryContext']);
      final commit = _id(repository['commit']);
      final paths = _list(repository['paths'], _id);
      if (!RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(commit) ||
          paths.length > 12 ||
          paths.toSet().length != paths.length) {
        _invalidResponse();
      }
      repositoryEvidence = (
        branch: _id(repository['branch']),
        commit: commit,
        paths: paths,
        partial: _boolean(repository['partial']),
      );
    }
    summary = _id(result['summary']);
    added = _integer(result['addedTaskCount']);
    final taskIds = _list(result['taskIds'], _id);
    final updatedIds = _list(result['updatedTaskIds'] ?? [], _id);
    updated = updatedIds.length;
    if (added > 100 ||
        updated > 100 ||
        updatedIds.toSet().length != updated ||
        taskIds.length != added ||
        taskIds.toSet().length != taskIds.length) {
      _invalidResponse();
    }
    if (result['proposal'] != null) {
      proposal = _object(result['proposal']);
      _list(proposal['milestones'], (value) {
        final step = _object(value);
        _id(step['key']);
        _id(step['title']);
        _text(step['description']);
        _list(step['dependsOn'], _id);
        return step;
      });
      _list(proposal['tasks'], (value) {
        final task = _object(value);
        _id(task['title']);
        _text(task['description']);
        _code(task['priority'], {'LOW', 'NORMAL', 'HIGH', 'URGENT'});
        _list(task['dependsOn'], _id);
        _nullableId(task['botId']);
        _id(task['milestoneKey']);
        _integer(task['estimatedMinutes']);
        _list(task['acceptanceCriteria'], _id);
        return task;
      });
      sourceVersion = _id(result['sourceVersion']);
      applied = result['appliedAt'] != null;
    }
  }
  final batch = job['batch'] == null ? null : _object(job['batch']);
  final message = _nullableText(job['errorMessage']);
  if ({'FAILED', 'UNKNOWN'}.contains(status) &&
      (message == null || message.isEmpty)) {
    _invalidResponse();
  }
  return (
    id: _id(job['id']),
    phase: _code(job['phase'] ?? 'combined', {'roadmap', 'tasks', 'combined'}),
    parentAnalysisId: job['parentAnalysisId'] == null
        ? null
        : _id(job['parentAnalysisId']),
    requestKey: _id(job['requestKey']),
    status: status,
    model: _id(job['model']),
    estimatedCostMicros: cost,
    reservationHeldMicros: reserved,
    errorMessage: message,
    summary: summary,
    addedTaskCount: added,
    updatedTaskCount: updated,
    proposal: proposal,
    sourceVersion: sourceVersion,
    repositoryEvidence: repositoryEvidence,
    applied: applied,
    chatReply:
        status == 'COMPLETED' && _object(job['result'])['chatReply'] == true,
    instructions: _nullableText(job['instructions']),
    scopeMilestoneId: _nullableId(job['scopeMilestoneId']),
    attachmentNames: _list(job['attachmentNames'] ?? [], _text),
    staged: job['staged'] == true,
    batchIndex: batch == null ? null : _integer(batch['index']),
    batchTotal: batch == null ? null : _integer(batch['total']),
    pendingStageCount: pendingStageCount,
    stagedError: stagedError,
    events: events,
  );
}

WorkspaceAnalysisInfo parseWorkspaceAnalysisInfo(
  Map<String, dynamic> value, {
  required String teamId,
}) {
  final maximum = _integer(value['maximumCostMicros']);
  final chatMaximum = _integer(value['chatMaximumCostMicros']);
  if (maximum <= 0 ||
      chatMaximum <= 0 ||
      !{'ACTION', 'WALLET'}.contains(value['limitScope'])) {
    _invalidResponse();
  }
  final jobs = _list(
    value['analyses'],
    (job) => parseWorkspaceAnalysis(job, teamId: teamId),
  );
  if (jobs.length > 10 ||
      jobs.map((job) => job.id).toSet().length != jobs.length) {
    _invalidResponse();
  }
  return (
    enabled: _boolean(value['enabled']),
    model: _id(value['model']),
    maximumCostMicros: maximum,
    chatMaximumCostMicros: chatMaximum,
    analyses: jobs,
  );
}

WorkspaceSdkPolicy parseWorkspaceSdkPolicy(Object? value) {
  final policy = _object(value);
  final limit = _integer(policy['monthlyExtraLimitMinor']);
  final updatedAt = _id(policy['updatedAt']);
  if (limit > 1000000 || DateTime.tryParse(updatedAt) == null) {
    _invalidResponse();
  }
  return (monthlyExtraLimitMinor: limit, updatedAt: updatedAt);
}

num _quotaNumber(Object? value, {num minimum = 0}) =>
    value is num && value.isFinite && value >= minimum
    ? value
    : _invalidResponse();

WorkspaceCosts parseWorkspaceCosts(Map<String, dynamic> value) {
  final sdk = _object(value['sdk']);
  final ai = _object(value['openai']);
  final aiMonth = _id(ai['month']);
  final aiSpentMicros = _integer(ai['spentMicros']);
  final aiReservedMicros = _integer(ai['reservedMicros']);
  final aiUnknownCount = _integer(ai['unknownCount']);
  if (sdk['model'] != 'auto' ||
      sdk['currency'] != 'USD' ||
      ai['currency'] != 'USD' ||
      !{'ACTION', 'WALLET'}.contains(ai['limitScope']) ||
      ai['maximumActionLimitMicros'] != 10000000 ||
      sdk['providerBudgetManagedByApplication'] != false ||
      !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(aiMonth) ||
      aiSpentMicros < 0 ||
      aiReservedMicros < 0 ||
      aiUnknownCount < 0) {
    _invalidResponse();
  }
  return (
    estimate: value['estimate'] == null
        ? null
        : parseWorkspaceCostEstimate(value['estimate']),
    aiPolicy: ai['policy'] == null
        ? null
        : parseWorkspaceAiPolicy(ai['policy']),
    aiCalls: ai['calls'] == null ? null : _integer(ai['calls']),
    sdkPolicy: sdk['policy'] == null
        ? null
        : parseWorkspaceSdkPolicy(sdk['policy']),
    sdkExecutionAvailable: _boolean(sdk['executionAvailable']),
    metadataEnabled: _boolean(sdk['metadataEnabled']),
    accounts: _list(sdk['accounts'], (value) {
      final account = _object(value);
      final metadata = account['metadata'] == null
          ? null
          : _object(account['metadata']);
      final status = metadata == null
          ? null
          : _code(metadata['status'], {'QUEUED', 'RUNNING', 'READY', 'FAILED'});
      final fetched = metadata == null
          ? null
          : _nullableText(metadata['fetchedAt']);
      final rawQuota = metadata?['quota'];
      final quotaKnown = rawQuota != null;
      if (status == 'READY' && (!quotaKnown || fetched == null)) {
        _invalidResponse();
      }
      final quotas = quotaKnown
          ? _object(_object(rawQuota)['quotaSnapshots'])
          : <String, dynamic>{};
      return (
        id: _id(account['id']),
        login: _id(account['login']),
        active: _text(account['status']) == 'ACTIVE',
        refreshStatus: status,
        fetchedAt: fetched,
        autoAvailable: metadata?['autoAvailable'] == null
            ? null
            : _boolean(metadata!['autoAvailable']),
        quotaKnown: quotaKnown,
        errorMessage: metadata == null
            ? null
            : _nullableText(metadata['errorMessage']),
        quotas: [
          for (final entry in quotas.entries)
            (() {
              final quota = _object(entry.value);
              final unlimited = _boolean(quota['isUnlimitedEntitlement']);
              final entitlement = _quotaNumber(
                quota['entitlementRequests'],
                minimum: -1,
              );
              if (!unlimited && entitlement < 0) _invalidResponse();
              return (
                name: entry.key,
                unlimited: unlimited,
                entitlement: entitlement,
                used: _quotaNumber(quota['usedRequests']),
                remainingPercentage: _quotaNumber(
                  quota['remainingPercentage'],
                  minimum: -double.maxFinite,
                ),
                overage: _quotaNumber(quota['overage']),
                overageAllowed: _boolean(
                  quota['overageAllowedWithExhaustedQuota'],
                ),
                resetDate: _nullableText(quota['resetDate']),
              );
            })(),
        ],
      );
    }),
    botEarnings: _parseBotEarnings(value['botEarnings']),
    aiMonth: aiMonth,
    aiModel: _id(ai['model']),
    aiSpentMicros: aiSpentMicros,
    aiReservedMicros: aiReservedMicros,
    aiUnknownCount: aiUnknownCount,
    aiMonthlyHistory: _list(ai['monthlyHistory'], (value) {
      final row = _object(value);
      final month = _id(row['month']);
      final spentMicros = _integer(row['spentMicros']);
      final actionCount = _integer(row['actionCount']);
      if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
          spentMicros < 0 ||
          actionCount < 0) {
        _invalidResponse();
      }
      return (month: month, spentMicros: spentMicros, actionCount: actionCount);
    }),
    aiCompletedWorkByKind: _list(ai['completedWorkByKind'], (value) {
      final row = _object(value);
      final kind = _code(row['kind'], {
        'TEAM_TASKS',
        'TEAM_COORDINATION',
        'REPOSITORY_CONTEXT',
        'PROJECT_BRIEF_SPECIFICATION',
        'WORKSPACE_CHAT',
        'PROJECT_BRIEF',
        'DIAGNOSTIC',
      });
      final spentMicros = _integer(row['spentMicros']);
      final actionCount = _integer(row['actionCount']);
      if (spentMicros < 0 || actionCount < 0) _invalidResponse();
      return (kind: kind, spentMicros: spentMicros, actionCount: actionCount);
    }),
    aiTeamUsage: _list(ai['teamUsage'] ?? <dynamic>[], (value) {
      final row = _object(value);
      final spentMicros = _integer(row['spentMicros']);
      final actionCount = _integer(row['actionCount']);
      return (
        teamId: _nullableId(row['teamId']),
        spentMicros: spentMicros,
        actionCount: actionCount,
      );
    }),
    aiForecastSchedules: _parseCostForecastSchedules(ai['forecastSchedules']),
    aiForecast: _parseCostForecast(ai['forecast']),
    aiRecent: _list(ai['recent'], (value) {
      final job = _object(value);
      final status = _code(job['status'], {
        'QUEUED',
        'RUNNING',
        'COMPLETED',
        'FAILED',
        'UNKNOWN',
        'PAUSED',
        'CANCELLED',
      });
      final cost = job['estimatedCostMicros'] == null
          ? null
          : _integer(job['estimatedCostMicros']);
      if (({'COMPLETED', 'FAILED', 'PAUSED', 'CANCELLED'}.contains(status) &&
              cost == null) ||
          ({'QUEUED', 'RUNNING'}.contains(status) && cost != null)) {
        _invalidResponse();
      }
      return (
        kind: _code(job['kind'], {
          'TEAM_TASKS',
          'TEAM_COORDINATION',
          'REPOSITORY_CONTEXT',
          'PROJECT_BRIEF_SPECIFICATION',
          'PROJECT_BRIEF',
          'DIAGNOSTIC',
        }),
        status: status,
        costMicros: cost,
      );
    }),
  );
}

class WorkspaceData {
  const WorkspaceData({
    required this.roles,
    required this.projects,
    required this.teams,
    this.drafts = const [],
    this.mandatoryLeaderBotIds = const {},
  });

  factory WorkspaceData.fromJson(Map<String, dynamic> json) => WorkspaceData(
    mandatoryLeaderBotIds: _list(json['teams'], (value) {
      final team = _object(value);
      return _list(team['bots'], (value) {
        final bot = _object(_object(value)['bot']);
        return bot['mandatoryOpenAiLeader'] == true ? _id(bot['id']) : null;
      }).whereType<String>();
    }).expand((ids) => ids).toSet(),
    drafts: _list(json['drafts'] ?? <dynamic>[], (value) {
      final draft = _object(value);
      return (
        id: _id(draft['id']),
        name: _text(draft['name']),
        projectType: _code(draft['projectType'] ?? 'APPLICATION_CREATION', {
          'APPLICATION_CREATION',
          'APPLICATION_MAINTENANCE',
        }),
        description: _text(draft['description']),
        repository: _nullableText(draft['repository']),
        mainGithubAccountId: _nullableId(draft['mainGithubAccountId']),
        brief: _text(draft['brief']),
        repositoryContext: _text(draft['repositoryContext']),
        teamId: _nullableId(draft['teamId']),
        teamTemplateId: _nullableId(draft['teamTemplateId']),
        files: _list(draft['files'], parseWorkspaceFile),
        taskCount: _integer(draft['taskCount']),
        tasks: _list(draft['tasks'] ?? <dynamic>[], parseWorkspaceTask),
      );
    }),
    roles: _list(json['definitions'], parseWorkspaceBotDefinition),
    projects: _list(json['projects'], (value) {
      final project = _object(value);
      return (
        id: _id(project['id']),
        name: _text(project['name']),
        projectType: _code(project['projectType'] ?? 'APPLICATION_CREATION', {
          'APPLICATION_CREATION',
          'APPLICATION_MAINTENANCE',
        }),
        description: _text(project['description']),
        repository: _nullableText(project['repository']),
        mainGithubAccountId: _nullableId(project['mainGithubAccountId']),
        brief: _text(project['brief']),
        repositoryContext: _text(project['repositoryContext']),
        isWorking: project['isWorking'] == null
            ? false
            : _boolean(project['isWorking']),
        files: _list(project['files'], parseWorkspaceFile),
        documents: _list(project['documents'], (value) {
          final document = _object(value);
          return (
            id: _id(document['id']),
            filename: _text(document['filename']),
            version: _integer(document['currentVersion']),
            teamId: _nullableId(document['teamId']),
          );
        }),
        tasks: _list(project['tasks'], parseWorkspaceTask),
      );
    }),
    teams: _list(json['teams'], (value) {
      final team = _object(value);
      final updatedAt = _text(team['updatedAt']);
      if (DateTime.tryParse(updatedAt) == null) _invalidResponse();
      return (
        id: _id(team['id']),
        name: _text(team['name']),
        description: _text(team['description']),
        projectId: _nullableId(team['projectId']),
        leaderProvider: _code(team['leaderProvider'] ?? 'GITHUB', {
          'GITHUB',
          'OPENAI',
        }),
        templateBotIds: _list(team['botDefinitionIds'] ?? <dynamic>[], _id),
        updatedAt: updatedAt,
        isWorking: team['isWorking'] == null
            ? false
            : _boolean(team['isWorking']),
        members: _list(team['bots'], (value) {
          final membership = _object(value);
          final bot = _object(membership['bot']);
          final botId = _id(membership['botId']);
          if (botId != _id(bot['id'])) _invalidResponse();
          return (
            id: _id(membership['id']),
            botId: botId,
            parentId: _nullableId(membership['parentId']),
            definitionId: _nullableId(bot['definitionId']),
            name: _text(bot['name']),
            status: _code(bot['status'], {
              'IDLE',
              'RUNNING',
              'PAUSED',
              'ERROR',
            }),
            schedule: bot['workSchedule'] == null
                ? null
                : parseWorkspaceSchedule(bot['workSchedule']),
            stages: _list(bot['stages'], (value) {
              final stage = _object(value);
              return (
                id: _id(stage['id']),
                title: _text(stage['title']),
                status: _text(stage['status']),
              );
            }),
          );
        }),
        tasks: _list(team['tasks'], parseWorkspaceTask),
      );
    }),
  );

  final List<WorkspaceRole> roles;
  final List<WorkspaceProject> projects;
  final List<WorkspaceTeam> teams;
  final List<WorkspaceProjectDraft> drafts;
  final Set<String> mandatoryLeaderBotIds;
}

WorkspaceSchedule parseWorkspaceSchedule(Object? value) {
  final schedule = _object(value);
  final days = _list(schedule['days'], _integer);
  final start = _text(schedule['startTime']);
  final end = _text(schedule['endTime']);
  final time = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');
  if (days.isEmpty ||
      days.length > 7 ||
      days.toSet().length != days.length ||
      days.any((day) => day < 1 || day > 7) ||
      !time.hasMatch(start) ||
      !time.hasMatch(end) ||
      end.compareTo(start) <= 0) {
    _invalidResponse();
  }
  return (
    timezone: _id(schedule['timezone']),
    enabled: _boolean(schedule['enabled']),
    days: days,
    startTime: start,
    endTime: end,
    exceptions: parseWorkspaceCalendarExceptions(schedule['exceptions']),
  );
}

String requireCreatedId(Map<String, dynamic> response, String key) =>
    _id(_object(response[key])['id']);
List<WorkspaceAccount> parseWorkspaceAccounts(Map<String, dynamic> session) =>
    _list(session['githubAccounts'], (value) {
      final account = _object(value);
      return (
        id: _id(account['id']),
        login: _text(account['login']),
        scopes: _list(account['scopes'], _text),
        active:
            _code(account['status'], {
              'ACTIVE',
              'REAUTH_REQUIRED',
              'REVOKED',
            }) ==
            'ACTIVE',
      );
    });

Future<WorkspaceRepositoryPage> loadWorkspaceRepositoryPage(
  ApiClient api,
  String accountId, {
  int page = 1,
}) async {
  if (page < 1) {
    throw ArgumentError.value(page, 'page', 'Page must be positive');
  }
  final result = await api.request(
    '/github/accounts/${Uri.encodeComponent(accountId)}/repositories?page=$page',
  );
  if (!result.containsKey('nextPage')) _invalidResponse();
  final nextPage = result['nextPage'] == null
      ? null
      : _integer(result['nextPage']);
  if (nextPage != null && nextPage != page + 1) _invalidResponse();
  final repositories = _list<WorkspaceRepository>(result['repositories'], (
    value,
  ) {
    final repository = _object(value);
    return (
      id: _id(repository['id']),
      fullName: _text(repository['fullName']),
      canPush: _boolean(repository['canPush']),
    );
  });
  return (repositories: repositories, nextPage: nextPage);
}

final workspaceDataProvider = FutureProvider<WorkspaceData>(
  (ref) async => WorkspaceData.fromJson(
    await ref
        .watch(apiClientProvider)
        .request('/workspace', receiveTimeout: const Duration(seconds: 30)),
  ),
  retry: (retryCount, error) => null,
);

final workspaceCostsProvider = FutureProvider<WorkspaceCosts>(
  (ref) async => parseWorkspaceCosts(
    await ref.watch(apiClientProvider).request('/workspace/costs'),
  ),
  retry: (retryCount, error) => null,
);

final workspaceTokenBalanceProvider = FutureProvider<num>((ref) async {
  final wallet = await ref
      .watch(apiClientProvider)
      .request('/workspace/tokens');
  final available = wallet['available'];
  if (wallet['mode'] != 'TEST' ||
      available is! num ||
      !available.isFinite ||
      available < 0) {
    throw const ApiException(
      'INVALID_WORKSPACE_RESPONSE',
      'Serwer nie zwrócił prawidłowego salda tokenów AI.',
    );
  }
  return available;
}, retry: (retryCount, error) => null);
