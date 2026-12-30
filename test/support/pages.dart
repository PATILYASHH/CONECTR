import 'dart:convert';
import 'dart:io';

import 'package:conectr/core/apps/app_catalog.dart';
import 'package:conectr/core/apps/app_flows.dart';
import 'package:conectr/core/apps/sync_app.dart';
import 'package:conectr/core/backup/auto_sync_settings.dart';
import 'package:conectr/core/backup/backup_destination.dart';
import 'package:conectr/core/backup/backup_meta.dart';
import 'package:conectr/core/backup/sync_state.dart';
import 'package:conectr/core/friends/friendship.dart';
import 'package:conectr/core/profile/account_settings_repository.dart';
import 'package:conectr/core/profile/profile_repository.dart';
import 'package:conectr/core/providers.dart';
import 'package:conectr/core/supabase/auth_service.dart';
import 'package:conectr/core/theme/app_theme.dart';
import 'package:conectr/features/ai/ai_shares.dart';
import 'package:conectr/core/ai/ai_files.dart';
import 'package:conectr/features/friends/friends_controller.dart';
import 'package:conectr/features/friends/shared_sync_runner.dart';
import 'package:conectr/features/sync/backup_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState;

/// Renders Connector's pages with made-up data: no Supabase, no plugins, no
/// network. For checking that every page fits every phone.

const me = Profile(id: 'me', username: 'asha', displayName: 'Asha');

class _Auth implements AuthService {
  @override
  String? get currentEmail => 'asha@example.com';

  @override
  Stream<AuthState> get onAuthStateChange => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Destination extends BackupDestinationNotifier {
  _Destination(this.value);
  final BackupDestination? value;
  @override
  Future<BackupDestination?> build() async => value;
}

class _Settings extends AutoSyncSettingsNotifier {
  @override
  Future<AutoSyncSettings> build() async => AutoSyncSettings.defaults;
}

class _Backups extends BackupController {
  _Backups(super.app, this.view);
  final BackupView view;
  @override
  BackupView build() => view;
}

class _Friends extends FriendsController {
  _Friends(this.overview);
  final FriendsOverview overview;
  @override
  Future<FriendsOverview> build() async => overview;
  @override
  Future<void> refresh() async {}

  /// Everyone exists, by a name as long as they come.
  @override
  Future<Profile?> findUser(String username) async =>
      Profile(id: 'x-$username', username: username);
}

FriendLink link(String name, Relation relation) => FriendLink(
  friendshipId: 'f-$name',
  other: Profile(id: name, username: name),
  relation: relation,
  since: DateTime(2026, 12, 20, 9, 30),
);

RemoteBackup backupFrom(String device, {String id = 'other', DateTime? at}) =>
    RemoteBackup(
      versionId: 'v1',
      committedAt: at ?? DateTime.now().subtract(const Duration(minutes: 5)),
      meta: BackupMeta(
        deviceId: id,
        deviceName: device,
        backupModifiedAt:
            at ?? DateTime.now().subtract(const Duration(minutes: 5)),
        sourceFileName: '271226XPENCEBACKUP.json',
      ),
    );

/// Backed up from this phone five minutes ago.
BackupView upToDate() {
  final at = DateTime.now().subtract(const Duration(minutes: 5));
  return BackupView(
    sync: SyncState()
      ..remote = backupFrom('Pixel 9', id: 'this', at: at)
      ..baseVersionId = 'v1'
      ..lastHandledLocalModified = at
      ..lastUploadAt = at
      ..lastCheckAt = at,
    localModified: at,
    localName: '271226XPENCEBACKUP.json',
    thisDeviceId: 'this',
  );
}

/// A backup from another phone waits to be imported.
BackupView readyToImport() {
  final view = upToDate();
  final other = backupFrom('Galaxy S24 of the living room');
  view.sync
    ..remote = other
    ..baseVersionId = 'v0'
    ..pendingImport = other;
  return view;
}

BackupView paused() {
  final view = upToDate();
  view.sync
    ..problem =
        'GitHub no longer accepts this phone. Reconnect it to carry on '
        'backing up.'
    ..problemNeedsReconnect = true;
  return view;
}

class World {
  const World({
    this.destination = BackupDestination.googleDrive,
    this.google = true,
    this.connected = true,
    this.installed = const {'xpenc', 'planr', 'fitns', 'exomaps', 'orbtr'},
    this.flows = const AppFlows(
      tripsToFitns: true,
      placesToPlanr: true,
      logsToXpenc: true,
    ),
    this.folders = const [SyncApp.xpenc, SyncApp.planr],
    this.added = const [],
    this.backups = const {},
    this.friends = const [],
    this.requests = const [],
    this.keyCheck,
    this.aiAges = const {
      AiApp.xpenc: Duration(minutes: 10),
      AiApp.exomaps: Duration(minutes: 10),
      AiApp.fitns: Duration(minutes: 10),
    },
  });

  final BackupDestination? destination;

  /// False for F-Droid's build.
  final bool google;
  final bool connected;

  /// `LinkedApp.id`s.
  final Set<String> installed;
  final AppFlows flows;
  final List<SyncApp> folders;

  /// Apps the user added, by name.
  final List<String> added;
  final Map<SyncApp, BackupView> backups;
  final List<FriendLink> friends;
  final List<FriendLink> requests;
  final String? keyCheck;

