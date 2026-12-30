import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/apps/app_catalog.dart';
import '../../core/providers.dart';
import '../../core/widgets/app_page.dart';
import '../../core/widgets/section.dart';
import '../connections/app_row.dart';
import '../connections/connections_screen.dart';
import '../connections/xpenc_status.dart';
import '../friends/friends_controller.dart';
import '../home/home_tab.dart';
import '../sync/backup_controller.dart';
import 'activity.dart';
import 'activity_bar.dart';

/// The Dashboard tab: one line for everything that's going on, and the
/// user's own apps — those on this phone or already connected. The rest
/// are a tap away on Connections.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    // All of them, shown or not: watching an app's status is what runs its
    // check on open (see [appStatusProvider]).
    final apps = <AppAndStatus>[
      for (final app in ref.watch(syncAppsProvider))
        (app: AppCatalog.of(app), status: ref.watch(appStatusProvider(app))),
    ];
    final connected = {
      for (final a in apps)
        if (a.status.connected) a.app.id,
    };
    final requests = ref.watch(
      friendsControllerProvider.select((f) => f.value?.incoming.length ?? 0),
    );
    final activity = Activity.of(apps, requests: requests);

    final mine = <LinkedApp>[];
    final others = <LinkedApp>[];
    for (final app in AppCatalog.all) {
      final installed =
          ref.watch(packageInstalledProvider(app.packageName)).value ?? false;
      (installed || connected.contains(app.id) ? mine : others).add(app);
    }
    mine.addAll([
      for (final a in apps)
        if (a.app.syncApp!.isAdded) a.app,
    ]);

    void goTo(HomeTab tab) => ref.read(homeTabProvider.notifier).select(tab);

    // Quiet on failure: each app's row already shows its own trouble.
    Future<void> syncAll() async {
      for (final a in apps) {
        final controller = backupControllerProvider(a.app.syncApp!);
        if (a.status.connected && ref.exists(controller)) {
          try {
            await ref.read(controller.notifier).syncNow();
          } catch (_) {}
        }
      }
    }

    return AppPage(
      title: const Text('Dashboard'),
      actions: [
        Image.asset(
          'assets/logo.png',
          height: 20,
          color: theme.colorScheme.onSurface,
          semanticLabel: 'Connector',
        ),
        const SizedBox(width: 12),
      ],
      onRefresh: () async {
        try {
          await ref.read(friendsControllerProvider.notifier).refresh();
        } catch (_) {}
        await syncAll();
      },
      children: [
        ActivityBar(
          activity: activity,
          syncing: apps.any((a) => a.status.tone == StatusTone.busy),
          onSync: connected.isEmpty ? null : syncAll,
          onTap: switch (activity) {
            Activity(:final app?) => () => openLinkedApp(
              Navigator.of(context),
              app,
            ),
            Activity(kind: ActivityKind.waiting) => () => goTo(HomeTab.friends),
            Activity(kind: ActivityKind.empty) => () => goTo(
              HomeTab.connections,
            ),
            _ => null,
          },
        ),
        Section(
          title: 'Your apps',
          children: [
            for (final app in mine) AppRow(app: app),
            if (others.isNotEmpty)
              ListTile(
                leading: const SizedBox.square(
                  dimension: 44,
                  child: Icon(Icons.add),
                ),
                horizontalTitleGap: 14,
                title: Text(mine.isEmpty ? 'Connect an app' : 'More apps'),
                subtitle: Text(others.map((a) => a.name).join(', ')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => goTo(HomeTab.connections),
              ),
          ],
        ),
      ],
    );
  }
}
