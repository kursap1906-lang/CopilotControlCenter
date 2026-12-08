import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/token_amount.dart';
import 'workspace_data.dart';
import 'workspace_shell.dart';
import 'workspace_dashboard.dart';

class WorkspaceCostsPage extends StatefulWidget {
  const WorkspaceCostsPage({required this.api, super.key});
  final ApiClient api;

  @override
  State<WorkspaceCostsPage> createState() => _WorkspaceCostsPageState();
}

class _WorkspaceCostsPageState extends State<WorkspaceCostsPage> {
  WorkspaceCosts? _data;
  String? _error;
  Timer? _poll;
  bool _loading = true;
  String? _refreshing;
  num? _availableTokens;
  num? _reservedTokens;
  Map<String, dynamic>? _tokenWallet;
  String? _tokenBalanceError;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _schedule() {
    _poll?.cancel();
    if (_data?.accounts.any(
          (account) =>
              account.refreshStatus == 'QUEUED' ||
              account.refreshStatus == 'RUNNING',
        ) ==
        true) {
      _poll = Timer(const Duration(seconds: 3), _load);
    }
  }

  Future<void> _load() async {
    _poll?.cancel();
    final generation = ++_loadGeneration;
    try {
      final data = parseWorkspaceCosts(
        await widget.api.request('/workspace/costs'),
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _data = data;
        _error = null;
        _loading = false;
      });
      try {
        final wallet = await widget.api.request('/workspace/tokens');
        final available = wallet['available'];
        final reserved = wallet['reserved'];
        if (wallet['mode'] != 'TEST' ||
            available is! num ||
            !available.isFinite ||
            available < 0 ||
            reserved is! num ||
            !reserved.isFinite ||
            reserved < 0 ||
            wallet['entries'] is! List) {
          throw const ApiException(
            'INVALID_WORKSPACE_RESPONSE',
            'Serwer nie zwrócił prawidłowego portfela kredytów AI.',
          );
        }
        if (mounted && generation == _loadGeneration) {
          setState(() {
            _availableTokens = available;
            _reservedTokens = reserved;
            _tokenWallet = wallet;
            _tokenBalanceError = null;
          });
        }
      } on Exception catch (error) {
        if (mounted && generation == _loadGeneration) {
          setState(() {
            _availableTokens = null;
            _reservedTokens = null;
            _tokenWallet = null;
            _tokenBalanceError = error.toString();
          });
        }
      }
      _schedule();
    } on Exception catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _refresh(WorkspaceCreditAccount account) async {
    setState(() {
      _refreshing = account.id;
      _error = null;
    });
    try {
      final response = await widget.api.request(
        '/workspace/github-accounts/${Uri.encodeComponent(account.id)}/sdk-metadata',
        method: 'POST',
      );
      if (!{'QUEUED', 'RUNNING'}.contains(response['status'])) {
        throw const ApiException(
          'INVALID_WORKSPACE_RESPONSE',
          'Serwer nie potwierdził odczytu kredytów.',
        );
      }
      if (mounted) await _load();
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _refreshing = null);
    }
  }

  void _showPaymentHistory() {
    final wallet = _tokenWallet;
    final entries = wallet?['entries'] is List
        ? (wallet!['entries'] as List).whereType<Map>().take(20).toList()
        : const <Map>[];
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Dane płatności i historia kredytów'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const _SectionIntro(
                  icon: Icons.info_outline,
                  text: 'Portfel działa w trybie testowym. Nie przechowujemy danych karty ani nie realizujemy prawdziwych płatności. Poniżej znajdziesz historię zmian kredytów AI, nie historię transakcji bankowych.',
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: null,
                  icon: const Icon(Icons.credit_card_outlined),
                  label: const Text('Zaktualizuj dane płatności'),
                ),
                Text(
                  'Aktualizacja danych płatności będzie dostępna po podłączeniu operatora płatności.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                if (wallet == null && _tokenBalanceError != null)
                  Text(
                    'Nie udało się wczytać historii kredytów: $_tokenBalanceError',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                Text(
                  'Ostatnie operacje kredytów',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (wallet != null && entries.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Brak operacji w historii kredytów.'),
                  ),
                for (final entry in entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(_walletEntryIcon(entry['kind']?.toString())),
                    title: Text(_walletEntryTitle(entry['kind']?.toString())),
                    subtitle: Text(
                      entry['createdAt'] is String
                          ? (entry['createdAt'] as String).split('T').first
                          : 'Data niedostępna',
                    ),
                    trailing: Text(
                      _walletEntryAmount(entry),
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Zamknij'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspacePanel(
          title: 'Przegląd finansów',
          trailing: IconButton(
            tooltip: 'Odśwież koszty',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Zadania wykonuje Copilot SDK, lider korzysta z OpenRouter API; odczyt pakietów jest osobną funkcją. '
                'Wydane kredyty AI pokazujemy osobno od limitów pakietów GitHub, bez dopisywania brakujących danych.',
              ),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        if (data != null) ...[
          _CostHighlights(
            data: data,
            availableTokens: _availableTokens,
            reservedTokens: _reservedTokens,
            tokenBalanceError: _tokenBalanceError,
          ),
          const SizedBox(height: 12),
          _BotEarningsPanel(earnings: data.botEarnings),
          const SizedBox(height: 12),
          _MonthlyCostComparison(data: data),
          const SizedBox(height: 12),
          WorkspacePanel(
            title: 'Płatności i historia',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Sprawdź operacje kredytów AI. Dane płatności nie są jeszcze obsługiwane w trybie testowym.',
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _showPaymentHistory,
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('Dane płatności i historia kredytów'),
                ),
              ],
            ),
          ),
          _CostsExpansionPanel(
            keyName: 'github-credits',
            icon: Icons.code,
            title: 'Pakiety i kredyty kont GitHub',
            summary:
                '${data.accounts.length} podłączonych kont · wykorzystanie, pakiety i odświeżanie',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SectionIntro(
                  icon: Icons.info_outline,
                  text: 'Rzeczywiste wykorzystanie GitHub dla całego konta (także poza aplikacją). Brak danych nie oznacza zera.',
                ),
                if (!data.metadataEnabled)
                  const Text(
                    'Usługa odczytu kredytów nie jest jeszcze włączona.',
                  ),
                if (data.accounts.isEmpty)
                  const Text('Nie masz podłączonych kont GitHub.'),
                if (data.accounts.isNotEmpty)
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = constraints.maxWidth >= 820 ? 2 : 1;
                      final width =
                          (constraints.maxWidth - (columns - 1) * 12) / columns;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final account in data.accounts)
                            SizedBox(
                              width: width,
                              child: _account(account, data.metadataEnabled),
                            ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
          _CostsExpansionPanel(
            keyName: 'openai-analyses',
            icon: Icons.auto_awesome_outlined,
            title: 'Analizy AI — ${data.aiMonth} (UTC)',
            summary:
                '${data.aiCalls == null ? 'Brak danych o liczbie akcji' : '${data.aiCalls} akcji'} · ${formatTokenMicros(data.aiSpentMicros)} zużytych kredytów AI · ostatnie wyniki',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _InfoPill(
                      icon: Icons.auto_awesome_outlined,
                      label: 'Model · ${data.aiModel}',
                    ),
                    _InfoPill(
                      icon: Icons.bolt_outlined,
                      label:
                          '${formatTokenMicros(data.aiSpentMicros)} zużytych kredytów AI',
                    ),
                    _InfoPill(
                      icon: Icons.lock_clock_outlined,
                      label:
                          '${formatTokenMicros(data.aiReservedMicros)} kredytów AI w rezerwacji',
                    ),
                    if (data.aiCalls != null)
                      _InfoPill(
                        icon: Icons.query_stats_outlined,
                        label: '${data.aiCalls} akcji w tym miesiącu',
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                const _SectionIntro(
                  icon: Icons.info_outline,
                  text: 'Kwoty pokazujemy w kredytach AI na podstawie potwierdzonego użycia. Rezerwacje nie są jeszcze wydanym kosztem.',
                ),
                if (data.aiUnknownCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: _SectionIntro(
                      icon: Icons.warning_amber_rounded,
                      isWarning: true,
                      text:
                          '${data.aiUnknownCount} nierozliczonych akcji. Ich rezerwacje pozostają zajęte; brak automatycznego ponowienia.',
                    ),
                  ),
                const SizedBox(height: 12),
                Text(
                  'Ostatnie akcje',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (data.aiRecent.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Brak zapisanych analiz.'),
                  ),
                for (final job in data.aiRecent)
                  Card(
                    margin: const EdgeInsets.only(top: 8),
                    child: ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        backgroundColor: Theme.of(context).colorScheme.primary
                            .withValues(alpha: .12),
                        child: Icon(
                          _kindIcon(job.kind),
                          color: Theme.of(context).colorScheme.primary,
                          size: 19,
                        ),
                      ),
                      title: Text(_kind(job.kind)),
                      subtitle: Text(
                        job.status == 'UNKNOWN' && job.costMicros != null
                            ? 'Częściowy koszt potwierdzony · wynik niepotwierdzony'
                            : _status(job.status),
                      ),
                      trailing: Text(
                        job.costMicros == null
                            ? 'Niepotwierdzony'
                            : '${formatTokenMicros(job.costMicros!)} kredytów AI',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ),
                  ),
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    'Lista obejmuje ostatnie akcje; pełną historię zmian kredytów AI otworzysz w sekcji Płatności i historia.',
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _account(WorkspaceCreditAccount account, bool enabled) {
    final pending = {'QUEUED', 'RUNNING'}.contains(account.refreshStatus);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: Colors.indigo.withValues(alpha: .1),
                  child: Text(
                    account.login.substring(0, 1).toUpperCase(),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '@${account.login}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(
                  label: Text(
                    account.active ? 'Aktywne konto' : 'Połącz ponownie',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!account.active)
              const Text('Konto wymaga ponownego połączenia.'),
            if (account.fetchedAt != null)
              Text('Ostatni odczyt: ${account.fetchedAt}'),
            if (pending) ...[
              const LinearProgressIndicator(),
              const Text('Trwa odczyt metadanych GitHub…'),
            ],
            if (account.errorMessage != null)
              Text('Odczyt nie powiódł się: ${account.errorMessage}'),
            if (!account.quotaKnown)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    Icon(Icons.help_outline, color: Colors.blueGrey),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text('Nie pobrano jeszcze danych pakietu.'),
                    ),
                  ],
                ),
              ),
            if (account.quotaKnown && account.quotas.isEmpty)
              const Text('GitHub nie udostępnił danych o limitach pakietu.'),
            if (account.autoAvailable == false)
              const Text('GitHub nie udostępnia trybu Auto na tym koncie.'),
            for (final quota in account.quotas) ...[
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      quota.name.replaceAll('_', ' '),
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    quota.unlimited
                        ? 'Bez limitu'
                        : '${quota.remainingPercentage.toStringAsFixed(0)}% pozostało',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: quota.remainingPercentage <= 10 && !quota.unlimited
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  SizedBox(
                    width: 76,
                    height: 76,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox.expand(
                          child: CircularProgressIndicator(
                            key: ValueKey(
                              'quota-ring-${account.id}-${quota.name}',
                            ),
                            value: quota.unlimited
                                ? 1
                                : (quota.remainingPercentage / 100)
                                      .clamp(0, 1)
                                      .toDouble(),
                            strokeWidth: 7,
                            backgroundColor: Colors.indigo.withValues(
                              alpha: .1,
                            ),
                            color:
                                quota.remainingPercentage <= 10 &&
                                    !quota.unlimited
                                ? Colors.orange
                                : Colors.indigo,
                          ),
                        ),
                        Text(
                          quota.unlimited
                              ? '∞'
                              : '${quota.remainingPercentage.toStringAsFixed(0)}%',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          quota.unlimited
                              ? 'Bez limitu'
                              : 'Pozostało w pakiecie',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          key: ValueKey(
                            'quota-bar-${account.id}-${quota.name}',
                          ),
                          value: quota.unlimited
                              ? 1
                              : (quota.remainingPercentage / 100)
                                    .clamp(0, 1)
                                    .toDouble(),
                          minHeight: 10,
                          borderRadius: BorderRadius.circular(8),
                          color:
                              quota.remainingPercentage <= 10 &&
                                  !quota.unlimited
                              ? Colors.orange
                              : Colors.indigo,
                          backgroundColor: Colors.indigo.withValues(alpha: .1),
                          semanticsLabel:
                              '${account.login} · ${quota.name} · pozostało',
                          semanticsValue: quota.unlimited
                              ? 'bez limitu'
                              : '${quota.remainingPercentage}%',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                quota.unlimited
                    ? 'Uprawnienie dla tego pakietu: bez limitu'
                    : 'W pakiecie: ${quota.entitlement} · wykorzystano: ${quota.used}',
              ),
              Text(
                'Pozostało: ${quota.remainingPercentage.toStringAsFixed(1)}% · użycie poza pakietem: ${quota.overage}',
              ),
              if (quota.resetDate != null)
                Text('Odnowienie: ${quota.resetDate}'),
              Text(
                quota.overageAllowed
                    ? 'Uwaga: GitHub dopuszcza dopłaty po wyczerpaniu tego pakietu.'
                    : 'GitHub nie dopuszcza dopłat po wyczerpaniu tego pakietu.',
              ),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed:
                    !enabled ||
                        !account.active ||
                        pending ||
                        _refreshing != null
                    ? null
                    : () => _refresh(account),
                icon: const Icon(Icons.refresh),
                label: const Text('Pobierz pakiet z GitHub'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CostsExpansionPanel extends StatelessWidget {
  const _CostsExpansionPanel({
    required this.keyName,
    required this.icon,
    required this.title,
    required this.summary,
    required this.child,
  });

  final String keyName;
  final IconData icon;
  final String title;
  final String summary;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      key: ValueKey('costs-section-$keyName'),
      leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(title, style: Theme.of(context).textTheme.titleMedium),
      subtitle: Text(summary),
      tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [child],
    ),
  );
}

class _CostHighlights extends StatelessWidget {
  const _CostHighlights({
    required this.data,
    required this.availableTokens,
    required this.reservedTokens,
    required this.tokenBalanceError,
  });

  final WorkspaceCosts data;
  final num? availableTokens;
  final num? reservedTokens;
  final String? tokenBalanceError;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 1100
          ? 4
          : constraints.maxWidth >= 640
          ? 2
          : 1;
      final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
      Widget tile(Widget child) => SizedBox(
        width: width,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 176),
          child: child,
        ),
      );
      final forecast = forecastWorkspaceAiCosts(data);
      final endOfMonth = forecast?.endOfMonthMicros;
      final nextMonth = forecast?.nextMonthMicros;
      final remainingCredits = endOfMonth == null
          ? null
          : math
                .max(0, (endOfMonth - data.aiSpentMicros + 999) ~/ 1000)
                .toInt();
      final purchaseCredits =
          remainingCredits == null || availableTokens == null
          ? null
          : math.max(0, remainingCredits - availableTokens!.ceil()).toInt();

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              tile(WorkspaceCostSummary(data: data)),
              tile(
                WorkspaceMetricCard(
                  title: 'Prognoza do końca miesiąca',
                  value: endOfMonth == null
                      ? 'Brak danych'
                      : '~${formatTokenMicros(endOfMonth)}',
                  subtitle: endOfMonth == null
                      ? 'Brak zmierzonego tempa pracy AI'
                      : '${remainingCredits ?? 0} do zużycia · ${purchaseCredits == null ? 'saldo nieznane' : 'do kupienia ~${formatTokenAmount(purchaseCredits)}'}',
                  icon: Icons.trending_up,
                  color: Colors.deepOrange,
                ),
              ),
              tile(
                WorkspaceMetricCard(
                  title: 'Prognoza na następny miesiąc',
                  value: nextMonth == null
                      ? 'Brak danych'
                      : '~${formatTokenMicros(nextMonth)}',
                  subtitle: nextMonth == null
                      ? 'Brak zmierzonego tempa pracy AI'
                      : forecast!.nextMonthHours == null
                      ? 'kredytów AI · brak pomiaru czasu aktywności AI'
                      : 'kredytów AI · ~${forecast.nextMonthHours!.toStringAsFixed(1)} h aktywności AI (szacunek)',
                  icon: Icons.calendar_month_outlined,
                  color: Colors.teal,
                ),
              ),
              tile(
                WorkspaceMetricCard(
                  title: 'Dostępne kredyty AI',
                  value: availableTokens == null
                      ? tokenBalanceError == null
                            ? 'Wczytywanie…'
                            : 'Niedostępne'
                      : formatTokenAmount(availableTokens!),
                  subtitle:
                      tokenBalanceError ??
                      '${reservedTokens == null ? 'Saldo portfela' : '${formatTokenAmount(reservedTokens!)} zarezerwowanych'} · portfel testowy',
                  icon: Icons.bolt_outlined,
                  color: Colors.amber,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _SectionIntro(
            icon: Icons.info_outline,
            text: workspaceCostForecastExplanation(data),
          ),
        ],
      );
    },
  );
}

class _MonthlyCostComparison extends StatelessWidget {
  const _MonthlyCostComparison({required this.data});

  final WorkspaceCosts data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return WorkspacePanel(
      title: 'Wydatki i porównanie miesięcy · kredyty AI',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Rzeczywiście rozliczone kredyty AI z ostatnich sześciu miesięcy oraz koszt zakończonych zadań według rodzaju pracy.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 760) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _MonthlyHistoryChart(data: data),
                    const SizedBox(height: 20),
                    _CompletedWorkChart(data: data),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _MonthlyHistoryChart(data: data)),
                  const SizedBox(width: 24),
                  Expanded(child: _CompletedWorkChart(data: data)),
                ],
              );
            },
          ),
          const Divider(height: 32),
          const _SectionIntro(
            icon: Icons.info_outline,
            text: 'Prognozy wykorzystują rozliczone koszty z pełnych dni i rzeczywiste wykorzystanie harmonogramu. Bez harmonogramu stosujemy tempo dzienne, nie ciągłą pracę AI. Nie znamy przyszłej liczby zadań ani niezmierzonych opłat GitHub/SDK.',
          ),
        ],
      ),
    );
  }
}

