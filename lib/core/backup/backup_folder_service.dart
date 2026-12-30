import 'dart:typed_data';

import 'package:saf_stream/saf_stream.dart';
import 'package:saf_util/saf_util.dart';
import 'package:saf_util/saf_util_platform_interface.dart' show SafDocumentFile;

import '../apps/sync_app.dart';

/// Talks to XPENC's own backup folder — the public `Download/BACKUP XPENC`
/// directory XPENC already writes symmetric JSON backups into (see
/// XPENC's `structure.md` §"Backup & Export"). Connector never touches
/// XPENC's private app storage or database directly; it only reads and
/// writes files XPENC itself already knows how to produce and import.
class BackupFolderService {
  BackupFolderService() : _safUtil = SafUtil(), _safStream = SafStream();

  final SafUtil _safUtil;
  final SafStream _safStream;

  /// Opens the SAF folder picker. The user should navigate to and select
  /// XPENC's `Download/BACKUP XPENC` folder. Returns the persisted tree
  /// URI to store (via `SecureStore`) for future sessions, or null if the
  /// user cancelled.
  Future<String?> pickBackupFolder() async {
    final dir = await _safUtil.pickDirectory(
      writePermission: true,
      persistablePermission: true,
    );
    return dir?.uri;
  }

  Future<bool> hasAccess(String treeUri) {
    return _safUtil.hasPersistedPermission(
      treeUri,
      checkRead: true,
      checkWrite: true,
    );
  }

  /// The most recently modified backup [app] has written to the folder, or
  /// null if none exist yet.
  Future<SafDocumentFile?> findLatestBackupFile(
    String treeUri, {
    SyncApp app = SyncApp.xpenc,
  }) async {
    return newestBackup(await _safUtil.list(treeUri), app);
  }

  /// The newest of [files] that is a backup [app] made. Only the app's own
  /// names count (`SyncApp.isOwnBackup`, e.g. `DDMMYYXPENCEBACKUP.json`) —
  /// not just any `.json` — so the file Connector itself writes here on a
  /// pull is never mistaken for the app's newest backup and pushed straight
  /// back up.
  static SafDocumentFile? newestBackup(
    Iterable<SafDocumentFile> files,
    SyncApp app,
  ) {
    SafDocumentFile? newest;
    for (final file in files) {
      if (file.isDir || !app.isOwnBackup(file.name)) continue;
      // Any file counts for an added app, so also one just created, with
      // nothing in it yet.
      if (app.isAdded && file.length == 0) continue;
      if (newest == null || file.lastModified > newest.lastModified) {
        newest = file;
      }
    }
    return newest;
  }

  Future<Uint8List> readFile(String fileUri) {
    return _safStream.readFileBytes(fileUri);
  }

  /// Writes [bytes] as a new backup file into the folder so XPENC's own
  /// restore flow can pick it up. Overwrites a same-named file rather than
  /// piling up duplicates on every sync.
  ///
  /// Android adds an ending of its own when [mimeType] and the one in
  /// [fileName] disagree; it never does for `application/octet-stream`.
  Future<void> writeRestoredBackup(
    String treeUri,
    String fileName,
    Uint8List bytes, {
    String mimeType = 'application/json',
  }) {
    return _safStream.writeFileBytes(
      treeUri,
      fileName,
      mimeType,
      bytes,
      overwrite: true,
    );
  }
}
