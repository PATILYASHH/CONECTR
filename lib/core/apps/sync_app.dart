import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../backup/backup_destination.dart';

/// An app whose own backup files Connector carries to the cloud and back:
/// one Connector knows ([values]), or any other the user added by name
/// ([SyncApp.added]).
///
/// Everything lives under one roof per destination — the `EXOBACKUPS`
/// GitHub repo, the `EXOBACKUPS` Drive folder, ExoCloud rows tagged by
/// [id] — with a folder per app inside ([cloudFolder]), so adding an app
/// never adds another repo or top-level folder.
@immutable
class SyncApp {
  const SyncApp._({
    required this.id,
    required this.name,
    required this.packageName,
    required this.cloudFolder,
    required this.cloudFile,
    required this.pulledFile,
    required this.pullsIntoFolder,
    required this.localFolderHint,
    required this.makeBackupHint,
    required this.folderSetupHint,
    required this.importHint,
    required this.newBackupHint,
    required this.notificationSlot,
    this._ownBackupName,
  });

  static const xpenc = SyncApp._(
    id: 'xpenc',
    name: 'XPENC',
    packageName: 'com.yash.xpenc',
    cloudFolder: 'XPENC BACKUP',
    cloudFile: 'xpenc_backup.json',
    pulledFile: 'xpenc_backup.json',
    pullsIntoFolder: true,
    localFolderHint: '"Download/BACKUP XPENC"',
    makeBackupHint: 'In XPENC: Settings → Backup & Restore → Backup now.',
    folderSetupHint:
        'In XPENC, open Settings → Backup & Restore and take a backup once '
        'if you haven\'t already — it writes a JSON file into a '
        '"Download/BACKUP XPENC" folder.\n\nThen pick that same folder here '
        'so Connector can read and write it.',
    importHint:
        'Open XPENC and it takes it in by itself — or asks first, if this '
        'phone has changes of its own. With an older XPENC: Settings → '
        'Backup & Restore → Import from file (xpenc_backup.json), then tap '
        '"I\'ve imported it".',
    newBackupHint:
        'Open XPENC to take it in — it does by itself, or asks first if '
        'this phone has changes of its own. Backups from this phone '
        'wait until then.',
    notificationSlot: 0,
    ownBackupName: r'^\d{6}XPENCEBACKUP(\s?\(\d+\))?\.json$',
  );

  static const planr = SyncApp._(
    id: 'planr',
    name: 'PLANR',
    packageName: 'com.exosynk.planr',
    cloudFolder: 'PLANR BACKUP',
    cloudFile: 'planr_backup.json',
    pulledFile: 'planr_backup.json',
    pullsIntoFolder: false,
    localFolderHint: "PLANR's auto-backup folder",
    makeBackupHint:
        'In PLANR: Settings → Backup & sync → turn on Auto-backup & sync '
        'folder, then Back up now.',
    folderSetupHint:
        'In PLANR, open Settings → Backup & sync and turn on "Auto-backup & '
        'sync folder" — it saves a PLANRBACKUP file there after every '
        'change.\n\nThen pick that same folder here so Connector can read '
        'and write it.',
    importHint:
        'Open PLANR and it takes it in by itself — or asks first, if this '
        'phone has changes of its own.',
    newBackupHint:
        'Open PLANR to take it in — it does by itself, or asks first if '
        'this phone has changes of its own. Backups from this phone '
        'wait until then.',
    notificationSlot: 1,
    ownBackupName: r'^\d{6}PLANRBACKUP(\s?\(\d+\))?\.json$',
  );

