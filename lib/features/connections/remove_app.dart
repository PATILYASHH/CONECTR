import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/apps/sync_app.dart';
import '../../core/backup/sync_failure.dart';
import '../../core/providers.dart';

/// Asks, then forgets an app the user added, and goes back to the tabs.
Future<void> removeAddedApp(
  BuildContext context,
  WidgetRef ref,
  SyncApp app,
) async {
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Remove ${app.name}?'),
      content: Text(
        'Connector stops backing it up from this phone. ${app.name} itself '
        'and the backups already made stay where they are. Add it again by '
        'the same name to carry on from them.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  try {
    await ref.read(addedAppsProvider.notifier).remove(app);
    navigator.popUntil((r) => r.isFirst);
  } catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(SyncFailure.from(e).message)));
  }
}

/// Under the buttons of a setup step.
class RemoveAppButton extends ConsumerWidget {
  const RemoveAppButton({super.key, required this.app});

  final SyncApp app;

  @override
  Widget build(BuildContext context, WidgetRef ref) => TextButton(
    onPressed: () => removeAddedApp(context, ref, app),
    child: Text('Remove ${app.name}'),
  );
}

/// At the end of the app's page.
class RemoveAppTile extends ConsumerWidget {
  const RemoveAppTile({super.key, required this.app});

  final SyncApp app;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final red = Theme.of(context).colorScheme.error;
    return ListTile(
      leading: Icon(Icons.link_off, color: red),
      title: Text('Remove from Connector', style: TextStyle(color: red)),
      onTap: () => removeAddedApp(context, ref, app),
    );
  }
}
