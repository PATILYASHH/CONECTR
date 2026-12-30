import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../apps/sync_app.dart';
import '../backup/auto_sync_settings.dart';
import '../backup/sync_rules.dart';
import '../backup/sync_state.dart';
import '../backup/sync_state_signal.dart';

/// The phone's keystore refused a read or write — usually for a moment
/// (two engines starting at once, the device still locked). Nothing was
/// deleted; the next try usually works.
class SecureStoreException implements Exception {
  SecureStoreException(this.key, this.cause);

  final String key;
  final Object cause;

  @override
  String toString() => "SecureStoreException($key): $cause";
}

/// Everything Connector needs to remember between launches that isn't
/// already in the Supabase session: the GitHub token (Supabase only hands
/// this back once, on the OAuth redirect — see [AuthService]), the chosen
/// backup folder, auto-sync settings and state. Also read by the background
/// sync job, which has no Supabase session of its own.
class SecureStore {
  SecureStore() : _storage = const FlutterSecureStorage(aOptions: _android);

  /// `resetOnError` is on by default, and it means: on any keystore hiccup,
  /// delete *everything* — the GitHub token, the folder, sync state. The app
  /// and the background job are two engines in one process, so a hiccup
  /// is no rarity; each one silently disconnected GitHub. Off, a failed read
  /// is just an error ([SecureStoreException]) that the next run retries.
  static const _android = AndroidOptions(resetOnError: false);

  final FlutterSecureStorage _storage;

  Future<String?> _read(String key) async {
    try {
      return await _storage.read(key: key);
    } on PlatformException catch (e) {
      throw SecureStoreException(key, e);
    }
  }

