/// An app whose own backup files Connector carries to the cloud and back.
///
/// Everything lives under one roof per destination — the `EXOBACKUPS`
/// GitHub repo, the `EXOBACKUPS` Drive folder, ExoCloud rows tagged by
/// [id] — with a folder per app inside ([cloudFolder]), so adding an app
/// never adds another repo or top-level folder.
enum SyncApp {
  xpenc(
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
  ),
  planr(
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
  ),
  fitns(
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
  );

  const SyncApp({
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
  });

  /// Stable key: ExoCloud's `app` column, Drive tags, stored-state keys.
  final String id;
  final String name;
  final String packageName;

  /// The app's folder inside `EXOBACKUPS` (GitHub and Drive).
  final String cloudFolder;

  /// The one file kept in [cloudFolder] on GitHub, its history the commits.
  final String cloudFile;

  /// The name a backup pulled from another phone is saved under in the
  /// app's own folder — never one of the app's own names, so it's never
  /// mistaken for this phone's newest backup and pushed back up.
  final String pulledFile;

  /// Whether a pulled backup is also saved into the app's folder, for an
  /// app that can "Import from file" (XPENC). PLANR and FITNS take it only
  /// from Connector's inbox (`PlanrProvider`, `FitnsProvider`).
  final bool pullsIntoFolder;
  final String localFolderHint;
  final String makeBackupHint;
  final String folderSetupHint;

  /// `XPENC BACKUP/xpenc_backup.json` in the `EXOBACKUPS` repo.
  String get repoPath => '$cloudFolder/$cloudFile';

  /// The app's own backup names: `DDMMYYXPENCEBACKUP.json`,
  /// `DDMMYYPLANRBACKUP.json`, `DDMMYYFITNSBACKUP.json`, plus MediaStore's
  /// rare "(1)" suffix.
  RegExp get localBackupName => switch (this) {
    SyncApp.xpenc => RegExp(r'^\d{6}XPENCEBACKUP(\s?\(\d+\))?\.json$'),
    SyncApp.planr => RegExp(r'^\d{6}PLANRBACKUP(\s?\(\d+\))?\.json$'),
    SyncApp.fitns => RegExp(r'^\d{6}FITNSBACKUP(\s?\(\d+\))?\.json$'),
  };

  static SyncApp? fromId(String? id) {
    for (final a in values) {
      if (a.id == id) return a;
    }
    return null;
  }
}
