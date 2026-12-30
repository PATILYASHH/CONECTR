import 'dart:ui' as ui;

import 'package:conectr/core/apps/sync_app.dart';
import 'package:conectr/core/backup/backup_destination.dart';
import 'package:conectr/core/friends/friendship.dart';
import 'package:conectr/features/connections/connections_screen.dart';
import 'package:conectr/features/dashboard/dashboard_screen.dart';
import 'package:conectr/features/destinations/choose_destination_screen.dart';
import 'package:conectr/features/friends/friends_screen.dart';
import 'package:conectr/features/sync/backup_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/pages.dart';

/// Draws the store page's icon and screenshots: the app's own pages, as
/// F-Droid's build shows them, with made-up data. Again after a redesign:
///
///   flutter test --update-goldens tool/fdroid/store_images_test.dart
const _images = '../../fastlane/metadata/android/en-US/images';

void main() {
  setUpAll(loadFonts);

  final world = World(
    google: false,
    destination: BackupDestination.exoCloud,
    folders: const [SyncApp.xpenc, SyncApp.planr, SyncApp.fitns],
    friends: [link('ravi', Relation.friend), link('meera', Relation.friend)],
    requests: [link('kabir', Relation.incoming)],
  );
  final ownApps = World(
    google: false,
    destination: BackupDestination.github,
    added: const ['Aegis', 'Loop Habit Tracker'],
    folders: [
      SyncApp.xpenc,
      SyncApp.planr,
      SyncApp.fitns,
      SyncApp.added('Aegis'),
      SyncApp.added('Loop Habit Tracker'),
    ],
  );

  final shots = <String, (Widget, World, bool pushed)>{
    '1_dashboard': (const DashboardScreen(), world, false),
    '2_backup': (const BackupScreen(), world, true),
    '3_back_up_to': (const ChooseDestinationScreen(), world, true),
    '4_any_app': (const ConnectionsScreen(), ownApps, false),
    '5_friends': (const FriendsScreen(), world, false),
  };

  shots.forEach((name, shot) {
    testWidgets(name, (tester) async {
      await showPage(
        tester,
        shot.$1,
        world: shot.$2,
        phone: const Phone('store', Size(384, 768), bottomBar: 24),
        pushed: shot.$3,
      );
      await _loadImages(tester);
      await expectLater(
        await _draw(tester, find.byType(MaterialApp), scale: 3),
        matchesGoldenFile('$_images/phoneScreenshots/$name.png'),
      );
    });
  });

  // The launcher icon, as large as a store wants it.
  testWidgets('icon', (tester) async {
    tester.view
      ..physicalSize = const Size(512, 512)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Container(
        color: Colors.white,
        alignment: Alignment.center,
        child: Image.asset(
          'assets/logo.png',
          width: 336,
          color: const Color(0xFF222222),
        ),
      ),
    );
    await _loadImages(tester);
    await expectLater(
      find.byType(Container),
      matchesGoldenFile('$_images/icon.png'),
    );
  });
}

/// [finder]'s page as a picture, [scale] times as sharp as it's laid out.
/// `matchesGoldenFile` alone draws one pixel per logical one.
Future<ui.Image> _draw(
  WidgetTester tester,
  Finder finder, {
  required double scale,
}) async {
  var object = tester.renderObject(finder);
  while (!object.isRepaintBoundary) {
    object = object.parent!;
  }
  final layer = object.debugLayer! as OffsetLayer;
  final image = await tester.runAsync(
    () => layer.toImage(object.paintBounds, pixelRatio: scale),
  );
  return image!;
}

Future<void> _loadImages(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await tester.pump();
}
