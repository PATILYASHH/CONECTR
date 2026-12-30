import 'package:conectr/core/apps/sync_app.dart';
import 'package:conectr/core/backup/backup_destination.dart';
import 'package:conectr/core/backup/backup_folder_service.dart';
import 'package:conectr/core/providers.dart';
import 'package:conectr/core/storage/secure_store.dart';
import 'package:conectr/features/connections/add_app_screen.dart';
import 'package:conectr/features/connections/connections_screen.dart';
import 'package:conectr/features/dashboard/dashboard_screen.dart';
import 'package:conectr/features/destinations/choose_destination_screen.dart';
import 'package:conectr/features/settings/settings_screen.dart';
import 'package:conectr/features/setup/folder_setup_screen.dart';
import 'package:conectr/features/sync/backup_gate.dart';
import 'package:conectr/features/sync/backup_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/pages.dart';

/// Adding any app that saves its backups as files, and removing it again.
void main() {
  setUpAll(loadFonts);

  final aegis = SyncApp.added('Aegis');
  final withAegis = World(
    added: const ['Aegis'],
    folders: [SyncApp.xpenc, aegis],
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pump();
    await tester.tap(what);
    await settle(tester);
  }

  testWidgets('from Connections: a name, then its folder', (tester) async {
    await showPage(tester, const ConnectionsScreen());
    await tap(tester, find.text('Add another app'));
    expect(find.byType(AddAppScreen), findsOneWidget);

    await tester.enterText(find.byType(TextField), ' Aegis ');
    await tap(tester, find.widgetWithText(FilledButton, 'Continue'));

    expect(await SecureStore().getAddedApps(), [aegis]);
    expect(find.byType(FolderSetupScreen), findsOneWidget);
    expect(find.text('Connect Aegis'), findsOneWidget);
    expect(find.textContaining('the newest file'), findsOneWidget);

    // Back is Connections, not the form.
    await tester.pageBack();
    await settle(tester);
    expect(find.byType(AddAppScreen), findsNothing);
    expect(find.text('Aegis'), findsOneWidget);
  });

  testWidgets('a name that can\'t be used says why, and adds nothing', (
    tester,
  ) async {
    await showPage(tester, const AddAppScreen(), world: withAegis);
    for (final (name, why) in [
      ('', "Enter the app's name."),
      ('xpenc', 'Connector already works with XPENC'),
      ('AEGIS', 'You already added Aegis.'),
      ('a/b', 'letters, numbers'),
    ]) {
      await tester.enterText(find.byType(TextField), name);
      await tap(tester, find.widgetWithText(FilledButton, 'Continue'));
      expect(find.textContaining(why), findsOneWidget, reason: name);
    }
    expect(await SecureStore().getAddedApps(), [aegis]);
    expect(find.byType(AddAppScreen), findsOneWidget);
  });

  testWidgets('with ExoCloud it says what to choose instead', (tester) async {
    const exoCloud = World(
      destination: BackupDestination.exoCloud,
      added: ['Aegis'],
    );
    await showPage(tester, const AddAppScreen(), world: exoCloud);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Choose Google Drive or GitHub'), findsOneWidget);
    await tap(tester, find.text('Change backup storage'));
    expect(find.byType(ChooseDestinationScreen), findsOneWidget);

    await showPage(tester, BackupGate(app: aegis), world: exoCloud);
    expect(find.text('Choose Google Drive or GitHub'), findsOneWidget);
    // Connector's own apps go on as ever.
    await showPage(tester, const BackupGate(), world: exoCloud);
    expect(find.byType(BackupScreen), findsOneWidget);

    await showPage(tester, const ConnectionsScreen(), world: exoCloud);
    expect(find.text("ExoCloud can't keep it"), findsOneWidget);
  });

  testWidgets('switching to ExoCloud says which apps stop', (tester) async {
    await showPage(
      tester,
      const ChooseDestinationScreen(changing: true),
      world: withAegis,
    );
    await tap(tester, find.text('ExoCloud'));
    expect(find.textContaining('Aegis stops backing up'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    await tap(tester, find.text('GitHub'));
    expect(find.textContaining('stops backing up'), findsNothing);
  });

  testWidgets('an added app is on the Dashboard and in Settings', (
    tester,
  ) async {
    await showPage(tester, const DashboardScreen(), world: withAegis);
    expect(find.text('Aegis'), findsOneWidget);
    // Never "Get" it: Connector doesn't know where.
    expect(find.bySemanticsLabel('Get Aegis'), findsNothing);
    await showPage(tester, const SettingsScreen(), world: withAegis);
    expect(
      find.text('Aegis backup folder', skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('a pulled backup is found by its file name', (tester) async {
    await showPage(
      tester,
      BackupScreen(app: aegis),
      world: World(
        added: const ['Aegis'],
        folders: [aegis],
        backups: {aegis: readyToImport()},
      ),
    );
    expect(find.textContaining('"CONNECTOR Aegis.json"'), findsOneWidget);
    expect(find.text("I've imported it"), findsOneWidget);
    expect(find.text('Open Aegis'), findsNothing);
  });

  testWidgets('removing it asks first, then forgets it', (tester) async {
    await showPage(tester, const ConnectionsScreen(), world: withAegis);
    final store = SecureStore();
    await store.setBackupFolderUri('tree', app: aegis);
    await tap(tester, find.text('Aegis'));
    expect(find.byType(BackupScreen), findsOneWidget);

    await tap(tester, find.text('Remove from Connector'));
    expect(find.textContaining('stay where they are'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(await store.getAddedApps(), [aegis]);

    await tap(tester, find.text('Remove from Connector'));
    await tap(tester, find.widgetWithText(TextButton, 'Remove'));
    expect(await store.getAddedApps(), isEmpty);
    expect(await store.getBackupFolderUri(app: aegis), isNull);
    expect(find.byType(BackupScreen), findsNothing);
    expect(find.text('Aegis'), findsNothing);
  });

  testWidgets("Connector's own apps can't be removed", (tester) async {
    await showPage(tester, const BackupScreen());
    expect(
      find.text('Remove from Connector', skipOffstage: false),
      findsNothing,
    );
  });

  testWidgets('a folder another app saves to is refused', (tester) async {
    final folders = _Folders();
    await showPage(
      tester,
      FolderSetupScreen(app: aegis),
      world: const World(added: ['Aegis']),
      overrides: [backupFolderServiceProvider.overrideWithValue(folders)],
    );
    final store = SecureStore();
    await store.setBackupFolderUri('xpenc-tree');

    folders.next = 'xpenc-tree';
    await tap(tester, find.text('Choose the folder'));
    expect(find.textContaining('XPENC already uses that folder'), findsOne);
    expect(await store.getBackupFolderUri(app: aegis), isNull);

    folders.next = 'aegis-tree';
    await tap(tester, find.text('Choose the folder'));
    expect(await store.getBackupFolderUri(app: aegis), 'aegis-tree');
  });
}

class _Folders implements BackupFolderService {
  String? next;

  @override
  Future<String?> pickBackupFolder() async => next;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
