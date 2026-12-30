import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/apps/app_catalog.dart';
import '../../core/apps/app_flows.dart';
import '../../core/providers.dart';
import '../../core/widgets/app_icon.dart';
import '../../core/widgets/app_page.dart';
import 'connections_screen.dart';
import 'xpenc_status.dart';

/// One app on the Dashboard or the Connections tab: its icon, how it's
/// doing, and the next thing to do about it. Tapping it opens its page.
class AppRow extends ConsumerWidget {
  const AppRow({super.key, required this.app});

  final LinkedApp app;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installed = ref
        .watch(packageInstalledProvider(app.packageName))
        .value;
    final syncApp = app.syncApp;
    void open() => openLinkedApp(Navigator.of(context), app);

    final StatusTone tone;
    final String line;
    var canConnect = false;
    if (syncApp != null) {
      final status = ref.watch(appStatusProvider(syncApp));
      final missing =
          installed == false && !status.connected && !syncApp.isAdded;
      tone = status.tone;
      line = missing ? 'Not on this phone' : status.line;
      canConnect = !status.connected && !missing;
    } else {
      final flows = ref.watch(appFlowsProvider).value ?? const AppFlows();
      final on = installed == true && passesOn(app, flows).any((f) => f.on);
      tone = on ? StatusTone.ok : StatusTone.off;
      line = switch (installed) {
        null => '',
        false =>
          app.download == null ? 'Not released yet' : 'Not on this phone',
        true => passingOnLine(app, flows),
      };
    }

    final download = app.download;
    final (String, VoidCallback)? action = canConnect
        ? ('Connect', open)
        : installed == false && tone == StatusTone.off && download != null
        ? ('Get', () => openLink(download))
        : null;

    return AppLine(
      app: app,
      tone: tone,
      line: line,
      action: action,
      onTap: open,
    );
  }
}

/// An app's icon and name, how it's doing, and one button: beside them, or
/// under them when the text is large.
class AppLine extends StatelessWidget {
  const AppLine({
    super.key,
    required this.app,
    required this.tone,
    required this.line,
    this.icon,
    this.hint,
    this.action,
    this.onTap,
  });

  final LinkedApp app;
  final StatusTone tone;
  final String line;

  /// In front of [line], instead of the linked rings.
  final IconData? icon;

  /// A second, quieter line: what to do about the first.
  final String? hint;
  final (String, VoidCallback)? action;

  /// Opens the app's page. Without one the row has no arrow.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final large = hasLargeText(context);
    final action = this.action;
    final hint = this.hint;
    final button = action == null
        ? null
        : FilledButton(
            style: FilledButton.styleFrom(
              // 48 high to the finger; the theme pads the tap area.
              minimumSize: const Size(64, 40),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              textStyle: theme.textTheme.labelLarge,
            ),
            onPressed: action.$2,
            child: Text(action.$1, semanticsLabel: '${action.$1} ${app.name}'),
          );

    return InkWell(
      onTap: onTap,
      child: Padding(
        // The arrow has air of its own.
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          button != null && !large ? 16 : 12,
          12,
        ),
        child: Row(
          children: [
            AppIcon(app: app),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(app.name, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  StatusLine(tone: tone, text: line, icon: icon),
                  if (hint != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      hint,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (large && button != null) ...[
                    const SizedBox(height: 8),
                    button,
                  ],
                ],
              ),
            ),
            if (button != null && !large) ...[
              const SizedBox(width: 8),
              button,
            ] else if (onTap != null) ...[
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One thing an app passes on through Connector.
typedef AppFlow = ({
  /// The app it goes to; null for AI apps.
  LinkedApp? to,
  String what,
  bool on,

  /// Where the switch is.
  String where,
});

List<AppFlow> passesOn(LinkedApp app, AppFlows flows) => switch (app.id) {
  'exomaps' => [
    (
      to: AppCatalog.fitns,
      what: 'Walks and rides to FITNS',
      on: flows.tripsToFitns,
      where:
          'In ExoMaps: Settings → CONECTR → Share walks and rides with FITNS',
    ),
    (
      to: AppCatalog.planr,
      what: 'Arriving and leaving to PLANR',
      on: flows.placesToPlanr,
      where:
          'In ExoMaps: Settings → CONECTR → Tell PLANR when I arrive or leave',
    ),
    (
      to: null,
      what: 'Places and alarms to AI apps',
      on: flows.exomapsToAi,
      where: 'In ExoMaps: Settings → CONECTR → Share with AI apps',
    ),
  ],
  'orbtr' => [
    (
      to: AppCatalog.xpenc,
      what: 'Expenses and income to XPENC',
      on: flows.logsToXpenc,
      where:
          'In XPENC: Settings → CONECTR → Share with AI through CONECTR, and '
          'Suggest entries',
    ),
    (
      to: AppCatalog.fitns,
      what: 'Food and water to FITNS',
      on: flows.logsToFitns,
      where: 'In FITNS: Settings → CONECTR → AI suggestions',
    ),
  ],
  _ => const [],
};

/// "Shares with FITNS, PLANR and AI apps".
String passingOnLine(LinkedApp app, AppFlows flows) {
  final to = [
    for (final f in passesOn(app, flows))
      if (f.on) f.to?.name ?? 'AI apps',
  ];
  if (to.isEmpty) return 'Nothing shared yet';
  final names = to.length == 1
      ? to.single
      : '${to.sublist(0, to.length - 1).join(', ')} and ${to.last}';
  return app.id == AppCatalog.orbtr.id
      ? 'Logs to $names'
      : 'Shares with $names';
}

Future<void> openLink(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
