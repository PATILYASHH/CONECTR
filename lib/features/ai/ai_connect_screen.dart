import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ai/ai_files.dart';
import '../../core/ai/ai_sync.dart';
import '../../core/config/app_config.dart';
import '../../core/notifications/app_notifications.dart';
import '../../core/widgets/section.dart';

/// CONECTR's MCP server: the address AI apps connect to.
String get mcpServerUrl => '${AppConfig.supabaseUrl}/functions/v1/mcp';

/// Where the user sees and removes the AI apps they allowed.
const aiAccessUrl = 'https://conectr.exosynk.com/oauth/consent';

/// Per app: off, not set up yet, or sharing (with when it last went up).
typedef AiAppState = ({bool inUse, bool off, int uploadedAt});

final aiAppStatesProvider = FutureProvider.autoDispose<Map<AiApp, AiAppState>>((
  ref,
) async {
  final files = AiFiles();
  return {
    for (final app in AiApp.values)
      app: (
        inUse: await files.inUse(app),
        off: await files.sharingOff(app),
        uploadedAt: await files.uploadedAt(app),
      ),
  };
});

/// How the last sync for AI ended — this screen's or the background's.
final aiLastSyncProvider =
    FutureProvider.autoDispose<({String result, int at})?>(
      (ref) => AiFiles().lastSync(),
    );

/// "AI apps": how to connect Claude, ChatGPT and other AI apps to CONECTR's
/// MCP server, what the user's apps share with them, and who has access.
class AiConnectScreen extends ConsumerStatefulWidget {
  const AiConnectScreen({super.key});

  @override
  ConsumerState<AiConnectScreen> createState() => _AiConnectScreenState();
}

