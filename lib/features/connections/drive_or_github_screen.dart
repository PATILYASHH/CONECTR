import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/apps/sync_app.dart';
import '../../core/providers.dart';
import '../../core/widgets/app_page.dart';
import '../destinations/choose_destination_screen.dart';
import 'remove_app.dart';

/// Apps the user adds can't go to ExoCloud: it's kept by ExoSynk Labs, for
/// its own apps. Says so, and leads to the ones they can go to. [app]: the
/// one already added, if there is one.
class DriveOrGithubScreen extends ConsumerWidget {
  const DriveOrGithubScreen({super.key, this.app});

  final SyncApp? app;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = this.app;
    final where = ref.watch(googleAvailableProvider)
        ? 'Google Drive or GitHub'
        : 'GitHub';
    return StepPage(
      title: app == null ? 'Add an app' : 'Connect ${app.name}',
      picture: const Icon(Icons.cloud_off_outlined, size: 56),
      heading: 'Choose $where',
      text:
          'ExoCloud only keeps backups of ${SyncApp.valuesInWords}. To back '
          'up ${app?.name ?? 'other apps'} too, switch to $where. All your '
          'apps back up there from then on.',
      children: [
        FilledButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const ChooseDestinationScreen(changing: true),
            ),
          ),
          child: const Text('Change backup storage'),
        ),
        if (app != null) ...[
          const SizedBox(height: 8),
          RemoveAppButton(app: app),
        ],
      ],
    );
  }
}
