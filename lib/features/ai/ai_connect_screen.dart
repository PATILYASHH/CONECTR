import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ai/ai_sync.dart';
import '../../core/config/app_config.dart';
import '../../core/notifications/app_notifications.dart';
import '../../core/format/when.dart';
import '../../core/widgets/app_page.dart';
import '../../core/widgets/open_xpenc_button.dart';
import '../../core/widgets/section.dart';
import '../connections/app_row.dart';
import '../connections/xpenc_status.dart';
import 'ai_shares.dart';

/// CONECTR's MCP server: the address AI apps connect to.
String get mcpServerUrl => '${AppConfig.supabaseUrl}/functions/v1/mcp';

/// Where the user sees and removes the AI apps they allowed.
const aiAccessUrl = 'https://conectr.exosynk.com/oauth/consent';

/// "AI apps": what the user's apps share with AI apps and how old that is,
/// how to connect Claude, ChatGPT and others to CONECTR's MCP server, and
/// who has access.
class AiConnectScreen extends ConsumerStatefulWidget {
  const AiConnectScreen({super.key});

  @override
  ConsumerState<AiConnectScreen> createState() => _AiConnectScreenState();
}

class _AiConnectScreenState extends ConsumerState<AiConnectScreen> {
  bool _syncing = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    // Connections keeps these from when it was built; what the background
    // sent since shows from the start.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _readAgain();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _readAgain() => ref
    ..invalidate(aiAppStatesProvider)
    ..invalidate(aiLastSyncProvider);

  /// Back from an app that was just opened: what it handed over goes out
  /// now, and its row is right again. Quiet, because nobody asked for it.
  Future<void> _onResume() async {
    _readAgain();
    await AiSync(
      announce: AppNotifications.aiSuggestion,
      withdraw: AppNotifications.aiSuggestionGone,
    ).run(wait: const Duration(seconds: 10));
    if (mounted) _readAgain();
  }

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
    _readAgain();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 6)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = ref.watch(aiLastSyncProvider).value;
    final url = mcpServerUrl;

    return AppPage(
      title: const Text('AI apps'),
      children: [
        const PageIntro(
          'Claude, ChatGPT and other AI apps can read what your apps send '
          'here, and suggest changes. You accept each one first, unless you '
          'told XPENC or PLANR not to ask.',
        ),
        Section(
          title: 'What AI apps can see',
          children: [
            for (final (source, share) in ref.watch(aiSharesProvider))
              _ShareRow(source: source, share: share),
            ListTile(
              leading: const Icon(Icons.sync),
              title: const Text('Sync now'),
              subtitle: Text(
                [
                  if (last != null) _lastSync(last),
                  'Syncs by itself every 15 minutes',
                ].join('\n'),
              ),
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
          title: 'Connect an AI app',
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
              command: 'claude mcp add --transport http conectr $url',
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
          title: 'Ask, then accept',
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
    );
  }
}

/// "Last sync 3 min ago", and how it ended when that wasn't well.
String _lastSync(({String result, int at}) last) {
  final ago = formatAgo(DateTime.fromMillisecondsSinceEpoch(last.at));
  final well = last.result == AiSync.describe(AiSyncOutcome.synced, null);
  return well ? 'Last sync $ago' : 'Last sync $ago: ${last.result}';
}

/// What AI apps can read of one app. Opening the app is what sends new data,
/// and where sharing is turned on.
class _ShareRow extends StatelessWidget {
  const _ShareRow({required this.source, required this.share});

  final AiSource source;
  final AiShare share;

  @override
  Widget build(BuildContext context) {
    final (tone, icon) = switch (share.kind) {
      AiShareKind.fresh => (StatusTone.ok, Icons.check_circle_outline),
      AiShareKind.old => (StatusTone.attention, Icons.error_outline),
      AiShareKind.waiting => (StatusTone.busy, Icons.schedule),
      // Gone from the phone, but not from what AI apps read.
      AiShareKind.notHere when share.shared => (
        StatusTone.attention,
        Icons.error_outline,
      ),
      _ => (StatusTone.off, null),
    };
    final opens = switch (share.kind) {
      AiShareKind.old => true,
      AiShareKind.off => !share.shared,
      _ => false,
    };
    return AppLine(
      app: source.app,
      tone: tone,
      icon: icon,
      line: share.text,
      hint: share.hint,
      action: opens ? ('Open', () => openApp(context, source.app)) : null,
    );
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
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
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
