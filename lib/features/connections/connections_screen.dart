import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/apps/app_catalog.dart';
import '../../core/apps/sync_app.dart';
import '../../core/config/links.dart';
import '../../core/providers.dart';
import '../../core/widgets/app_page.dart';
import '../../core/widgets/section.dart';
import '../ai/ai_connect_screen.dart';
import '../ai/ai_shares.dart';
import '../sync/backup_gate.dart';
import 'add_app_screen.dart';
import 'app_row.dart';
import 'linked_app_screen.dart';

/// Opens [app]'s connection page: setup first if needed, then its backup
/// dashboard (see `BackupGate`).
Future<void> openAppConnection(NavigatorState navigator, SyncApp app) =>
    navigator.push(appConnectionRoute(app));

Route<void> appConnectionRoute(SyncApp app) => MaterialPageRoute<void>(
  settings: RouteSettings(name: routeNameOf(app)),
  builder: (_) => BackupGate(app: app),
);

Future<void> openXpencConnection(NavigatorState navigator) =>
    openAppConnection(navigator, SyncApp.xpenc);

String routeNameOf(SyncApp app) => '/connections/${app.id}';

final xpencRouteName = routeNameOf(SyncApp.xpenc);

/// Opens any app's page: its backup, or what it passes on.
Future<void> openLinkedApp(NavigatorState navigator, LinkedApp app) {
  final syncApp = app.syncApp;
  if (syncApp != null) return openAppConnection(navigator, syncApp);
  return navigator.push(
    MaterialPageRoute<void>(builder: (_) => LinkedAppScreen(app: app)),
  );
}

/// The Connections tab: every app Connector works with, and AI apps.
class ConnectionsScreen extends ConsumerWidget {
  const ConnectionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shared = aiSharesLine(ref.watch(aiSharesProvider).map((s) => s.$2));
    return AppPage(
      title: const Text('Connections'),
      children: [
        const PageIntro(
          'Your apps stay offline. Connector goes online for them.',
        ),
        Section(
          title: 'Backup and sync',
          children: [
            for (final app in ref.watch(syncAppsProvider))
              AppRow(app: AppCatalog.of(app)),
            ListTile(
              leading: const SizedBox.square(
                dimension: 44,
                child: Icon(Icons.add),
              ),
              horizontalTitleGap: 14,
              title: const Text('Add another app'),
              subtitle: const Text('Any app that saves backup files'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AddAppScreen()),
              ),
            ),
          ],
        ),
        Section(
          title: 'Works through Connector',
          children: [for (final app in AppCatalog.passingOn) AppRow(app: app)],
        ),
        Section(
          title: 'AI apps',
          children: [
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: const Text('Claude, ChatGPT and more'),
              subtitle: Text(
                shared ??
                    'They read what you share and suggest entries you approve',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AiConnectScreen(),
                ),
              ),
            ),
          ],
        ),
        Section(
          title: 'More',
          children: [
            ListTile(
              leading: const Icon(Icons.apps_outlined),
              title: const Text('More apps from ExoSynk Labs'),
              trailing: const Icon(Icons.open_in_new, size: 20),
              onTap: () => openLink(Links.exosynkLabs),
            ),
            ListTile(
              leading: const Icon(Icons.lightbulb_outline),
              title: const Text('Suggest an app'),
              trailing: const Icon(Icons.open_in_new, size: 20),
              onTap: () => openLink(Links.requestFeature),
            ),
          ],
        ),
      ],
    );
  }
}
