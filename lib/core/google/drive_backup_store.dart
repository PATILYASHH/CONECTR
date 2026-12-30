import 'dart:convert';
import 'dart:typed_data';

import 'package:intl/intl.dart';

import '../apps/sync_app.dart';
import '../backup/backup_destination.dart';
import '../backup/backup_meta.dart';
import '../backup/backup_store.dart';
import '../backup/git_blob_sha.dart';
import '../backup/sync_errors.dart';
import '../storage/secure_store.dart';
import 'drive_api.dart';
import 'google_auth.dart';

/// Drive access is gone (revoked, or consent needed again). Only
/// reconnecting Google Drive fixes it.
class DriveNotAuthorizedException implements Exception {
  const DriveNotAuthorizedException();
}

/// Backups as files in the user's own Drive: one visible `EXOBACKUPS`
/// folder with a folder per app inside (`XPENC BACKUP`, `PLANR BACKUP`),
/// one new file per upload, the newest by Drive's `createdTime` being
/// "latest". Drive has no compare-and-swap, so an upload is checked
/// afterwards: if anything else was created since the version it replaced,
/// it takes itself back out and reports a conflict.
///
/// Everything is found by tag (`appProperties.connector`), never by folder,
/// so a duplicate folder from two phones racing to create one doesn't
/// matter: `exobackups` the top folder, `exobackups-<app>` each app's,
/// `exobackup-<app>` each backup.
class DriveBackupStore implements BackupStore {
  DriveBackupStore(
    this._api,
    this._store, {
    this.app = SyncApp.xpenc,
    Future<String?> Function(String email)? token,
    Future<void> Function(String token)? forgetToken,
  }) : _fetchToken = token ?? GoogleAuth.driveToken,
       _forgetToken = forgetToken ?? GoogleAuth.forgetToken;

  final DriveApi _api;
  final SecureStore _store;
  final SyncApp app;
  final Future<String?> Function(String email) _fetchToken;
  final Future<void> Function(String token) _forgetToken;

  static const rootFolderName = 'EXOBACKUPS';
  static const rootTag = 'exobackups';
  static String folderTagOf(SyncApp app) => 'exobackups-${app.id}';
  static String backupTagOf(SyncApp app) => 'exobackup-${app.id}';

  /// XPENC's backups before `EXOBACKUPS`: one `XPENC Backup` folder, every
  /// file tagged `connector=backup`. Read once, to carry the latest across.
  static const legacyBackupTag = 'backup';

  String get _backupTag => backupTagOf(app);

  /// Newest kept; older ones are deleted after each successful upload.
  static const keep = 30;

  /// The old folder was looked at this run; see [_carryOverLegacy].
  bool _legacyChecked = false;

  String? _token;
  final _files = <String, DriveFile>{};

  @override
  BackupDestination get destination => BackupDestination.googleDrive;

  @override
  Future<bool> isConnected() async => await _store.getDriveEmail() != null;

  /// Access tokens last about an hour and Play Services caches them; a 401
  /// usually means a stale one. Forget it and try once more with a fresh
  /// token before calling it revoked.
  @override
  Future<T> guard<T>(Future<T> Function() attempt) async {
    try {
      return await attempt();
    } on DriveApiException catch (e) {
      final stale = _token;
      if (e.statusCode != 401 || stale == null) rethrow;
      _token = null;
      await _forgetToken(stale).catchError((_) {});
      return attempt();
    }
  }

  @override
  Future<bool?> accessWorks() async {
    final email = await _store.getDriveEmail();
    if (email == null) return false;
    return await _fetchToken(email) != null;
  }

  @override
  Future<void> ensureReady() async {
    final token = await _session();
    final root = await _folder(
      token,
      cached: await _store.getDriveRootFolderId(),
      tag: rootTag,
      name: rootFolderName,
    );
    await _store.setDriveRootFolderId(root);
    final mine = await _folder(
      token,
      cached: await _store.getDriveAppFolderId(app),
      tag: folderTagOf(app),
      name: app.cloudFolder,
      parentId: root,
    );
    await _store.setDriveAppFolderId(app, mine);
  }

  /// The cached folder while it's still there, else the one tagged [tag],
  /// else a new one.
  Future<String> _folder(
    String token, {
    required String? cached,
    required String tag,
    required String name,
    String? parentId,
  }) async {
    if (cached != null) {
      final folder = await _api.getFile(token, cached);
      if (folder != null && !folder.trashed) return cached;
    }
    return await _api.findFolder(token, tag) ??
        await _api.createFolder(token, name, tag, parentId: parentId);
  }

  /// Found by tag, not by folder, so a second folder from two phones
  /// racing to create one doesn't matter.
  @override
  Future<RemoteBackup?> latest() async {
    final files = await _api.listTagged(
      await _session(),
      _backupTag,
      pageSize: 1,
      firstPageOnly: true,
    );
    if (files.isNotEmpty) return _remember(files.first);
    final carried = await _carryOverLegacy();
    return carried == null ? null : _remember(carried);
  }

