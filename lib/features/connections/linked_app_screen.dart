import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/apps/app_catalog.dart';
import '../../core/apps/app_flows.dart';
import '../../core/providers.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_page.dart';
import '../../core/widgets/open_xpenc_button.dart';
import '../../core/widgets/section.dart';
import 'app_row.dart';
import 'xpenc_status.dart';

/// The page of an app that passes things to the others through Connector
/// (ExoMaps, ORBTR): what it passes, whether that's on, and where the
/// switch is. The switches live in the apps; Connector can't flip them.
class LinkedAppScreen extends ConsumerWidget {
  const LinkedAppScreen({super.key, required this.app});

  final LinkedApp app;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flows = ref.watch(appFlowsProvider).value ?? const AppFlows();
    final installed =
        ref.watch(packageInstalledProvider(app.packageName)).value ?? false;
    final download = app.download;

    return AppPage(
      title: AppTitle(app: app),
      actions: [OpenAppButton(app: app)],
      children: [
        PageIntro(switch (app.id) {
          'exomaps' =>
            'ExoMaps keeps your maps, places and trips on your phone. '
                'Connector hands what you choose to your other apps, on this '
                'phone.',
          _ =>
            'Tap an NFC tag and ORBTR logs it. Connector takes the log to '
                'XPENC or FITNS, and it\'s added when you accept it there.',
        }),
        if (!installed) ...[
          const SizedBox(height: 12),
          if (download != null)
            FilledButton.icon(
              onPressed: () => openLink(download),
              icon: const Icon(Icons.download),
              label: Text('Get ${app.name}'),
            )
          else
            Text(
              '${app.name} isn\'t released yet.',
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
        ],
        Section(
          title: 'What it passes on',
          children: [
            for (final f in passesOn(app, flows))
              _FlowTile(flow: f, on: f.on && installed),
          ],
        ),
        if (app.id == AppCatalog.exomaps.id)
          const Section(
            title: 'Backup',
            children: [
              ListTile(
                leading: _Glyph(Icons.cloud_outlined),
                title: Text('ExoMaps backs itself up'),
                subtitle: Text(
                  'Encrypted, to ExoCloud. In ExoMaps: You → My cloud data',
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// An app's name with its icon, for a title bar.
class AppTitle extends StatelessWidget {
  const AppTitle({super.key, required this.app});

  final LinkedApp app;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      AppIcon(app: app, size: 32),
      const SizedBox(width: 12),
      Flexible(child: Text(app.name, overflow: TextOverflow.ellipsis)),
    ],
  );
}

class _FlowTile extends StatelessWidget {
  const _FlowTile({required this.flow, required this.on});

  final AppFlow flow;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final to = flow.to;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (to == null)
            const _Glyph(Icons.auto_awesome_outlined)
          else
            AppIcon(app: to, size: 36),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(flow.what, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                StatusLine(
                  tone: on ? StatusTone.ok : StatusTone.off,
                  text: on ? 'On' : 'Off',
                ),
                const SizedBox(height: 4),
                Text(
                  flow.where,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A plain icon as big as an [AppIcon] beside it.
class _Glyph extends StatelessWidget {
  const _Glyph(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) =>
      SizedBox.square(dimension: 36, child: Icon(icon));
}