  static const fitns = SyncApp._(
    id: 'fitns',
    name: 'FITNS',
    packageName: 'com.trakvrs.fitns',
    cloudFolder: 'FITNS BACKUP',
    cloudFile: 'fitns_backup.json',
    pulledFile: 'fitns_backup.json',
    pullsIntoFolder: false,
    localFolderHint: '"Download/BACKUP FITNS"',
    makeBackupHint:
        'In FITNS: Settings → CONECTR → turn on Back up online. It saves a '
        'backup then, and each time you leave FITNS.',
    folderSetupHint:
        'In FITNS, open Settings → CONECTR and turn on "Back up online" — it '
        'saves a FITNSBACKUP file into a "Download/BACKUP FITNS" folder then, '
        'and each time you leave FITNS.\n\nThen pick that same folder here '
        'so Connector can read and write it.',
    // Restoring replaces everything in FITNS, so it never does by itself.
    importHint:
        'Open FITNS: it waits on Today, and restoring it replaces everything '
        'in FITNS on this phone.',
    newBackupHint:
        'Open FITNS to look at it and restore it. Backups from this phone '
        'wait until then.',
    notificationSlot: 2,
    ownBackupName: r'^\d{6}FITNSBACKUP(\s?\(\d+\))?\.json$',
  );

  /// The apps Connector knows, in the order it lists them. Those the user
  /// added come after them, see `SecureStore.getApps`.
  static const values = [xpenc, planr, fitns];

  /// [values], in a sentence.
  static const valuesInWords = 'XPENC, PLANR and FITNS';

  /// Any app that writes backup files into a folder, added by the user as
  /// [name]. The name is all two phones have in common, so it decides where
  /// the backups go: the same name, however it's capitalised, is the same
  /// app. Check it with [nameError] first.
  factory SyncApp.added(String name) {
    final clean = cleanName(name);
    final key = clean.toLowerCase();
    final hash = sha1.convert(utf8.encode(key)).toString();
    return SyncApp._(
      id: 'app-${hash.substring(0, 12)}',
      name: clean,
      packageName: null,
      cloudFolder: '${key.toUpperCase()} BACKUP',
      // No ending: what kind of file it is can change from one backup to the
      // next, and GitHub's history goes by path. The file's own name is in
      // `BackupMeta.sourceFileName`.
      cloudFile: 'backup',
      pulledFile: '$_pulledPrefix$clean',
      pullsIntoFolder: true,
      localFolderHint: "$clean's backup folder",
      makeBackupHint: 'Make one in $clean, saved to that folder.',
      folderSetupHint:
          'Pick the folder $clean saves its backups in. Connector uploads '
          'the newest file there, whatever it is, so pick one that only '
          '$clean uses.\n\nNo backup yet? Turn on automatic backups in '
          '$clean, or export one, first.',
      importHint: '',
      newBackupHint:
          'It\'s in $clean\'s backup folder. Restore it in $clean, then tell '
          'Connector. Backups from this phone wait until then.',
      // Clear of the friends' and AI notifications (`AppNotifications`).
      notificationSlot:
          40000 + int.parse(hash.substring(0, 6), radix: 16) % 10000,
    );
  }

  static const _pulledPrefix = 'CONNECTOR ';
  static const maxNameLength = 30;

  /// The largest backup of an added app Connector carries. It holds the
  /// whole file in memory, several times over while GitHub's API gets it as
  /// text, in a background job Android ends when it takes too much.
  static const maxAddedBackupBytes = 25 * 1024 * 1024;

  static String cleanName(String name) =>
      name.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Why [name] can't be added, or null when it can. [added]: the apps the
  /// user already has. The name becomes a file and folder name, so only what
  /// is safe there.
  static String? nameError(String name, Iterable<SyncApp> added) {
    final clean = cleanName(name);
    if (clean.isEmpty) return "Enter the app's name.";
    if (clean.length > maxNameLength) {
      return 'Use $maxNameLength characters at most.';
    }
    if (!_nameCharacters.hasMatch(clean)) {
      return "Use letters, numbers, spaces and . _ - + & ' ( ) only, "
          'starting with a letter or number.';
    }
    final key = clean.toLowerCase();
    for (final app in values) {
      if (app.name.toLowerCase() == key) {
        return 'Connector already works with ${app.name}. Connect it from '
            'the Connections tab.';
      }
    }
    for (final app in added) {
      if (app.name.toLowerCase() == key) {
        return 'You already added ${app.name}.';
      }
    }
    return null;
  }