  /// XPENC's backups lived in an `XPENC Backup` folder before `EXOBACKUPS`.
  /// The first time there's no XPENC backup in the new folder, the old
  /// folder's latest is copied in — same bytes, same tags apart from the
  /// new one — so nothing is lost and phones that were in step stay in
  /// step (same content; see `BackupSyncService`). The old files are left
  /// where they are.
  Future<DriveFile?> _carryOverLegacy() async {
    if (app != SyncApp.xpenc || _legacyChecked) return null;
    _legacyChecked = true;
    final token = await _session();
    final legacy = await _api.listTagged(
      token,
      legacyBackupTag,
      pageSize: 1,
      firstPageOnly: true,
    );
    if (legacy.isEmpty) return null;
    final old = legacy.first;
    final bytes = await _api.download(token, old.id);
    if (bytes == null) return null;
    await ensureReady();
    final meta = metaOf(old);
    return _api.upload(
      token,
      name: meta == null ? '${app.name} backup.json' : fileName(meta, app: app),
      parentId: (await _store.getDriveAppFolderId(app))!,
      appProperties: {
        ...old.appProperties,
        'connector': _backupTag,
        'contentSha': gitBlobSha(bytes),
      },
      bytes: bytes,
    );
  }

  @override
  Future<String?> contentShaOf(RemoteBackup backup) async =>
      (await _fileOf(backup))?.appProperties['contentSha'];

  @override
  Future<Uint8List?> download(RemoteBackup backup) async =>
      _api.download(await _session(), backup.versionId);

  @override
  Future<RemoteBackup> upload(
    List<int> bytes,
    BackupMeta meta, {
    required RemoteBackup? replacing,
  }) async {
    final token = await _session();
    if (await _store.getDriveAppFolderId(app) == null) await ensureReady();
    final created = await _api.upload(
      token,
      name: fileName(meta, app: app),
      parentId: (await _store.getDriveAppFolderId(app))!,
      appProperties: appPropertiesOf(meta, gitBlobSha(bytes), app: app),
      bytes: bytes,
      mimeType: app.mimeType,
    );

    // Did anyone else's backup land after the one this replaces?
    final since = await _api.listTagged(
      token,
      _backupTag,
      createdAfter: replacing?.committedAt,
    );
    if (since.any((f) => f.id != created.id)) {
      // Deleting our own file must work — if it didn't, it would quietly
      // stand as latest. So that error wins over the conflict.
      await _api.delete(token, created.id);
      throw const BackupConflictException();
    }

    final all = await _api.listTagged(token, _backupTag);
    for (final old in all.skip(keep)) {
      if (old.id == created.id) continue;
      await _api.delete(token, old.id).catchError((_) {});
    }
    return _remember(created);
  }

  /// `XPENC 2026-11-27 09.40 — Pixel 7.json` — for people; Connector
  /// itself goes by tags and Drive's times.
  static String fileName(BackupMeta meta, {SyncApp app = SyncApp.xpenc}) =>
      '${app.name} ${DateFormat('yyyy-MM-dd HH.mm').format(meta.backupModifiedAt.toLocal())}'
      ' — ${meta.deviceName}${app.endingOf(meta.sourceFileName)}';

  /// Every key+value stays under Drive's 124-byte limit: device names are
  /// capped at 40 characters, file names here at 110 bytes.
  static Map<String, String> appPropertiesOf(
    BackupMeta meta,
    String sha, {
    SyncApp app = SyncApp.xpenc,
  }) => {
    'connector': backupTagOf(app),
    'deviceId': meta.deviceId,
    'deviceName': meta.deviceName,
    'backupModified': meta.backupModifiedAt.toUtc().toIso8601String(),
    'sourceFile': _shorten(meta.sourceFileName, app.endingOf),
    'contentSha': sha,
  };

  /// [name] cut to 110 bytes, not characters: an added app's can be in any
  /// script. Its ending stays, as the pulled file needs it.
  static String _shorten(String name, String Function(String) endingOf) {
    bool fits(String s) => utf8.encode(s).length <= 110;
    if (fits(name)) return name;
    final ending = endingOf(name);
    final start = name.runes.toList();
    String cut;
    do {
      start.removeLast();
      cut = '${String.fromCharCodes(start)}$ending';
    } while (!fits(cut));
    return cut;
  }

  /// A file without readable tags is still a backup, just one without
  /// metadata — like an old-style GitHub commit.
  static BackupMeta? metaOf(DriveFile file) {
    final p = file.appProperties;
    final deviceId = p['deviceId'];
    final deviceName = p['deviceName'];
    final modified = DateTime.tryParse(p['backupModified'] ?? '');
    if (deviceId == null || deviceName == null || modified == null) {
      return null;
    }
    return BackupMeta(
      deviceId: deviceId,
      deviceName: deviceName,
      backupModifiedAt: modified.toUtc(),
      sourceFileName: p['sourceFile'] ?? '',
    );
  }

  RemoteBackup _remember(DriveFile file) {
    _files[file.id] = file;
    return RemoteBackup(
      versionId: file.id,
      committedAt: file.createdTime!,
      meta: metaOf(file),
    );
  }

  Future<DriveFile?> _fileOf(RemoteBackup backup) async {
    final known = _files[backup.versionId];
    if (known != null) return known;
    final file = await _api.getFile(await _session(), backup.versionId);
    if (file != null) _files[file.id] = file;
    return file;
  }

  Future<String> _session() async {
    final cached = _token;
    if (cached != null) return cached;
    final email = await _store.getDriveEmail();
    if (email == null) {
      throw SyncSetupException("Google Drive isn't connected yet.");
    }
    final token = await _fetchToken(email);
    if (token == null) throw const DriveNotAuthorizedException();
    return _token = token;
  }
}