  Future<void> _write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } on PlatformException catch (e) {
      throw SecureStoreException(key, e);
    }
  }

  Future<void> _delete(String key) async {
    try {
      await _storage.delete(key: key);
    } on PlatformException catch (e) {
      throw SecureStoreException(key, e);
    }
  }

  static const _githubTokenKey = 'github_provider_token';
  static const _githubLoginKey = 'github_login';
  static const _githubRefreshTokenKey = 'github_refresh_token';
  static const _backupFolderUriKey = 'backup_folder_uri';
  static const _autoBackupKey = 'auto_backup';
  static const _autoPullKey = 'auto_pull';
  static const _deviceIdKey = 'device_id';
  static const _deviceNameKey = 'device_name';
  static const _syncStateKey = 'sync_state';
  static const _destinationKey = 'backup_destination';
  static const _exoCloudKeyKey = 'exocloud_key';
  static const _driveEmailKey = 'google_drive_email';
  static const _driveFolderIdKey = 'google_drive_folder_id';
  static const _driveRootFolderIdKey = 'google_drive_exobackups_id';
  static const _addedAppsKey = 'added_apps';

  /// XPENC keeps the keys it had before other apps synced, so nothing a
  /// phone already stored is lost; every other app gets its own.
  static String _syncStateKeyFor(SyncApp app) =>
      app == SyncApp.xpenc ? _syncStateKey : '${app.id}_sync_state';
  static String _folderUriKeyFor(SyncApp app) => app == SyncApp.xpenc
      ? _backupFolderUriKey
      : '${app.id}_backup_folder_uri';
  static String _driveAppFolderKeyFor(SyncApp app) =>
      'google_drive_folder_${app.id}';

  /// The apps the user added themselves, on this phone.
  Future<List<SyncApp>> getAddedApps() async {
    final raw = await _read(_addedAppsKey);
    if (raw == null) return const [];
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
    final apps = <SyncApp>[];
    for (final entry in json is List ? json : const []) {
      final name = entry is Map ? entry['name'] : null;
      if (name is String && SyncApp.nameError(name, apps) == null) {
        apps.add(SyncApp.added(name));
      }
    }
    return apps;
  }

  /// Every app that may be set up on this phone: Connector's own, then the
  /// user's.
  Future<List<SyncApp>> getApps() async => [
    ...SyncApp.values,
    ...await getAddedApps(),
  ];

  Future<void> addApp(SyncApp app) async {
    final apps = await getAddedApps();
    if (apps.contains(app)) return;
    await _writeAddedApps([...apps, app]);
  }

  /// Forgets [app], its folder and where its sync stood. Its backups in the
  /// cloud stay: added again by the same name, it finds them.
  Future<void> removeApp(SyncApp app) async {
    // The folder first: without it nothing syncs the app any more, whatever
    // happens to the rest.
    for (final key in [
      _folderUriKeyFor(app),
      _syncStateKeyFor(app),
      _driveAppFolderKeyFor(app),
    ]) {
      await _delete(key);
    }
    await _writeAddedApps([
      for (final a in await getAddedApps())
        if (a != app) a,
    ]);
  }

  Future<void> _writeAddedApps(List<SyncApp> apps) => _write(
    _addedAppsKey,
    jsonEncode([
      for (final app in apps) {'name': app.name},
    ]),
  );

  /// The account's backup destination, mirrored from `account_settings` so
  /// the background job — which has no Supabase client — knows where to
  /// sync. See `BackupDestination.key`.
  Future<String?> getBackupDestination() => _read(_destinationKey);

  Future<void> setBackupDestination(String? key) =>
      key == null ? _delete(_destinationKey) : _write(_destinationKey, key);

  /// This phone's copy of the ExoCloud key (base64). Never leaves the
  /// phone except as the recovery key the user writes down.
  Future<List<int>?> getExoCloudKey() async {
    final value = await _read(_exoCloudKeyKey);
    return value == null ? null : base64Decode(value);
  }

  Future<void> setExoCloudKey(List<int>? key) => key == null
      ? _delete(_exoCloudKeyKey)
      : _write(_exoCloudKeyKey, base64Encode(key));

  /// The Google account Drive was connected with — the hint for fetching
  /// Drive tokens silently, on phones with several Google accounts.
  Future<String?> getDriveEmail() => _read(_driveEmailKey);

  Future<void> setDriveEmail(String? email) =>
      email == null ? _delete(_driveEmailKey) : _write(_driveEmailKey, email);

  /// The old `XPENC Backup` folder's id, from before `EXOBACKUPS`.
  Future<String?> getDriveFolderId() => _read(_driveFolderIdKey);

  Future<void> setDriveFolderId(String? id) =>
      id == null ? _delete(_driveFolderIdKey) : _write(_driveFolderIdKey, id);

  /// The `EXOBACKUPS` folder's id, looked up again when it's gone.
  Future<String?> getDriveRootFolderId() => _read(_driveRootFolderIdKey);

  Future<void> setDriveRootFolderId(String? id) => id == null
      ? _delete(_driveRootFolderIdKey)
      : _write(_driveRootFolderIdKey, id);

  /// [app]'s folder inside `EXOBACKUPS` (`XPENC BACKUP`, `PLANR BACKUP`).
  Future<String?> getDriveAppFolderId(SyncApp app) =>
      _read(_driveAppFolderKeyFor(app));

  Future<void> setDriveAppFolderId(SyncApp app, String? id) => id == null
      ? _delete(_driveAppFolderKeyFor(app))
      : _write(_driveAppFolderKeyFor(app), id);

  /// Forgets how this phone reached its destination — tokens, keys, ids —
  /// and the sync state built on it. For switching destination.
  Future<void> forgetDestination() async {
    for (final key in [
      _githubTokenKey,
      _githubRefreshTokenKey,
      _githubLoginKey,
      _exoCloudKeyKey,
      _driveEmailKey,
      _driveFolderIdKey,
      _driveRootFolderIdKey,
      for (final app in await getApps()) ...[
        _syncStateKeyFor(app),
        _driveAppFolderKeyFor(app),
      ],
    ]) {
      await _delete(key);
    }
  }

  Future<void> setGithubToken(String token) => _write(_githubTokenKey, token);

  Future<String?> getGithubToken() => _read(_githubTokenKey);

  /// Set only for GitHub sign-ins that expire (a GitHub App's, after 8
  /// hours) — what renews them; see `GithubTokenRefresher`. Null deletes
  /// it, as a sign-in that doesn't expire should.
  Future<void> setGithubRefreshToken(String? token) => token == null
      ? _delete(_githubRefreshTokenKey)
      : _write(_githubRefreshTokenKey, token);

  Future<String?> getGithubRefreshToken() => _read(_githubRefreshTokenKey);

  Future<void> setGithubLogin(String login) => _write(_githubLoginKey, login);

  Future<String?> getGithubLogin() => _read(_githubLoginKey);

  /// The folder [app] writes its own backups to, picked through SAF.
  Future<void> setBackupFolderUri(String uri, {SyncApp app = SyncApp.xpenc}) =>
      _write(_folderUriKeyFor(app), uri);

  Future<String?> getBackupFolderUri({SyncApp app = SyncApp.xpenc}) =>
      _read(_folderUriKeyFor(app));

  Future<AutoSyncSettings> getAutoSyncSettings() async {
    const defaults = AutoSyncSettings.defaults;
    final mode = await _read(_autoBackupKey);
    final pull = await _read(_autoPullKey);
    return AutoSyncSettings(
      autoBackup: AutoBackup.values.asNameMap()[mode] ?? defaults.autoBackup,
      autoPull: pull == null ? defaults.autoPull : pull == 'true',
    );
  }

  Future<void> setAutoSyncSettings(AutoSyncSettings settings) async {
    await _write(_autoBackupKey, settings.autoBackup.name);
    await _write(_autoPullKey, '${settings.autoPull}');
  }

  Future<String?> getDeviceId() => _read(_deviceIdKey);

  Future<void> setDeviceId(String id) => _write(_deviceIdKey, id);

  /// Null until the user renames this phone; see `DeviceIdentity`.
  Future<String?> getDeviceName() => _read(_deviceNameKey);

  Future<void> setDeviceName(String name) => _write(_deviceNameKey, name);

  Future<SyncState> getSyncState({SyncApp app = SyncApp.xpenc}) async {
    final raw = await _read(_syncStateKeyFor(app));
    if (raw == null) return SyncState();
    try {
      return SyncState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on FormatException {
      // Unreadable (e.g. written by a future version) — start clean rather
      // than wedge every sync on it.
      return SyncState();
    }
  }

  Future<void> saveSyncState(SyncState state, {SyncApp app = SyncApp.xpenc}) =>
      _write(_syncStateKeyFor(app), jsonEncode(state.toJson()));

  /// Every update in this isolate, in order. Shared by every [SecureStore]
  /// here, since a provider and a sync service may each hold their own.
  static Future<void> _stateWrites = Future.value();

  /// Load, change, save — the only way state should be written. Updates in
  /// one isolate run one after another, so none saves a copy loaded before
  /// another's change landed; across isolates, `SyncLock` keeps syncs apart.
  Future<SyncState> updateSyncState(
    void Function(SyncState s) change, {
    SyncApp app = SyncApp.xpenc,
  }) {
    final update = _stateWrites.then((_) async {
      final state = await getSyncState(app: app);
      change(state);
      await saveSyncState(state, app: app);
      SyncStateSignal.notify();
      return state;
    });
    // A failed update mustn't wedge every later one.
    _stateWrites = update.then((_) {}, onError: (_) {});
    return update;
  }

  /// Everything but this phone's identity: a new random id after signing
  /// back in would make this phone's own uploads look like another phone's.
  Future<void> clearAll() async {
    final keep = {_deviceIdKey, _deviceNameKey};
    // A copy: deleting while iterating what readAll hands back can throw.
    final Map<String, String> all;
    try {
      all = await _storage.readAll();
    } on PlatformException catch (e) {
      throw SecureStoreException('*', e);
    }
    for (final key in all.keys.toList()) {
      if (!keep.contains(key)) await _storage.delete(key: key);
    }
  }
}