class _BotEarningsPanel extends StatefulWidget {
  const _BotEarningsPanel({required this.earnings});

  final WorkspaceBotEarnings? earnings;

  @override
  State<_BotEarningsPanel> createState() => _BotEarningsPanelState();
}

class _BotEarningsPanelState extends State<_BotEarningsPanel> {
  bool _monthly = false;

  @override
  Widget build(BuildContext context) {
    final earnings = widget.earnings;
    final theme = Theme.of(context);
    if (earnings == null) {
      return const WorkspacePanel(
        title: 'Tokeny zarobione przez nasze boty',
        child: Text(
          'Dane zarobków niedostępne. Odśwież koszty po aktualizacji serwera.',
        ),
      );
    }
    final rows = _monthly ? earnings.monthlyHistory : earnings.dailyHistory;
    final maximum = rows.fold<int>(
      0,
      (largest, row) => math.max(largest, row.earnedMicros),
    );
    final chartWidth = math.max(_monthly ? 360.0 : 280.0, rows.length * 56.0);
    return WorkspacePanel(
      title: 'Tokeny zarobione przez nasze boty',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              SizedBox(
                width: 280,
                child: WorkspaceMetricCard(
                  title: 'Zarobione dzisiaj',
                  value: formatTokenMicros(earnings.todayMicros),
                  subtitle:
                      '${earnings.date} (UTC) · ${earnings.todayRewardCount} nagród',
                  icon: Icons.savings_outlined,
                  color: Colors.green,
                ),
              ),
              SizedBox(
                width: 280,
                child: WorkspaceMetricCard(
                  title: 'Zarobione w tym miesiącu',
                  value: formatTokenMicros(earnings.monthMicros),
                  subtitle:
                      '${earnings.month} (UTC) · ${earnings.monthRewardCount} nagród',
                  icon: Icons.paid_outlined,
                  color: Colors.teal,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Tylko przyznane tokeny za zadania ukończone przez innych użytkowników przy użyciu naszych opublikowanych botów. '
            'Bez doładowań, subskrypcji i prognoz. Tokeny są już doliczone do portfela testowego; nie są wypłatą pieniężną.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Dni bieżącego miesiąca'),
                selected: !_monthly,
                onSelected: (_) => setState(() => _monthly = false),
              ),
              ChoiceChip(
                label: const Text('Ostatnie 6 miesięcy'),
                selected: _monthly,
                onSelected: (_) => setState(() => _monthly = true),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _monthly
                ? 'Zarobki miesięczne · tokeny'
                : 'Zarobki dzienne · tokeny',
            style: theme.textTheme.titleSmall,
          ),
          if (maximum == 0)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Brak przyznanych nagród za boty w tym okresie.'),
            ),
          LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: math.max(chartWidth, constraints.maxWidth),
                height: 172,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final row in rows)
                      Expanded(
                        child: Tooltip(
                          message:
                              '${row.period} (UTC): ${formatTokenMicros(row.earnedMicros)} tokenów · ${row.rewardCount} nagród',
                          child: Semantics(
                            label:
                                '${row.period}: ${formatTokenMicros(row.earnedMicros)} zarobionych tokenów, ${row.rewardCount} nagród',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 8,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Text(
                                    formatTokenMicros(row.earnedMicros),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall,
                                  ),
                                  const SizedBox(height: 6),
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.bottomCenter,
                                      child: Container(
                                        width: 24,
                                        height:
                                            maximum == 0 ||
                                                row.earnedMicros == 0
                                            ? 2
                                            : math.max(
                                                2,
                                                100 *
                                                    row.earnedMicros /
                                                    maximum,
                                              ),
                                        decoration: BoxDecoration(
                                          color: row.earnedMicros == 0
                                              ? theme.colorScheme.outlineVariant
                                              : Colors.teal,
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _monthly
                                        ? row.period
                                        : row.period.substring(8),
                                    style: theme.textTheme.labelSmall,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const Text(
            'UTC · dni bez nagród mają 0 · bieżący dzień i miesiąc są niepełne',
          ),
        ],
      ),
    );
  }
}

class _MonthlyHistoryChart extends StatelessWidget {
  const _MonthlyHistoryChart({required this.data});

