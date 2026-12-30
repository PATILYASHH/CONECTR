import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/apps/sync_app.dart';
import '../../core/backup/backup_destination.dart';
import '../../core/providers.dart';
import '../../core/widgets/app_page.dart';
import 'connections_screen.dart';
import 'drive_or_github_screen.dart';

/// Adds any app that saves its backups as files: its name here, then its
/// folder, like Connector's own apps (see `BackupGate`).
class AddAppScreen extends ConsumerStatefulWidget {
  const AddAppScreen({super.key});

  @override
  ConsumerState<AddAppScreen> createState() => _AddAppScreenState();
}

class _AddAppScreenState extends ConsumerState<AddAppScreen> {
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    String? error;
    try {
      final added = await ref.read(addedAppsProvider.future);
      error = SyncApp.nameError(_name.text, added);
      if (error == null) {
        final app = SyncApp.added(_name.text);
        await ref.read(addedAppsProvider.notifier).add(app);
        navigator.pushReplacement(appConnectionRoute(app)).ignore();
        return;
      }
    } catch (e) {
      error = "Couldn't add it: $e";
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final destination = ref.watch(backupDestinationProvider).value;
    if (destination == BackupDestination.exoCloud) {
      return const DriveOrGithubScreen();
    }
    return AppPage(
      title: const Text('Add an app'),
      children: [
        const PageIntro(
          'For any app that saves its backups as files in a folder. Connector '
          'uploads the newest one, and brings it to your other phones.',
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          autofocus: true,
          enabled: !_busy,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: "The app's name",
            helperText:
                'Use the same name on your other phones. It\'s how they find '
                'its backups.',
            errorText: _error,
          ),
          onSubmitted: (_) => _add(),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _add,
          child: const Text('Continue'),
        ),
      ],
    );
  }
}