  static final _nameCharacters = RegExp(
    r"^[\p{L}\p{N}][\p{L}\p{M}\p{N} ._+&()'-]*$",
    unicode: true,
  );

  /// Stable key: ExoCloud's `app` column, Drive tags, stored-state keys.
  final String id;
  final String name;

  /// Null for an app the user added: Connector knows only its name.
  final String? packageName;

  /// The app's folder inside `EXOBACKUPS` (GitHub and Drive).
  final String cloudFolder;

  /// The one file kept in [cloudFolder] on GitHub, its history the commits.
  final String cloudFile;

  /// The name a backup pulled from another phone is saved under in the
  /// app's own folder — never one of the app's own names, so it's never
  /// mistaken for this phone's newest backup and pushed back up. An added
  /// app's gets its ending too, see [pulledFileFor].
  final String pulledFile;

  /// Whether a pulled backup is also saved into the app's folder, for an
  /// app that can "Import from file" (XPENC, added apps). PLANR and FITNS
  /// take it only from Connector's inbox (`PlanrProvider`, `FitnsProvider`).
  final bool pullsIntoFolder;
  final String localFolderHint;
  final String makeBackupHint;
  final String folderSetupHint;

  /// How a pulled backup gets into the app; see [importHintFor].
  final String importHint;

  /// The same for the notification that one arrived.
  final String newBackupHint;

  /// Which of the notifications are this app's.
  final int notificationSlot;

  /// The names the app gives its backups: `DDMMYYXPENCEBACKUP.json`,
  /// `DDMMYYPLANRBACKUP.json`, `DDMMYYFITNSBACKUP.json`, plus MediaStore's
  /// rare "(1)" suffix. Null for an added app: any file.
  final String? _ownBackupName;

  /// Added by the user, not one Connector knows.
  bool get isAdded => _ownBackupName == null;

  /// `XPENC BACKUP/xpenc_backup.json` in the `EXOBACKUPS` repo.
  String get repoPath => '$cloudFolder/$cloudFile';

  /// ExoCloud is kept by ExoSynk Labs, for its own apps.
  bool worksWith(BackupDestination destination) =>
      !isAdded || destination != BackupDestination.exoCloud;

  /// Whether [fileName] in the app's folder is a backup it made there.
  ///
  /// For an added app that's any file but the one Connector itself writes
  /// ([pulledFile]), hidden ones, and ones still being written.
  bool isOwnBackup(String fileName) {
    final own = _ownBackupName;
    if (own != null) return RegExp(own).hasMatch(fileName);
    return !fileName.startsWith(pulledFile) &&
        !fileName.startsWith('.') &&
        !_unfinished.hasMatch(fileName);
  }

  static final _unfinished = RegExp(
    r'\.(tmp|temp|part|partial|crdownload|download)$',
    caseSensitive: false,
  );

  /// The name to save a pulled backup under, whose name on the other phone
  /// was [sourceFile]. That comes from the cloud, so only a plain ending is
  /// taken from it.
  String pulledFileFor(String? sourceFile) =>
      isAdded ? '$pulledFile${endingOf(sourceFile)}' : pulledFile;

  /// `.json`, or for an added app whatever [sourceFile] ends in.
  String endingOf(String? sourceFile) =>
      isAdded ? _ending.stringMatch(sourceFile ?? '') ?? '' : '.json';

  static final _ending = RegExp(r'(\.tar)?\.[A-Za-z0-9]{1,12}$');

  /// What the backups are, for Drive and Android's folders. An added app's
  /// can be anything.
  String get mimeType =>
      isAdded ? 'application/octet-stream' : 'application/json';

  /// How a pulled backup, called [sourceFile] on the other phone, gets into
  /// the app.
  String importHintFor(String? sourceFile) => isAdded
      ? 'It\'s in the backup folder as "${pulledFileFor(sourceFile)}". '
            'Restore it in $name, then tap "I\'ve imported it".'
      : importHint;

  @override
  bool operator ==(Object other) => other is SyncApp && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'SyncApp($name)';
}
