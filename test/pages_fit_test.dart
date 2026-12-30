import 'package:conectr/core/ai/ai_files.dart';
import 'package:conectr/core/apps/app_catalog.dart';
import 'package:conectr/core/apps/sync_app.dart';
import 'package:conectr/core/backup/backup_destination.dart';
import 'package:conectr/core/friends/friendship.dart';
import 'package:conectr/features/ai/ai_connect_screen.dart';
import 'package:conectr/features/ai/ai_shares.dart';
import 'package:conectr/features/auth/email_login_screen.dart';
import 'package:conectr/features/auth/login_screen.dart';
import 'package:conectr/features/connections/add_app_screen.dart';
import 'package:conectr/features/connections/connections_screen.dart';
import 'package:conectr/features/connections/linked_app_screen.dart';
import 'package:conectr/features/dashboard/dashboard_screen.dart';
import 'package:conectr/features/destinations/choose_destination_screen.dart';
import 'package:conectr/features/destinations/connect_drive_screen.dart';
import 'package:conectr/features/destinations/exocloud_key_screen.dart';
import 'package:conectr/features/friends/find_friend_screen.dart';
import 'package:conectr/features/friends/friends_screen.dart';
import 'package:conectr/features/home/home_shell.dart';
import 'package:conectr/features/profile/username_screen.dart';
import 'package:conectr/features/settings/settings_screen.dart';
import 'package:conectr/features/setup/folder_setup_screen.dart';
import 'package:conectr/features/sync/backup_gate.dart';
import 'package:conectr/features/sync/backup_screen.dart';
import 'package:conectr/features/sync/connect_github_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/pages.dart';

