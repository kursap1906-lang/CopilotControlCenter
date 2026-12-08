import 'package:flutter/material.dart';

const workspaceNavigation = [
  ('Pulpit', Icons.dashboard),
  ('Zespoły AI', Icons.groups),
  ('Boty i role', Icons.smart_toy),
  ('Projekty', Icons.folder_copy),
  ('GitHub i PR', Icons.call_merge),
  ('Koszty i kredyty', Icons.account_balance_wallet),
  ('Kalendarz', Icons.calendar_month),
  ('Community', Icons.groups_outlined),
  ('Ustawienia', Icons.settings),
  ('Centrum administratora', Icons.admin_panel_settings_outlined),
];

class WorkspaceShell extends StatelessWidget {
  const WorkspaceShell({
    required this.page,
    required this.title,
    required this.body,
    required this.banner,
    required this.status,
    required this.onNavigate,
    required this.onLogout,
    required this.onNotifications,
    this.adminActAsLabel,
    this.onExitAdminActAs,
    this.loggingOut = false,
    this.headerTrailing,
    this.assistant,
    this.accountPanel,
    this.showAdminControls = false,
    this.communityUnreadCount,
    this.onCommunityMessages,
    this.backgroundGenerationLabel,
    this.onReturnToBackgroundProject,
    this.backgroundProjectReturnEnabled = true,
    this.onReturnToBackgroundGeneration,
    this.assistantDriving = false,
    this.assistantActivity,
    this.onInterruptAssistant,
    super.key,
  });