class _AiConnectScreenState extends ConsumerState<AiConnectScreen> {
  bool _syncing = false;

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$what copied')));
  }

  Future<void> _syncNow() async {
    setState(() => _syncing = true);
    final sync = AiSync(
      announce: AppNotifications.aiSuggestion,
      withdraw: AppNotifications.aiSuggestionGone,
    );
    String message;
    try {
      final outcome = await sync.run().timeout(const Duration(minutes: 2));
      message = outcome == AiSyncOutcome.signedOut
          ? 'Sign in to CONECTR first'
          : AiSync.describe(outcome, sync.detail);
    } on TimeoutException {
      message = 'Sync is taking too long. It carries on in the background.';
    } catch (e) {
      // Always an answer: a sync that throws must not leave the button
      // spinning with nothing said.
      message = 'Sync failed: $e';
    }
    if (!mounted) return;
    setState(() => _syncing = false);
    ref
      ..invalidate(aiAppStatesProvider)
      ..invalidate(aiLastSyncProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 6)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final states = ref.watch(aiAppStatesProvider).value;
    final url = mcpServerUrl;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          const SliverAppBar.large(title: Text('AI apps')),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              32 + MediaQuery.of(context).padding.bottom,
            ),
            sliver: SliverList.list(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    'Connect Claude, ChatGPT or another AI app to CONECTR. It '
                    'can then read what your apps share, answer questions '
                    'about your money, plans and training, and suggest '
                    'entries, reminders and meals. Nothing changes in your '
                    'apps until you accept a suggestion.',
                    style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                  ),
                ),
                Section(
                  title: 'Server address',
                  children: [
                    ListTile(
                      leading: const Icon(Icons.link),
                      title: SelectableText(
                        url,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontFamily: 'monospace',
                        ),
                      ),
                      subtitle: const Text(
                        'Paste this into your AI app as a custom connector '
                        '(MCP server). It signs in with your CONECTR account.',
                      ),
                      trailing: IconButton(
                        tooltip: 'Copy',
                        icon: const Icon(Icons.copy),
                        onPressed: () => _copy(url, 'Address'),
                      ),
                    ),
                  ],
                ),
                Section(
                  title: '1 · Turn on sharing',
                  children: [
                    _AppTile(
                      name: 'XPENC',
                      where:
                          'Settings → CONECTR → Share with AI through '
                          'CONECTR',
                      state: states?[AiApp.xpenc],
                    ),
                    _AppTile(
                      name: 'PLANR',
                      where:
                          'Settings → Connected apps → Share with AI through '
                          'CONECTR',
                      state: states?[AiApp.planr],
                    ),
                    _AppTile(
                      name: 'ExoMaps',
                      where: 'Settings → CONECTR → Share with AI apps',
                      state: states?[AiApp.exomaps],
                    ),
                    _AppTile(
                      name: 'FITNS',
                      where: 'Settings → CONECTR → AI suggestions',
                      state: states?[AiApp.fitns],
                    ),
                  ],
                ),
                Section(
                  title: '2 · Add CONECTR in your AI app',
                  children: [
                    _Steps(
                      icon: Icons.auto_awesome_outlined,
                      title: 'Claude (web, desktop and mobile)',
                      steps: const [
                        'On claude.ai, open Settings → Connectors.',
                        'Tap "Add custom connector", name it CONECTR and '
                            'paste the server address.',
                        'Tap Connect, sign in with your CONECTR account and '
                            'tap Allow.',
                        'It then works in the Claude apps on all your '
                            'devices.',
                      ],
                    ),
                    _Steps(
                      icon: Icons.chat_bubble_outline,
                      title: 'ChatGPT',
                      steps: const [
                        'Open Settings → Apps & Connectors. Under Advanced, '
                            'turn on developer mode if custom connectors are '
                            'hidden.',
                        'Create a connector, name it CONECTR, paste the '
                            'server address and choose OAuth.',
                        'Sign in with your CONECTR account and tap Allow.',
                      ],
                    ),
                    _Steps(
                      icon: Icons.terminal,
                      title: 'Claude Code',
                      steps: const [
                        'Run the command below in a terminal.',
                        'In Claude Code, type /mcp, choose conectr and sign '
                            'in with your CONECTR account.',
                      ],
                      command:
                          'claude mcp add --transport http conectr $url',
                      onCopy: _copy,
                    ),
                    _Steps(
                      icon: Icons.hub_outlined,
                      title: 'Other AI apps',
                      steps: const [
                        'Any app that supports remote MCP servers '
                            '(Streamable HTTP with OAuth sign-in) can connect: '
                            'add a server with the address above.',
                      ],
                    ),
                  ],
                ),
                Section(
                  title: '3 · Ask, then accept',
                  children: [
                    ListTile(
                      leading: const Icon(Icons.notifications_outlined),
                      title: const Text(
                        'Try "How much did I spend on food this month?", '
                        '"Remind me to call the bank on Friday" or "I just '
                        'had an ice cream".',
                      ),
                      subtitle: const Text(
                        'Suggestions arrive as a notification. Accept them '
                        'there, or in the app they are for.',
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.sync),
                      title: const Text('Sync now'),
                      subtitle: Text(switch (ref.watch(aiLastSyncProvider).value) {
                        null => 'CONECTR also syncs by itself every 15 minutes',
                        final last =>
                          'Last: ${last.result} · ${_AppTile._ago(last.at)}\n'
                              'CONECTR also syncs by itself every 15 minutes',
                      }),
                      trailing: _syncing
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : null,
                      onTap: _syncing ? null : _syncNow,
                    ),
                  ],
                ),
                Section(
                  title: 'Access',
                  children: [
                    ListTile(
                      leading: const Icon(Icons.verified_user_outlined),
                      title: const Text('AI apps you allowed'),
                      subtitle: const Text(
                        'See them and remove access. Turning sharing off in '
                        'an app deletes the copy AI apps read.',
                      ),
                      trailing: const Icon(Icons.open_in_new, size: 20),
                      onTap: () => launchUrl(
                        Uri.parse(aiAccessUrl),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AppTile extends StatelessWidget {
  const _AppTile({required this.name, required this.where, this.state});

  final String name;
  final String where;
  final AiAppState? state;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final sharing = s != null && s.inUse && !s.off;
    final status = switch (s) {
      null => '',
      _ when !s.inUse => 'Not turned on yet',
      _ when s.off => 'Off',
      _ when s.uploadedAt == 0 => 'On · waiting to upload',
      _ => 'On · last shared ${_ago(s.uploadedAt)}',
    };
    return ListTile(
      leading: Icon(
        sharing ? Icons.check_circle : Icons.radio_button_unchecked,
        color: sharing ? Theme.of(context).colorScheme.primary : null,
      ),
      title: Text(name),
      subtitle: Text('$status\nIn $name: $where'),
      isThreeLine: true,
    );
  }

  static String _ago(int ms) {
    final d = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(ms),
    );
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }
}

class _Steps extends StatelessWidget {
  const _Steps({
    required this.icon,
    required this.title,
    required this.steps,
    this.command,
    this.onCopy,
  });

  final IconData icon;
  final String title;
  final List<String> steps;
  final String? command;
  final void Function(String text, String what)? onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExpansionTile(
      leading: Icon(icon),
      title: Text(title),
      shape: const Border(),
      collapsedShape: const Border(),
      childrenPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('${i + 1}. ${steps[i]}'),
          ),
        if (command != null)
          Card(
            margin: const EdgeInsets.only(top: 4),
            color: theme.colorScheme.surfaceContainerHighest,
            child: ListTile(
              dense: true,
              title: SelectableText(
                command!,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                ),
              ),
              trailing: IconButton(
                tooltip: 'Copy',
                icon: const Icon(Icons.copy, size: 20),
                onPressed: () => onCopy?.call(command!, 'Command'),
              ),
            ),
          ),
      ],
    );
  }
}