/// Every page, on every kind of phone: nothing overflows, and its last
/// button or line can be scrolled clear of Android's navigation bar.
void main() {
  setUpAll(loadFonts);

  final busyWorld = World(
    backups: {SyncApp.xpenc: paused(), SyncApp.planr: readyToImport()},
    friends: [
      link('ravi', Relation.friend),
      link('a_name_as_long_as_they', Relation.friend),
    ],
    requests: [link('kabir_with_a_long_name', Relation.incoming)],
  );
  const newWorld = World(
    destination: null,
    connected: false,
    folders: [],
    installed: {},
  );
  const exoCloud = World(
    destination: BackupDestination.exoCloud,
    connected: false,
  );

  const withoutGoogle = World(google: false, connected: false);

  const oldData = World(
    aiAges: {
      AiApp.xpenc: Duration(minutes: 2),
      AiApp.planr: Duration(minutes: 28),
      AiApp.fitns: Duration(days: 2),
      AiApp.exomaps: Duration(days: 3),
    },
  );

  // As long as a name may be, in a script with tall letters.
  const longName = 'घर का हिसाब और खर्च की डायरी';
  final aegis = SyncApp.added('Aegis');
  final long = SyncApp.added(longName);
  final ownApps = World(
    added: const ['Aegis', longName, 'Loop Habit Tracker'],
    folders: [SyncApp.xpenc, aegis, long],
    backups: {aegis: readyToImport()},
  );
  const ownAppsInExoCloud = World(
    destination: BackupDestination.exoCloud,
    added: ['Aegis', longName],
  );

  final pages = <String, (Widget, World)>{
    'Dashboard, own apps': (const DashboardScreen(), ownApps),
    'Dashboard, own apps in ExoCloud': (
      const DashboardScreen(),
      ownAppsInExoCloud,
    ),
    'Connections, own apps': (const ConnectionsScreen(), ownApps),
    'Settings, own apps': (const SettingsScreen(), ownApps),
    'Own app, all well': (BackupScreen(app: long), ownApps),
    'Own app, to import': (BackupScreen(app: aegis), ownApps),
    'Own app, folder': (FolderSetupScreen(app: long), ownApps),
    'Own app, ExoCloud': (BackupGate(app: long), ownAppsInExoCloud),
    'Add an app': (const AddAppScreen(), ownApps),
    'Add an app, ExoCloud': (const AddAppScreen(), ownAppsInExoCloud),
    'Dashboard': (const DashboardScreen(), busyWorld),
    'Dashboard, all well': (const DashboardScreen(), const World()),
    'Dashboard, nothing connected': (const DashboardScreen(), newWorld),
    'Friends': (const FriendsScreen(), busyWorld),
    'Friends, none yet': (const FriendsScreen(), const World()),
    'Connections': (const ConnectionsScreen(), busyWorld),
    'Connections, no apps': (const ConnectionsScreen(), newWorld),
    'Settings': (const SettingsScreen(), const World()),
    'Settings, new': (const SettingsScreen(), newWorld),
    'App, all well': (const BackupScreen(), const World()),
    'App, paused': (const BackupScreen(), busyWorld),
    'App, to import': (const BackupScreen(app: SyncApp.planr), busyWorld),
    for (final app in AppCatalog.passingOn) ...{
      app.name: (LinkedAppScreen(app: app), const World()),
      '${app.name}, not here': (LinkedAppScreen(app: app), newWorld),
    },
    'AI apps': (const AiConnectScreen(), const World()),
    'AI apps, old data': (const AiConnectScreen(), oldData),
    'AI apps, nothing shared': (
      const AiConnectScreen(),
      const World(aiAges: {}),
    ),
    'AI apps, no apps': (const AiConnectScreen(), newWorld),
    'Back up to': (const ChooseDestinationScreen(), const World()),
    'Google Drive': (const ConnectDriveScreen(), newWorld),
    'Google Drive, without Google': (const ConnectDriveScreen(), withoutGoogle),
    'Back up to, without Google': (
      const ChooseDestinationScreen(),
      withoutGoogle,
    ),
    'Sign in, without Google': (const LoginScreen(), withoutGoogle),
    'GitHub': (const ConnectGithubScreen(), newWorld),
    'ExoCloud, new key': (const ExoCloudKeyScreen(), exoCloud),
    'ExoCloud, enter key': (
      const ExoCloudKeyScreen(),
      const World(
        destination: BackupDestination.exoCloud,
        connected: false,
        keyCheck: 'check',
      ),
    ),
    for (final app in SyncApp.values)
      'Folder for ${app.name}': (FolderSetupScreen(app: app), const World()),
    'Sign in': (const LoginScreen(), newWorld),
    'Email': (const EmailLoginScreen(), newWorld),
    'Username': (const UsernameScreen(), newWorld),
    'Find a friend': (const FindFriendScreen(), const World()),
  };

  for (final phone in phones) {
    group(phone.name, () {
      pages.forEach((name, page) {
        testWidgets(name, (tester) async {
          await showPage(
            tester,
            page.$1,
            world: page.$2,
            phone: phone,
            brightness: phone == phones.first
                ? Brightness.light
                : Brightness.dark,
            pushed: true,
          );
          expect(tester.takeException(), isNull);
          _expectNothingCutOff(tester);
          await _scrollToEnd(tester);
          expect(tester.takeException(), isNull);
          _expectAllClear(tester, phone);
          _expectNothingCutOff(tester);
        });
      });
    });
  }

  testWidgets('the tabs end above their bar', (tester) async {
    for (final phone in phones) {
      await showPage(tester, const HomeShell(), world: busyWorld, phone: phone);
      expect(tester.takeException(), isNull);
      final bar = tester.getRect(find.byType(NavigationBar));
      expect(bar.bottom, phone.size.height);
      for (final label in ['Dashboard', 'Friends', 'Connections', 'Settings']) {
        final text = find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(label),
        );
        expect(
          tester.getRect(text.first).bottom,
          lessThanOrEqualTo(phone.size.height - phone.bottomBar),
        );
      }
    }
  });

  testWidgets('a found friend keeps their name beside no button', (
    tester,
  ) async {
    for (final phone in phones) {
      await showPage(
        tester,
        const FindFriendScreen(),
        phone: phone,
        pushed: true,
      );
      await tester.enterText(find.byType(TextField), 'a_long_username');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      final name = tester.getRect(find.text('@a_long_username'));
      final button = tester.getRect(
        find.widgetWithText(FilledButton, 'Add friend'),
      );
      expect(name.width, greaterThan(80));
      expect(button.top, greaterThanOrEqualTo(name.bottom));
    }
  });

  testWidgets('a button can stand beside text', (tester) async {
    await showPage(
      tester,
      Scaffold(
        body: Row(
          children: [
            const Expanded(child: Text('@asha')),
            FilledButton(onPressed: () {}, child: const Text('Add')),
            OutlinedButton(onPressed: () {}, child: const Text('Cancel')),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text('@asha')).width, greaterThan(80));
  });

  testWidgets('the tick on Accept shows', (tester) async {
    for (final brightness in Brightness.values) {
      await showPage(
        tester,
        const FriendsScreen(),
        world: busyWorld,
        brightness: brightness,
      );
      final tick = find.byIcon(Icons.check);
      final scheme = Theme.of(tester.element(tick)).colorScheme;
      expect(IconTheme.of(tester.element(tick)).color, scheme.onPrimary);
    }
  });

  testWidgets('Connections lists every app', (tester) async {
    await showPage(tester, const ConnectionsScreen());
    for (final app in ['XPENC', 'PLANR', 'FITNS', 'ExoMaps', 'ORBTR']) {
      expect(find.text(app), findsOneWidget);
    }
    expect(find.text('Shares with FITNS and PLANR'), findsOneWidget);
    expect(find.text('Logs to XPENC'), findsOneWidget);
  });

  testWidgets('Connections says when AI apps read old data', (tester) async {
    await showPage(tester, const ConnectionsScreen(), world: oldData);
    expect(find.text('4 apps shared, 2 need opening'), findsOneWidget);
    await showPage(
      tester,
      const ConnectionsScreen(),
      world: const World(aiAges: {}),
    );
    expect(find.textContaining('suggest entries you approve'), findsOneWidget);
  });

  testWidgets('AI apps starts with the apps, old ones to open', (tester) async {
    await showPage(tester, const AiConnectScreen(), world: oldData);
    final last = tester.getRect(find.text('ExoMaps'));
    for (final app in ['XPENC', 'PLANR', 'FITNS']) {
      expect(tester.getRect(find.text(app)).top, lessThan(last.top));
    }
    expect(
      tester.getRect(find.text('Connect an AI app')).top,
      greaterThan(last.bottom),
    );
    expect(find.text('Sent 2 min ago'), findsOneWidget);
    expect(find.text('Sent 2 days ago'), findsOneWidget);
    expect(find.text('Open it to send new data'), findsNWidgets(2));
    // Only the two old ones have the button.
    expect(find.widgetWithText(FilledButton, 'Open'), findsNWidgets(2));
    expect(find.bySemanticsLabel('Open FITNS'), findsOneWidget);
    expect(find.bySemanticsLabel('Open ExoMaps'), findsOneWidget);
  });

  testWidgets('AI apps reads everything again on coming back', (tester) async {
    await showPage(tester, const AiConnectScreen(), world: oldData);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AiConnectScreen)),
    );
    var reads = 0;
    container.listen(aiAppStatesProvider, (_, next) {
      if (next.hasValue && !next.isLoading) reads++;
    });
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(reads, greaterThan(0));
    expect(tester.takeException(), isNull);
  });
}

