import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/apps/app_catalog.dart';
import '../../core/apps/sync_app.dart';
import '../../core/providers.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_page.dart';
import '../../core/widgets/open_xpenc_button.dart';

class FolderSetupScreen extends ConsumerStatefulWidget {
  const FolderSetupScreen({super.key, this.app = SyncApp.xpenc});

  final SyncApp app;

  @override
  ConsumerState<FolderSetupScreen> createState() => _FolderSetupScreenState();
}

class _FolderSetupScreenState extends ConsumerState<FolderSetupScreen> {
  bool _picking = false;
  String? _error;

  Future<void> _pickFolder() async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final folder = ref.read(backupFolderServiceProvider);
      final uri = await folder.pickBackupFolder();
      if (uri == null) return; // user cancelled
      await ref
          .read(secureStoreProvider)
          .setBackupFolderUri(uri, app: widget.app);
      ref.invalidate(backupFolderUriProvider(widget.app));
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final linked = AppCatalog.all.firstWhere((a) => a.syncApp == app);
    final installed = ref.watch(appInstalledProvider(app)).value ?? false;
    return StepPage(
      title: 'Connect ${app.name}',
      picture: AppIcon(app: linked, size: 72),
      heading: 'Choose its backup folder',
      text: app.folderSetupHint,
      error: _error,
      children: [
        FilledButton.icon(
          onPressed: _picking ? null : _pickFolder,
          icon: const Icon(Icons.folder_open),
          label: Text(_picking ? 'Opening…' : 'Choose the folder'),
        ),
        // The folder only exists after a first backup in the app.
        if (installed) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => openApp(context, linked),
            icon: const Icon(Icons.open_in_new),
            label: Text('Open ${app.name}'),
          ),
        ],
      ],
    );
  }
}
