import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../apps/app_catalog.dart';
import '../platform/xpenc_launcher.dart';
import '../providers.dart';

Future<void> openXpenc(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final opened = await XpencLauncher.open().catchError((Object _) => false);
  if (opened) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text("Couldn't open XPENC.")));
}

/// Title-bar shortcut to [app], whose name is already in the title. Hidden
/// when it isn't on this phone.
class OpenAppButton extends ConsumerWidget {
  const OpenAppButton({super.key, required this.app});

  final LinkedApp app;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installed =
        ref.watch(packageInstalledProvider(app.packageName)).value ?? false;
    if (!installed) return const SizedBox.shrink();
    return Tooltip(
      message: 'Open ${app.name}',
      child: TextButton.icon(
        onPressed: () => openApp(context, app),
        icon: const Icon(Icons.open_in_new, size: 18),
        label: const Text('Open'),
      ),
    );
  }
}

Future<void> openApp(BuildContext context, LinkedApp app) async {
  final messenger = ScaffoldMessenger.of(context);
  final package = app.packageName;
  final opened =
      package != null &&
      await AppLauncher.open(package).catchError((Object _) => false);
  if (opened) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text("Couldn't open ${app.name}.")));
}
