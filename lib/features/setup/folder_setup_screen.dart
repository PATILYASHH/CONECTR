import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/apps/sync_app.dart';
import '../../core/providers.dart';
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
    return Scaffold(
      appBar: AppBar(
        title: Text('Connect to ${widget.app.name}'),
        // The folder only exists after a first backup in the app.
        actions: [OpenAppButton(app: widget.app)],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.folder_open, size: 64),
            const SizedBox(height: 16),
            Text(
              'One-time setup',
              style: Theme.of(context).textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(widget.app.folderSetupHint, textAlign: TextAlign.center),
            const SizedBox(height: 32),
            FilledButton.icon(
              onPressed: _picking ? null : _pickFolder,
              icon: const Icon(Icons.folder),
              label: Text(_picking ? 'Opening…' : 'Choose the folder'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(
                _error!,
                style: const TextStyle(color: Colors.red),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
