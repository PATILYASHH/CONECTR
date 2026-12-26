import 'dart:ui';

import 'package:workmanager/workmanager.dart';

import '../ai/ai_files.dart';
import '../ai/ai_sync.dart';
import '../apps/sync_app.dart';
import '../backup/auto_sync_settings.dart';
import '../backup/backup_folder_service.dart';
import '../backup/backup_stores.dart';
import '../backup/backup_sync_service.dart';
import '../backup/sync_failure.dart';
import '../backup/sync_lock.dart';
import '../backup/sync_rules.dart';
import '../backup/sync_state.dart';
import '../device/device_identity.dart';
import '../notifications/app_notifications.dart';
import '../shared/shared_sync.dart';
import '../storage/secure_store.dart';
import '../xpenc/xpenc_inbox.dart';

const _taskName = 'connector-auto-sync';

/// Friends' shared entries: every 15 minutes while there are friends, and
/// once right away whenever XPENC queues something (`XpencProvider.kt`
/// enqueues this name — keep them the same).
const sharedSyncTask = 'connector-shared-sync';
const _sharedPeriodicTask = 'connector-shared-periodic';

/// CONECTR for AI: right away whenever an app hands over a snapshot or an
/// answer (`AiHandoff.kt` enqueues this name — keep them the same),
/// and every 15 minutes while an app shares, for new suggestions.
const aiSyncTask = 'connector-ai-sync';
const _aiPeriodicTask = 'connector-ai-periodic';

/// Entry point of the background isolate WorkManager starts. No Riverpod,
/// no Supabase client — just the store, the backup destination, the folder,
/// and Supabase's
/// REST API with a token from `SessionTokens`.
@pragma('vm:entry-point')
void autoSyncDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    DartPluginRegistrant.ensureInitialized();
    if (task == sharedSyncTask || task == _sharedPeriodicTask) {
      await SharedSync(announce: AppNotifications.sharedEntry).run();
      return true;
    }
    if (task == aiSyncTask || task == _aiPeriodicTask) {
      await AiSync(
        announce: AppNotifications.aiSuggestion,
        withdraw: AppNotifications.aiSuggestionGone,
      ).run();
      return true;
    }
    final store = SecureStore();
    final destination = await cachedDestination(store);
    // One app after another, each under the sync lock; an app that isn't
    // set up on this phone returns straight away.
    for (final app in SyncApp.values) {
      await AutoSyncRunner(
        BackupSyncService(
          backups: backupStoreFor(destination, store, app: app),
          folder: BackupFolderService(),
          store: store,
          device: DeviceIdentity(store),
          inbox: inboxFor(app),
          app: app,
        ),
        store,
      ).run(fromApp: false);
    }
    // Always "success": a failed run is recorded and retried on schedule,
    // not by WorkManager's own backoff.
    return true;
  });
}

/// One auto-sync pass: upload if due, then check for a newer backup if
/// due. Runs from the background job, and from the app each time it opens.
class AutoSyncRunner {
  AutoSyncRunner(this._service, this._store);

  final BackupSyncService _service;
  final SecureStore _store;

  /// Skipped if another sync is already running — it's doing the same
  /// work. The app waits a little first, so its dashboard shows the result.
  Future<void> run({required bool fromApp}) async {
    try {
      await SyncLock.run(
        () => _run(fromApp: fromApp),
        wait: fromApp ? const Duration(seconds: 30) : Duration.zero,
      );
    } on SyncBusyException {
      return;
    }
  }

  Future<void> _run({required bool fromApp}) async {
    final SyncState state;
    final AutoSyncSettings settings;
    try {
      if (!await _service.isSetUp()) return;
      // XPENC may have taken the pulled backup in since the last round.
      await _service.applyXpencImport();
      settings = await _store.getAutoSyncSettings();
      state = await _store.getSyncState(app: _service.app);
    } on SecureStoreException {
      // The keystore, for a moment. Nothing to report; next run retries.
      return;
    }
    final now = DateTime.now().toUtc();

    try {
      if (isAutoBackupDue(
        settings.autoBackup,
        state.lastAutoBackupRunAt,
        now,
      )) {
        await _service.upload();
        await _store.updateSyncState(
          (s) => s.lastAutoBackupRunAt = now,
          app: _service.app,
        );
      }
      if (settings.autoPull &&
          (fromApp || isPullCheckDue(state.lastPullCheckAt, now))) {
        final result = await _service.pull();
        await _store.updateSyncState(
          (s) => s.lastPullCheckAt = now,
          app: _service.app,
        );
        // In the app, the dashboard's own card says it; a notification on
        // top would be noise.
        if (result is Pulled && !fromApp) {
          await AppNotifications.newBackup(result.remote, app: _service.app);
        }
      }
    } catch (e) {
      final failure = SyncFailure.from(e);
      if (failure.transient) return;
      final previous = state.problem;
      await _store.updateSyncState((s) {
        s.problem = failure.message;
        s.problemNeedsReconnect = failure.needsReconnect;
      }, app: _service.app);
      // Once per distinct problem, not on every 15-minute retry.
      if (!fromApp && previous != failure.message) {
        await AppNotifications.backupPaused(failure.message, app: _service.app);
      }
    }
  }
}

class AutoSyncScheduler {
  /// Once, in `main`, before anything is scheduled.
  static Future<void> initialize() =>
      Workmanager().initialize(autoSyncDispatcher);

  /// Idempotent — called whenever settings or backup setup change.
  static Future<void> apply(
    AutoSyncSettings settings, {
    required bool backupReady,
  }) async {
    if (!backupReady || !settings.anyOn) return cancel();
    await Workmanager().registerPeriodicTask(
      _taskName,
      _taskName,
      // "After every XPENC backup" checks the folder often; that check is
      // local-only unless XPENC actually wrote something new.
      frequency: settings.autoBackup == AutoBackup.afterXpencBackup
          ? const Duration(minutes: 15)
          : const Duration(hours: 1),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
  }

  static Future<void> cancel() => Workmanager().cancelByUniqueName(_taskName);
}

/// Keeps the shared-entries job in step with the account: on while signed
/// in with at least one friend, off otherwise.
class SharedSyncScheduler {
  static Future<void> apply({required bool active}) async {
    if (!active) return cancel();
    await Workmanager().registerPeriodicTask(
      _sharedPeriodicTask,
      _sharedPeriodicTask,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
  }

  static Future<void> cancel() async {
    await Workmanager().cancelByUniqueName(_sharedPeriodicTask);
    await Workmanager().cancelByUniqueName(sharedSyncTask);
  }
}

/// Keeps the AI job in step: on while an app shares with AI apps (or just
/// stopped, so the server's copy still goes), off otherwise.
class AiSyncScheduler {
  /// From the app: one round now, then the periodic job if it's needed.
  static Future<void> start({AiFiles? files}) async {
    final f = files ?? AiFiles();
    var active = false;
    for (final app in AiApp.values) {
      if (await f.inUse(app)) active = true;
    }
    if (!active) {
      await Workmanager().cancelByUniqueName(_aiPeriodicTask);
      return;
    }
    await Workmanager().registerPeriodicTask(
      _aiPeriodicTask,
      _aiPeriodicTask,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
    await AiSync(
      files: f,
      announce: AppNotifications.aiSuggestion,
      withdraw: AppNotifications.aiSuggestionGone,
    ).run(wait: const Duration(seconds: 10));
  }
}
