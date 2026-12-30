import 'package:conectr/core/apps/sync_app.dart';
import 'package:conectr/core/backup/backup_destination.dart';
import 'package:conectr/features/auth/login_screen.dart';
import 'package:conectr/features/connections/add_app_screen.dart';
import 'package:conectr/features/destinations/choose_destination_screen.dart';
import 'package:conectr/features/sync/backup_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/pages.dart';

/// F-Droid's build has no Google Play Services, so no Google sign-in and no
/// Drive (docs/fdroid): no page may lead there, or offer it.
void main() {
  setUpAll(loadFonts);

  testWidgets('signing in offers what there is', (tester) async {
    await showPage(tester, const LoginScreen(), world: const World());
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.textContaining('Drive'), findsOneWidget);

    await showPage(
      tester,
      const LoginScreen(),
      world: const World(google: false),
    );
    expect(find.text('Continue with Google'), findsNothing);
    expect(find.textContaining('Drive'), findsNothing);
    expect(find.textContaining('ExoCloud or GitHub'), findsOneWidget);
    expect(find.text('Continue with email'), findsOneWidget);
    expect(find.text('Continue with GitHub'), findsOneWidget);
  });

  testWidgets('Drive is listed, but not as something to pick', (tester) async {
    await showPage(
      tester,
      const ChooseDestinationScreen(),
      world: const World(google: false, destination: null),
    );
    expect(
      find.text('Not available in this version of Connector.'),
      findsOneWidget,
    );
    expect(find.text('Easiest'), findsNothing);
    final drive = tester.widget<InkWell>(
      find.ancestor(
        of: find.text('Google Drive'),
        matching: find.byType(InkWell),
      ),
    );
    expect(drive.onTap, isNull);
  });

  testWidgets('an account that backs up to Drive is told what to do', (
    tester,
  ) async {
    await showPage(
      tester,
      const BackupGate(),
      world: const World(google: false, connected: false),
    );
    expect(find.text('Connect Google Drive'), findsNothing);
    expect(
      find.text("This version of Connector can't use Google Drive"),
      findsOneWidget,
    );
    await tester.tap(find.text('Change backup storage'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ChooseDestinationScreen), findsOneWidget);
  });

  testWidgets('apps the user adds go to GitHub alone', (tester) async {
    const world = World(
      google: false,
      destination: BackupDestination.exoCloud,
      added: ['Aegis'],
    );
    for (final page in [
      const AddAppScreen(),
      BackupGate(app: SyncApp.added('Aegis')),
    ]) {
      await showPage(tester, page, world: world);
      expect(find.text('Choose GitHub'), findsOneWidget);
      expect(find.textContaining('Drive'), findsNothing);
    }
  });
}
