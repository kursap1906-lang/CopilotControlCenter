import 'package:flutter/material.dart';

import '../../core/api.dart';
import 'workspace_shell.dart';
import 'source_statistics_charts.dart';

class SourceBotStatistics extends StatefulWidget {
  const SourceBotStatistics({required this.api, super.key});

  final ApiClient api;

  @override
  State<SourceBotStatistics> createState() => _SourceBotStatisticsState();
}

class _SourceBotStatisticsState extends State<SourceBotStatistics> {
  Map<String, dynamic>? _data;
  String? _error;
  int _page = 1;
  int _runsPage = 1;
  int _leaderPage = 1;
  int _days = 30;
  bool _loading = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.api.request(
        '/admin/source/statistics',
        queryParameters: {
          'page': _page,
          'runsPage': _runsPage,
          'leaderPage': _leaderPage,
          'days': _days,
        },
      );
      if (!mounted || generation != _generation) return;
      setState(() => _data = result);
    } on Exception catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  String _amount(dynamic value, int known, int calls, {bool usd = false}) {
    if (value is! num || known == 0) return 'niedostępne';
    final amount = usd ? '\$${(value / 1000000).toStringAsFixed(6)}' : '$value';
    return known < calls ? '$amount (niepełne: $known/$calls)' : amount;
  }

  String _elapsed(dynamic start, dynamic end) {
    if (start is! String || end is! String) return 'brak danych';
    final milliseconds = DateTime.parse(end)
        .difference(DateTime.parse(start))
        .inMilliseconds;
    return milliseconds < 0
        ? 'nieprawidłowe daty'
        : '${(milliseconds / 1000).toStringAsFixed(3)} s';
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (_loading && data == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return WorkspacePanel(
        title: 'Nie udało się wczytać statystyk',
        child: Column(
          children: [
            Text(_error!),
            TextButton(onPressed: _load, child: const Text('Spróbuj ponownie')),
          ],
        ),
      );
    }
    if (data == null || data['configured'] != true) {
      return const WorkspacePanel(
        title: 'Statystyki botów',
        child: Text('Najpierw skonfiguruj projekt Source w zakładce GitHub.'),
      );
    }
    final bots = (data['bots'] as List).cast<Map>();
    final tasks = (data['tasks'] as List).cast<Map>();
    final sdkUsage = (data['sdkUsage'] as List).cast<Map>();
    final leaderUsage = (data['leaderUsage'] as List).cast<Map>();
    final leaderTaskUsage = (data['leaderTaskUsage'] as List).cast<Map>();
    final attemptUsage = (data['attemptUsage'] as List? ?? const [])
        .cast<Map>();
    final accounts = (data['githubAccounts'] as List).cast<Map>();
    final balance = data['openRouterBalance'] as Map;
    final total = data['totalTasks'] as int;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspacePanel(
          title: 'Zakres statystyk',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final period in const {
                7: '7 dni',
                30: '30 dni',
                90: '90 dni',
                0: 'Cała historia',
              }.entries)
                ChoiceChip(
                  label: Text(period.value),
                  selected: _days == period.key,
                  onSelected: _loading
                      ? null
                      : (_) {
                          setState(() {
                            _days = period.key;
                            _page = 1;
                            _runsPage = 1;
                            _leaderPage = 1;
                          });
                          _load();
                        },
                ),
              if (_loading)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              Text('Odczyt: ${data['generatedAt'] ?? 'brak daty'}'),
            ],
          ),
        ),
        SourceStatisticsCharts(data: data),
        WorkspacePanel(
          title: 'Dostawcy i limity',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final account in accounts) ...[
                Text(
                  'GitHub: ${account['login']}${account['selected'] == true ? ' · wybrane' : ''}',
                ),
                if ((account['sdkMetadata'] as Map?)?['quota'] is! Map ||
                    (((account['sdkMetadata'] as Map)['quota']
                                    as Map)['quotaSnapshots']
                                as Map?)
                            ?.isEmpty !=
                        false)
                  const Text(
                    'Metadane limitu Copilot: niedostępne; nie są wymagane do wykonania zadania Source.',
                  )
                else
                  for (final entry
                      in (((account['sdkMetadata'] as Map)['quota']
                                  as Map)['quotaSnapshots']
                              as Map)
                          .entries)
                    Text(
                      'Limit informacyjny Copilot — ${entry.key}: wykorzystano ${(entry.value as Map)['usedRequests']} / '
                      '${(entry.value as Map)['isUnlimitedEntitlement'] == true ? 'bez limitu' : (entry.value as Map)['entitlementRequests']}'
                      ' · pozostało ${(entry.value as Map)['remainingPercentage']}%',
                    ),
                if (account['sdkMetadata'] != null)
                  Text(
                    'Stan odczytu: ${(account['sdkMetadata'] as Map)['status']} · ${(account['sdkMetadata'] as Map)['fetchedAt'] ?? 'brak daty'}',
                  ),
              ],
              if (balance['status'] == 'AVAILABLE')
                Text(
                  'Saldo konta OpenRouter (wspólne dla aplikacji): \$${(balance['remainingUsd'] as num).toStringAsFixed(6)}'
                  ' · wpłaty: \$${(balance['totalCreditsUsd'] as num).toStringAsFixed(6)}'
                  ' · zużycie: \$${(balance['totalUsageUsd'] as num).toStringAsFixed(6)}'
                  ' · odczyt: ${balance['fetchedAt']}',
                )
              else if (balance['status'] == 'ERROR')
                Text('Saldo USD OpenRouter: błąd — ${balance['message']}')
              else
                const Text(
                  'Saldo USD OpenRouter: niedostępne — nie skonfigurowano klucza zarządzającego.',
                ),
              const Text(
                'Koszt nowych wykonań SDK pochodzi z potwierdzonych generacji OpenRouter. Brak lub niepełny koszt pozostaje widoczny; mnożnik SDK nie jest kwotą USD.',
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Odśwież'),
                ),
              ),
            ],
          ),
        ),
        WorkspacePanel(
          title: 'Statystyki botów Source',
          child: bots.isEmpty
              ? const Text('Brak botów w projekcie Source.')
              : Column(
                  children: [
                    for (final bot in bots)
                      ExpansionTile(
                        title: Text('${bot['name']} · ${bot['status']}'),
                        subtitle: Text(
                          'Zadania: ${(bot['tasks'] as List).map((value) {
                            final count = value as Map;
                            return '${count['status']}: ${count['count']}';
                          }).join(', ')}',
                        ),
                        children: [
                          for (final row in leaderUsage.where(
                            (row) => row['botId'] == bot['id'],
                          ))
                            ListTile(
                              title: Text('OpenRouter · ${row['model']}'),
                              subtitle: Text(
                                'Wywołania: ${row['calls']} · wejście: ${_amount(row['inputTokens'], row['inputCalls'] as int, row['calls'] as int)}'
                                ' · wyjście: ${_amount(row['outputTokens'], row['outputCalls'] as int, row['calls'] as int)}'
                                ' · koszt zapisany: ${_amount(row['costMicros'], row['costCalls'] as int, row['calls'] as int, usd: true)}',
                              ),
                            ),
                          for (final row in sdkUsage.where(
                            (row) => row['botId'] == bot['id'],
                          ))
                            ListTile(
                              title: Text(
                                'OpenRouter (SDK BYOK) · ${row['model']}',
                              ),
                              subtitle: Text(
                                'Zadanie: ${row['taskId']} · agent: ${row['agentId'] ?? 'główny'}'
                                ' · konto repozytorium: ${accounts.where((account) => account['id'] == row['accountId']).map((account) => account['login']).firstOrNull ?? 'niedostępne'}'
                                '\nWywołania: ${row['calls']} · wejście: ${_amount(row['inputTokens'], row['inputCalls'] as int, row['calls'] as int)}'
                                ' · wyjście: ${_amount(row['outputTokens'], row['outputCalls'] as int, row['calls'] as int)}'
                                ' · cache odczyt: ${_amount(row['cacheReadTokens'], row['cacheReadCalls'] as int, row['calls'] as int)}'
                                ' · cache zapis: ${_amount(row['cacheWriteTokens'], row['cacheWriteCalls'] as int, row['calls'] as int)}'
                                ' · koszt OpenRouter: ${_amount(row['providerCostMicros'], row['providerCostCalls'] as int, row['calls'] as int, usd: true)}'
                                ' · mnożnik SDK (nie USD): ${_amount(row['billingMultiplier'], row['multiplierCalls'] as int, row['calls'] as int)}',
                              ),
                            ),
                          if (!sdkUsage.any(
                                (row) => row['botId'] == bot['id'],
                              ) &&
                              !leaderUsage.any(
                                (row) => row['botId'] == bot['id'],
                              ))
                            const ListTile(
                              title: Text(
                                'Brak zapisanych danych o użyciu modeli.',
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
        ),
        WorkspacePanel(
          title: 'Zadania i wykonawcy',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Przy tasku pokazujemy ostatnich 5 prób w zakresie. Pełna historia jest w sekcji „Każde uruchomienie SDK”.',
              ),
              if (tasks.isEmpty) const Text('Brak zadań na tej stronie.'),
              for (final task in tasks)
                ExpansionTile(
                  title: Text('${task['title']} · ${task['status']}'),
                  subtitle: Text(
                    'Przypisany bot: ${bots.where((bot) => bot['id'] == task['botId']).map((bot) => bot['name']).firstOrNull ?? 'brak'}',
                  ),
                  children: [
                    for (final attempt
                        in (task['executionAttempts'] as List? ?? const [])
                            .cast<Map>())
                      Builder(
                        builder: (_) {
                          final evidence = attempt['evidence'] is Map
                              ? attempt['evidence'] as Map
                              : const <Object?, Object?>{};
                          final report = evidence['report'] is Map
                              ? evidence['report'] as Map
                              : const <Object?, Object?>{};
                          final tests = (report['tests'] as List? ?? const [])
                              .cast<Map>();
                          final usage = attemptUsage
                              .where(
                                (row) =>
                                    row['attemptId'] == attempt['id'] &&
                                    row['calls'] is num &&
                                    (row['calls'] as num) > 0,
                              )
                              .toList();
                          return ExpansionTile(
                            title: Text(
                              'Próba Source ${attempt['attemptNumber']} · ${attempt['status']}',
                            ),
                            subtitle: Text(
                              'Gałąź: ${attempt['branch']} · baza: ${attempt['baseSha'] ?? 'brak'}'
                              ' · wynik: ${attempt['resultSha'] ?? 'brak'}'
                              ' · review: ${attempt['reviewDecision'] ?? 'brak'}',
                            ),
                            children: [
                              if (tests.isNotEmpty)
                                for (final test in tests)
                                  ListTile(
                                    title: Text(
                                      'Test: ${test['command'] ?? 'brak komendy'} · ${test['result'] ?? 'brak wyniku'}',
                                    ),
                                    subtitle: Text(
                                      '${test['details'] ?? 'Brak szczegółów'}',
                                    ),
                                  ),
                              for (final row in usage)
                                ListTile(
                                  title: Text(
                                    'Użycie ${row['model'] ?? 'nieznany model'}'
                                    '${row['agentId'] == null ? '' : ' · agent ${row['agentId']}'}',
                                  ),
                                  subtitle: Text(
                                    'Wywołania: ${row['calls']} · wejście: ${_amount(row['inputTokens'], row['inputCalls'] as int, row['calls'] as int)}'
                                    ' · wyjście: ${_amount(row['outputTokens'], row['outputCalls'] as int, row['calls'] as int)}'
                                    ' · koszt: ${_amount(row['providerCostMicros'], row['providerCostCalls'] as int, row['calls'] as int, usd: true)}',
                                  ),
                                ),
                              if (usage.isEmpty)
                                const ListTile(
                                  title: Text(
                                    'Brak telemetrii tej próby; nie oznacza to zerowego użycia.',
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    for (final run in (task['runs'] as List).cast<Map>())
                      ListTile(
                        title: Text(
                          '${(run['bot'] as Map)['name']} · ${run['status']}',
                        ),
                        subtitle: Text(
                          'Start: ${run['startedAt'] ?? 'niedostępny'} · koniec: ${run['finishedAt'] ?? 'niedostępny'}'
                          ' · testy: ${run['testsPassed'] == null
                              ? 'brak danych'
                              : run['testsPassed'] == true
                              ? 'zaliczone'
                              : 'niezaliczone'}'
                          '${run['testCommand'] == null ? '' : ' (${run['testCommand']})'}',
                        ),
                      ),
                    for (final row in sdkUsage.where(
                      (row) => row['taskId'] == task['id'],
                    ))
                      ListTile(
                        title: Text(
                          'OpenRouter (SDK BYOK) · ${row['model']} · agent: ${row['agentId'] ?? 'główny'}',
                        ),
                        subtitle: Text(
                          'Wejście: ${_amount(row['inputTokens'], row['inputCalls'] as int, row['calls'] as int)}'
                          ' · wyjście: ${_amount(row['outputTokens'], row['outputCalls'] as int, row['calls'] as int)}'
                          ' · wywołania: ${row['calls']}',
                        ),
                      ),
                    for (final row in leaderTaskUsage.where(
                      (row) => row['taskId'] == task['id'],
                    ))
                      ListTile(
                        title: Text(
                          'Lider ${bots.where((bot) => bot['id'] == row['botId']).map((bot) => bot['name']).firstOrNull ?? 'niedostępny'} · ${row['model']}',
                        ),
                        subtitle: Text(
                          'Wejście: ${_amount(row['inputTokens'], row['inputCalls'] as int, row['calls'] as int)}'
                          ' · wyjście: ${_amount(row['outputTokens'], row['outputCalls'] as int, row['calls'] as int)}'
                          ' · koszt zapisany: ${_amount(row['costMicros'], row['costCalls'] as int, row['calls'] as int, usd: true)}',
                        ),
                      ),
                    if ((task['runs'] as List).isEmpty)
                      const ListTile(
                        title: Text('Brak zarejestrowanych uruchomień SDK.'),
                      ),
                  ],
                ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    onPressed: !_loading && _page > 1
                        ? () {
                            setState(() => _page--);
                            _load();
                          }
                        : null,
                    child: const Text('Poprzednia'),
                  ),
                  Text('Strona $_page · zadań: $total'),
                  TextButton(
                    onPressed: !_loading && _page * 25 < total
                        ? () {
                            setState(() => _page++);
                            _load();
                          }
                        : null,
                    child: const Text('Następna'),
                  ),
                ],
              ),
            ],
          ),
        ),
        WorkspacePanel(
          title: 'Każde uruchomienie SDK',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Każda próba ma osobny identyfikator. Dane modeli i agentów dotyczą wybranego okresu.',
              ),
              for (final run in (data['runs'] as List? ?? const []).cast<Map>())
                ExpansionTile(
                  title: Text(
                    '${(run['task'] as Map)['title']} · ${(run['bot'] as Map)['name']} · ${run['status']}',
                  ),
                  subtitle: Text('ID: ${run['id']}'),
                  children: [
                    SelectableText(
                      'Utworzono: ${run['createdAt']}\n'
                      'Kolejka: ${run['queuedAt']}\nStart: ${run['startedAt'] ?? 'brak danych'}\n'
                      'Oczekiwanie w kolejce: ${_elapsed(run['queuedAt'], run['startedAt'])}\n'
                      'Czas wykonania: ${_elapsed(run['startedAt'], run['finishedAt'])}\n'
                      'Koniec: ${run['finishedAt'] ?? 'brak danych'}\n'
                      'Przegląd: ${run['reviewedAt'] ?? 'brak danych'}\n'
                      'Testy: ${run['testsPassed'] == null
                          ? 'brak zapisanego wyniku'
                          : run['testsPassed'] == true
                          ? 'zaliczone'
                          : 'niezaliczone'}\n'
                      'Polecenie testów: ${run['testCommand'] ?? 'brak danych'}\n'
                      'Gałąź: ${run['branchName'] ?? 'brak danych'}\n'
                      'Commit: ${run['pushedCommitSha'] ?? 'brak danych'}\n'
                      'PR: ${run['pullRequestUrl'] ?? 'brak danych'}\n'
                      'Kod błędu: ${run['errorCode'] ?? 'brak zapisanego błędu'}\n'
                      'Podsumowanie: ${run['summary'] ?? 'brak danych'}',
                    ),
                    for (final usage
                        in (data['runUsage'] as List? ?? const [])
                            .cast<Map>()
                            .where((row) => row['runId'] == run['id']))
                      ListTile(
                        title: Text(
                          '${usage['model']} · agent: ${usage['agentId'] ?? 'niepodany / sesja główna'}',
                        ),
                        subtitle: Text(
                          'Konto repozytorium: ${accounts.where((account) => account['id'] == usage['accountId']).map((account) => account['login']).firstOrNull ?? usage['accountId']}'
                          '\nZdarzenia: ${usage['calls']}'
                          ' · wejście: ${_amount(usage['inputTokens'], usage['inputCalls'] as int, usage['calls'] as int)}'
                          ' · wyjście: ${_amount(usage['outputTokens'], usage['outputCalls'] as int, usage['calls'] as int)}'
                          '\nCache odczyt: ${_amount(usage['cacheReadTokens'], usage['cacheReadCalls'] as int, usage['calls'] as int)}'
                          ' · zapis: ${_amount(usage['cacheWriteTokens'], usage['cacheWriteCalls'] as int, usage['calls'] as int)}'
                          '\nKoszt OpenRouter: ${_amount(usage['providerCostMicros'], usage['providerCostCalls'] as int, usage['calls'] as int, usd: true)}'
                          ' · mnożnik SDK (nie USD): ${_amount(usage['billingMultiplier'], usage['multiplierCalls'] as int, usage['calls'] as int)}',
                        ),
                      ),
                    if (!(data['runUsage'] as List? ?? const [])
                        .cast<Map>()
                        .any((row) => row['runId'] == run['id']))
                      const Text(
                        'Brak telemetrii SDK w tym zakresie; nie oznacza to zerowego użycia.',
                      ),
                  ],
                ),
              _pagination(
                current: _runsPage,
                total: data['totalRuns'] as int? ?? 0,
                change: (page) {
                  setState(() => _runsPage = page);
                  _load();
                },
              ),
            ],
          ),
        ),
        WorkspacePanel(
          title: 'Każde wywołanie lidera OpenRouter',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final call
                  in (data['leaderCalls'] as List? ?? const []).cast<Map>())
                ExpansionTile(
                  title: Text('${call['model']} · ${call['status']}'),
                  subtitle: Text('ID: ${call['id']}'),
                  children: [
                    SelectableText(
                      'Bot: ${bots.where((bot) => bot['id'] == call['botId']).map((bot) => bot['name']).firstOrNull ?? call['botId'] ?? 'brak danych'}\n'
                      'Task: ${call['taskId'] ?? 'wywołanie bez przypisanego taska'}\n'
                      'Koordynacja: ${call['executionId'] ?? 'brak danych'}\n'
                      'Utworzono: ${call['createdAt']}\n'
                      'Start dostawcy: ${call['providerStartedAt'] ?? 'brak danych'}\n'
                      'Czas wykonania: ${_elapsed(call['providerStartedAt'], call['finishedAt'])}\n'
                      'Koniec: ${call['finishedAt'] ?? 'brak danych'}\n'
                      'Wejście: ${call['inputTokens'] ?? 'brak danych'}\n'
                      'Wyjście: ${call['outputTokens'] ?? 'brak danych'}\n'
                      'Cache: ${call['cachedTokens'] ?? 'brak danych'}\n'
                      'Koszt zapisany USD: ${call['estimatedCostMicros'] is num ? '\$${((call['estimatedCostMicros'] as num) / 1000000).toStringAsFixed(6)}' : 'brak danych'}\n'
                      'Kod błędu: ${call['errorCode'] ?? 'brak zapisanego błędu'}',
                    ),
                  ],
                ),
              _pagination(
                current: _leaderPage,
                total: data['totalLeaderCalls'] as int? ?? 0,
                change: (page) {
                  setState(() => _leaderPage = page);
                  _load();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _pagination({
    required int current,
    required int total,
    required ValueChanged<int> change,
  }) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      TextButton(
        onPressed: !_loading && current > 1 ? () => change(current - 1) : null,
        child: const Text('Poprzednie wykonania'),
      ),
      Text('Strona $current · wykonań: $total'),
      TextButton(
        onPressed: !_loading && current * 25 < total
            ? () => change(current + 1)
            : null,
        child: const Text('Następne wykonania'),
      ),
    ],
  );
}