  final int page;
  final String title;
  final Widget body;
  final String banner;
  final String status;
  final ValueChanged<int> onNavigate;
  final VoidCallback onLogout;
  final VoidCallback onNotifications;
  final String? adminActAsLabel;
  final VoidCallback? onExitAdminActAs;
  final bool loggingOut;
  final Widget? headerTrailing;
  final Widget? assistant;
  final Widget? accountPanel;
  final bool showAdminControls;
  final ValueNotifier<int>? communityUnreadCount;
  final VoidCallback? onCommunityMessages;
  final String? backgroundGenerationLabel;
  final VoidCallback? onReturnToBackgroundProject;
  final bool backgroundProjectReturnEnabled;
  final VoidCallback? onReturnToBackgroundGeneration;
  final bool assistantDriving;
  final String? assistantActivity;
  final VoidCallback? onInterruptAssistant;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    Widget navigation() => Column(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: ListTile(
            leading: Icon(Icons.hub),
            title: Text(
              'AI Workspace',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
        const Divider(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (var i = 0; i < workspaceNavigation.length; i++)
                if (i != 9)
                  ListTile(
                    dense: true,
                    selected: page == i,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    leading: Icon(workspaceNavigation[i].$2),
                    title: Text(workspaceNavigation[i].$1),
                    onTap: assistantDriving
                        ? null
                        : () {
                            if (!wide) Navigator.maybePop(context);
                            onNavigate(i);
                          },
                  ),
            ],
          ),
        ),
        if (showAdminControls)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: assistantDriving ? null : () => onNavigate(9),
                icon: const Icon(Icons.admin_panel_settings_outlined),
                label: Text(
                  'Centrum administratora',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ?accountPanel,
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Copilot Control Center',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 19),
        ),
        actions: [
          IconButton(
            tooltip: 'Wyloguj',
            onPressed: loggingOut || assistantDriving ? null : onLogout,
            icon: const Icon(Icons.logout),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Center(child: Chip(label: Text(status))),
          ),
          IconButton(
            tooltip: 'Powiadomienia',
            onPressed: assistantDriving ? null : onNotifications,
            icon: const Icon(Icons.notifications_none),
          ),
        ],
      ),
      drawer: wide ? null : Drawer(child: SafeArea(child: navigation())),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Column(
            children: [
              if (assistantActivity != null)
                MaterialBanner(
                  key: const ValueKey('workspace-assistant-control-banner'),
                  content: Text(assistantActivity!),
                  actions: [
                    if (assistantDriving && onInterruptAssistant != null)
                      FilledButton.tonal(
                        onPressed: onInterruptAssistant,
                        child: const Text('Przerwij sterowanie'),
                      )
                    else
                      const SizedBox.shrink(),
                  ],
                ),
              Expanded(
                child: AbsorbPointer(
                  absorbing: assistantDriving,
                  child: Row(
                    children: [
                      if (wide) SizedBox(width: 220, child: navigation()),
                      Expanded(
                        child: Column(
                          children: [
                            MaterialBanner(
                              content: Text(
                                banner,
                                style: const TextStyle(fontSize: 12),
                              ),
                              actions: const [SizedBox.shrink()],
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 4,
                              ),
                            ),
                            if (adminActAsLabel != null)
                              MaterialBanner(
                                content: Text(
                                  'Tryb administratora: pracujesz na koncie $adminActAsLabel.',
                                ),
                                actions: [
                                  FilledButton.tonal(
                                    onPressed: onExitAdminActAs,
                                    child: const Text(
                                      'Wróć do centrum administratora',
                                    ),
                                  ),
                                ],
                              ),
                            if (backgroundGenerationLabel != null &&
                                onReturnToBackgroundProject != null &&
                                onReturnToBackgroundGeneration != null)
                              MaterialBanner(
                                key: const ValueKey(
                                  'workspace-background-generation-banner',
                                ),
                                content: Text(backgroundGenerationLabel!),
                                actions: [
                                  TextButton.icon(
                                    onPressed: onReturnToBackgroundGeneration,
                                    icon: const Icon(
                                      Icons.description_outlined,
                                    ),
                                    label: const Text('Wróć do generowania'),
                                  ),
                                  FilledButton.icon(
                                    onPressed: backgroundProjectReturnEnabled
                                        ? onReturnToBackgroundProject
                                        : null,
                                    icon: const Icon(Icons.folder_open),
                                    label: const Text('Wróć do projektu'),
                                  ),
                                ],
                              ),
                            Expanded(
                              child: ListView(
                                padding: const EdgeInsets.all(16),
                                children: [
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 1100,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                title,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .headlineMedium,
                                              ),
                                            ),
                                            ?headerTrailing,
                                          ],
                                        ),
                                        const SizedBox(height: 16),
                                        body,
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (assistant != null)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: assistantDriving,
                child: assistant!,
              ),
            ),
          if (!assistantDriving &&
              communityUnreadCount != null &&
              onCommunityMessages != null)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 12, bottom: 72),
                child: ValueListenableBuilder<int>(
                  valueListenable: communityUnreadCount!,
                  builder: (context, unread, child) => Material(
                    color: const Color(0xff6757d8),
                    elevation: 8,
                    borderRadius: BorderRadius.circular(28),
                    child: InkWell(
                      key: const ValueKey('workspace-community-message-bubble'),
                      onTap: onCommunityMessages,
                      borderRadius: BorderRadius.circular(28),
                      child: Tooltip(
                        message: 'Wiadomości',
                        child: SizedBox.square(
                          dimension: 48,
                          child: Center(
                            child: Badge(
                              isLabelVisible: unread > 0,
                              label: Text(unread > 99 ? '99+' : '$unread'),
                              backgroundColor: const Color(0xffef5876),
                              child: const Icon(
                                Icons.forum_outlined,
                                color: Colors.white,
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class WorkspacePanel extends StatelessWidget {
  const WorkspacePanel({
    required this.title,
    required this.child,
    this.trailing,
    super.key,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final heading = Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              );
              if (constraints.maxWidth < 600 && trailing != null) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [heading, const SizedBox(height: 8), trailing!],
                );
              }
              return Row(
                children: [
                  Expanded(child: heading),
                  ?trailing,
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    ),
  );
}

class WorkspaceTextField extends StatelessWidget {
  const WorkspaceTextField({
    required this.controller,
    required this.label,
    required this.maxLength,
    this.lines = 1,
    this.isRequired = false,
    this.enabled = true,
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final int maxLength;
  final int lines;
  final bool isRequired;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      enabled: enabled,
      minLines: lines,
      maxLines: lines + 3,
      maxLength: maxLength,
      decoration: InputDecoration(labelText: label),
      validator: (value) {
        if (isRequired && (value == null || value.trim().isEmpty)) {
          return 'Uzupełnij to pole.';
        }
        if (value != null && value.trim().length > maxLength) {
          return 'Maksymalnie $maxLength znaków.';
        }
        return null;
      },
    ),
  );
}