Future<void> _scrollToEnd(WidgetTester tester) async {
  final page = find.byWidgetPredicate(
    (w) => w is CustomScrollView || w is SingleChildScrollView,
  );
  for (var i = 0; i < 4; i++) {
    await tester.drag(page.last, const Offset(0, -3000), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 400));
  }
  await tester.pump(const Duration(milliseconds: 400));
}

/// No words end in "…".
void _expectNothingCutOff(WidgetTester tester) {
  for (final e in find.byType(RichText).evaluate()) {
    final words = e.renderObject! as RenderParagraph;
    expect(
      words.didExceedMaxLines,
      isFalse,
      reason: '"${words.text.toPlainText()}" is cut off',
    );
  }
}

/// At the end of a page, everything it shows is above the navigation bar and
/// inside the sides.
void _expectAllClear(WidgetTester tester, Phone phone) {
  final screen = phone.size;
  for (final kind in [Text, FilledButton, OutlinedButton]) {
    for (final e in find.byType(kind).evaluate()) {
      final box = e.renderObject! as RenderBox;
      if (!box.attached || !box.hasSize) continue;
      // Both corners: a title may have been made smaller to fit.
      final rect = Rect.fromPoints(
        box.localToGlobal(Offset.zero),
        box.localToGlobal(box.size.bottomRight(Offset.zero)),
      );
      expect(
        rect.bottom,
        lessThanOrEqualTo(screen.height - phone.bottomBar + 0.5),
        reason: '${e.widget} is under the navigation bar',
      );
      expect(rect.left, greaterThanOrEqualTo(-0.5), reason: '${e.widget}');
      expect(
        rect.right,
        lessThanOrEqualTo(screen.width + 0.5),
        reason: '${e.widget}',
      );
    }
  }
}