  final WorkspaceCosts data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final parts = data.aiMonth.split('-');
    final year = int.parse(parts[0]);
    final month = int.parse(parts[1]);
    final history = {for (final row in data.aiMonthlyHistory) row.month: row};
    final months = [
      for (var offset = 5; offset >= 0; offset--)
        DateTime.utc(year, month - offset, 1),
    ];
    final amounts = [
      for (final date in months) history[_monthKey(date)]?.spentMicros ?? 0,
    ];
    final maximum = amounts.fold<int>(
      0,
      (largest, amount) => math.max(largest, amount).toInt(),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Porównanie miesięcy', style: theme.textTheme.titleSmall),
        const SizedBox(height: 12),
        SizedBox(
          height: 156,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var index = 0; index < months.length; index++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          formatTokenMicros(amounts[index]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                        const SizedBox(height: 6),
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              width: 24,
                              height: maximum == 0
                                  ? 4
                                  : math
                                        .max(4, 90 * amounts[index] / maximum)
                                        .toDouble(),
                              decoration: BoxDecoration(
                                color: index == months.length - 1
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.primary.withValues(
                                        alpha: .35,
                                      ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${months[index].month.toString().padLeft(2, '0')}/${months[index].year.toString().substring(2)}',
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Text(
          'Wartości w kredytach AI · zakończony miesiąc może zawierać 0',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _CompletedWorkChart extends StatelessWidget {
  const _CompletedWorkChart({required this.data});

  final WorkspaceCosts data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = data.aiCompletedWorkByKind;
    final total = entries.fold<int>(0, (sum, entry) => sum + entry.spentMicros);
    final colors = [
      theme.colorScheme.primary,
      theme.colorScheme.tertiary,
      theme.colorScheme.secondary,
      Colors.teal,
      Colors.deepOrange,
      Colors.indigo,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Koszt zakończonej pracy botów',
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 12),
        if (entries.isEmpty || total == 0)
          const Text('Brak rozliczonych zakończonych zadań w tym miesiącu.')
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Semantics(
                label: 'Udział kredytów AI według rodzaju zakończonej pracy',
                child: CustomPaint(
                  key: const ValueKey('completed-work-donut'),
                  size: const Size.square(156),
                  painter: _DonutChartPainter(
                    values: [for (final entry in entries) entry.spentMicros],
                    colors: colors,
                  ),
                  child: SizedBox(
                    width: 156,
                    height: 156,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            formatTokenMicros(total),
                            style: theme.textTheme.titleLarge,
                          ),
                          const Text('kredytów AI'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  children: [
                    for (var index = 0; index < entries.length; index++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: colors[index % colors.length],
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _kind(entries[index].kind),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    '${entries[index].actionCount} zakończonych zadań',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '${formatTokenMicros(entries[index].spentMicros)} · ${((entries[index].spentMicros / total) * 100).round()}%',
                              style: theme.textTheme.labelMedium,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _DonutChartPainter extends CustomPainter {
  const _DonutChartPainter({required this.values, required this.colors});

  final List<int> values;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<int>(0, (sum, value) => sum + value);
    if (total <= 0) return;
    final rect = Offset.zero & size;
    var start = -math.pi / 2;
    for (var index = 0; index < values.length; index++) {
      final sweep = math.pi * 2 * values[index] / total;
      canvas.drawArc(
        rect.deflate(15),
        start,
        sweep,
        false,
        Paint()
          ..color = colors[index % colors.length]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 22,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutChartPainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.colors != colors;
}

String _monthKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}';

class _SectionIntro extends StatelessWidget {
  const _SectionIntro({
    required this.icon,
    required this.text,
    this.isWarning = false,
  });

  final IconData icon;
  final String text;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = isWarning
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 19, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: .65),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: theme.colorScheme.primary),
          const SizedBox(width: 6),
          Text(label, style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }
}

String _status(String status) => switch (status) {
  'COMPLETED' => 'Zakończono · koszt potwierdzony',
  'FAILED' => 'Niepowodzenie · koszt potwierdzony',
  'QUEUED' => 'Oczekuje',
  'RUNNING' => 'W trakcie',
  'UNKNOWN' => 'Koszt niepotwierdzony',
  'PAUSED' => 'Wstrzymano',
  'CANCELLED' => 'Anulowano',
  _ => status,
};

IconData _walletEntryIcon(String? kind) => switch (kind) {
  'TEST_SUBSCRIPTION' => Icons.autorenew,
  'TEST_TOPUP' => Icons.add_card_outlined,
  'AI_USAGE' => Icons.bolt_outlined,
  'RESERVATION' => Icons.lock_clock_outlined,
  'RELEASE' => Icons.lock_open_outlined,
  _ => Icons.receipt_long_outlined,
};

String _walletEntryTitle(String? kind) => switch (kind) {
  'TEST_SUBSCRIPTION' => 'Miesięczne kredyty testowe',
  'TEST_TOPUP' => 'Doładowanie testowe',
  'AI_USAGE' => 'Zużycie kredytów AI',
  'RESERVATION' => 'Rezerwacja kredytów',
  'RELEASE' => 'Zwolnienie rezerwacji',
  _ => 'Operacja portfela',
};

String _walletEntryAmount(Map entry) {
  final amount = entry['amount'];
  if (amount is num && amount != 0) {
    final value = formatTokenAmount(amount);
    return '${amount > 0 ? '+' : ''}$value kredytów';
  }
  final reserved = entry['reservedDelta'];
  if (reserved is num && reserved != 0) {
    return '${reserved > 0 ? '+' : ''}${formatTokenAmount(reserved)} w rezerwacji';
  }
  return '0 kredytów';
}

IconData _kindIcon(String kind) => switch (kind) {
  'PROJECT_BRIEF_SPECIFICATION' => Icons.description_outlined,
  'PROJECT_BRIEF' => Icons.picture_as_pdf_outlined,
  'TEAM_COORDINATION' => Icons.groups_outlined,
  'DIAGNOSTIC' => Icons.monitor_heart_outlined,
  'WORKSPACE_CHAT' => Icons.chat_outlined,
  'TEAM_TASKS' => Icons.task_alt_outlined,
  'REPOSITORY_CONTEXT' => Icons.account_tree_outlined,
  _ => Icons.auto_awesome_outlined,
};

String _kind(String kind) => switch (kind) {
  'PROJECT_BRIEF_SPECIFICATION' => 'Specyfikacja projektu',
  'PROJECT_BRIEF' => 'Generowanie PDF',
  'TEAM_COORDINATION' => 'Decyzja lidera',
  'DIAGNOSTIC' => 'Test syntetyczny',
  'WORKSPACE_CHAT' => 'Rozmowa z asystentem',
  'TEAM_TASKS' => 'Plan tasków',
  'REPOSITORY_CONTEXT' => 'Kontekst repozytorium',
  _ => kind,
};