  /// How long ago each app that shares with AI apps last sent its data.
  final Map<AiApp, Duration> aiAges;

  List<Override> get overrides => [
    authServiceProvider.overrideWithValue(_Auth()),
    currentUserIdProvider.overrideWithValue(me.id),
    myProfileProvider.overrideWith((ref) async => me),
    backupDestinationProvider.overrideWith(() => _Destination(destination)),
    googleAvailableProvider.overrideWithValue(google),
    backupConnectedProvider.overrideWith((ref) async => connected),
    driveEmailProvider.overrideWith((ref) async => 'asha@example.com'),
    githubLoginProvider.overrideWith((ref) async => 'asha'),
    deviceNameProvider.overrideWith((ref) async => 'Pixel 9'),
    accountSettingsProvider.overrideWith(
      (ref) async =>
          AccountSettings(destination: destination, exoCloudKeyCheck: keyCheck),
    ),
    xpencInstalledProvider.overrideWith(
      (ref) async => installed.contains('xpenc'),
    ),
    packageInstalledProvider.overrideWith(
      (ref, package) async =>
          package != null &&
          installed.contains(
            AppCatalog.all.firstWhere((a) => a.packageName == package).id,
          ),
    ),
    appFlowsProvider.overrideWith((ref) async => flows),
    backupFolderUriProvider.overrideWith(
      (ref, app) async => folders.contains(app)
          ? 'content://tree/primary%3ADownload%2FBACKUP%20${Uri.encodeComponent(app.name)}'
          : null,
    ),
    autoSyncSettingsProvider.overrideWith(_Settings.new),
    autoSyncScheduleProvider.overrideWith((ref) async {}),
    sharedSyncRunnerProvider.overrideWithValue(null),
    sharedEntriesProvider.overrideWith(
      (ref) async => {
        'ravi': [
          const FriendEntry(
            byMe: true,
            theyOwe: true,
            amountMinor: 125000,
            currency: 'INR',
            date: '2026-12-20',
            note: 'Train tickets to Pune for the long weekend',
            status: 'accepted',
            updatedAt: '1',
          ),
        ],
      },
    ),
    backupControllerProvider.overrideWith2(
      (app) => _Backups(app, backups[app] ?? upToDate()),
    ),
    friendsControllerProvider.overrideWith(
      () => _Friends(
        FriendsOverview(myId: me.id, friends: friends, incoming: requests),
      ),
    ),
    aiAppStatesProvider.overrideWith((ref) async {
      final now = DateTime.now();
      int sent(AiApp app) => switch (aiAges[app]) {
        null => 0,
        final ago => now.subtract(ago).millisecondsSinceEpoch,
      };
      return {
        for (final app in AiApp.values)
          app: (
            inUse: aiAges.containsKey(app),
            off: false,
            handedAt: sent(app),
            uploadedAt: sent(app),
          ),
      };
    }),
    aiLastSyncProvider.overrideWith((ref) async => null),
  ];
}

class Phone {
  const Phone(this.name, this.size, {this.text = 1, this.bottomBar = 48});
  final String name;
  final Size size;

  /// Android's font size setting.
  final double text;

  /// 48 for the three-button bar, 24 or so for gestures.
  final double bottomBar;
}

const phones = [
  Phone('normal', Size(384, 832)),
  Phone('small', Size(320, 568)),
  Phone('large text', Size(384, 832), text: 1.3),
  Phone('largest text', Size(360, 740), text: 2),
  Phone('sideways', Size(832, 384), bottomBar: 24),
];

Future<void> loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return;
  final fonts = '$root/bin/cache/artifacts/material_fonts';
  Future<ByteData> read(String name) async =>
      ByteData.sublistView(File('$fonts/$name').readAsBytesSync());
  final roboto = FontLoader('Roboto');
  for (final w in ['Regular', 'Medium', 'Bold']) {
    roboto.addFont(read('Roboto-$w.ttf'));
  }
  await roboto.load();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(read('MaterialIcons-Regular.otf'))).load();
}

Future<void> showPage(
  WidgetTester tester,
  Widget page, {
  Phone phone = const Phone('normal', Size(384, 832)),
  World world = const World(),
  Brightness brightness = Brightness.light,
  bool pushed = false,
  List<Override> overrides = const [],
}) async {
  FlutterSecureStorage.setMockInitialValues({
    'added_apps': jsonEncode([
      for (final name in world.added) {'name': name},
    ]),
  });
  PackageInfo.setMockInitialValues(
    appName: 'Connector',
    packageName: 'com.yash.xpenc.conectr',
    version: '1.8.0',
    buildNumber: '16',
    buildSignature: '',
  );
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = phone.size
    ..padding = FakeViewPadding(top: 28, bottom: phone.bottomBar)
    ..viewPadding = FakeViewPadding(top: 28, bottom: phone.bottomBar);
  tester.platformDispatcher
    ..textScaleFactorTestValue = phone.text
    ..platformBrightnessTestValue = brightness;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [...world.overrides, ...overrides],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        home: pushed ? _Pusher(page) : page,
      ),
    ),
  );
  // Not pumpAndSettle: a spinner never settles.
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Opens [page] on top of another one, so it has its back button.
class _Pusher extends StatefulWidget {
  const _Pusher(this.page);
  final Widget page;
  @override
  State<_Pusher> createState() => _PusherState();
}

class _PusherState extends State<_Pusher> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => widget.page));
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}
