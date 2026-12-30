import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/apps/sync_app.dart';
import '../../core/providers.dart';
import '../sync/backup_controller.dart';

/// Opens Android's folder picker and keeps what the user picks as [app]'s
/// backup folder. Nothing changes when they pick none.
///
/// Returns why the folder can't be used, or null. For an app the user added
/// any file in it counts as its backup, so it can't share the folder with
/// another app.
Future<String?> chooseBackupFolder(WidgetRef ref, SyncApp app) async {
  final uri = await ref.read(backupFolderServiceProvider).pickBackupFolder();
  if (uri == null) return null;
  final store = ref.read(secureStoreProvider);
  for (final other in await store.getApps()) {
    if (other == app || !(app.isAdded || other.isAdded)) continue;
    if (await store.getBackupFolderUri(app: other) == uri) {
      return '${other.name} already uses that folder. Pick the one only '
          '${app.name} saves to.';
    }
  }
  await store.setBackupFolderUri(uri, app: app);
  // A lost-folder problem is what choosing it again fixes; anything else
  // will simply be recorded again on the next run.
  await store.updateSyncState((s) => s.clearProblem(), app: app);
  ref
    ..invalidate(backupFolderUriProvider(app))
    // One left from before the app was removed and added again would show
    // the old state; a new one looks at the new folder.
    ..invalidate(backupControllerProvider(app));
  return null;
}
