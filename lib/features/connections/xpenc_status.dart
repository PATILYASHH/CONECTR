import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/apps/sync_app.dart';
import '../../core/backup/backup_destination.dart';
import '../../core/format/when.dart';
import '../../core/providers.dart';
import '../../core/widgets/link_mark.dart';
import '../sync/backup_controller.dart';

enum StatusTone { ok, busy, attention, problem, off }

/// An app's connection in short, for the Dashboard and Connections tabs.
/// The full story is on the app's page (`BackupScreen`).
class XpencStatus {
  const XpencStatus({
    required this.tone,
    required this.icon,
    required this.title,
    required this.detail,
    this.lastBackup,
  });

  final StatusTone tone;
  final IconData icon;
  final String title;
  final String detail;

  /// The newest backup on GitHub, when there is one.
  final DateTime? lastBackup;

  /// GitHub and XPENC's folder are both set up.
  bool get connected => tone != StatusTone.off;

  /// For a row that has one line for it: "Backed up 5 min ago" when all is
  /// well, or what's up.
  String get line {
    final last = lastBackup;
    return tone == StatusTone.ok && last != null
        ? 'Backed up ${formatWhenInline(last)}'
        : title;
  }
}

/// Watching this while backup is set up keeps [backupControllerProvider]
/// alive — which runs the "check on open" sync. The Dashboard watches it
/// from launch, so that check runs whichever tab is showing.
final appStatusProvider = Provider.family<XpencStatus, SyncApp>((ref, app) {
  final destination = ref.watch(backupDestinationProvider);
  final connected = ref.watch(backupConnectedProvider);
  final folder = ref.watch(backupFolderUriProvider(app));

  bool loading(AsyncValue<Object?> v) => v.isLoading && !v.hasValue;
  if (loading(destination) ||
      loading(connected) ||
      (connected.value == true && loading(folder))) {
    return const XpencStatus(
      tone: StatusTone.busy,
      icon: Icons.hourglass_empty,
      title: 'Loading…',
      detail: '',
    );
  }
  // A failed read counts as not set up; the XPENC page shows the error.
  final where = destination.value;
  if (where == null) {
    return XpencStatus(
      tone: StatusTone.off,
      icon: Icons.link_off,
      title: 'Not connected',
      detail: 'Choose where to back up ${app.name}',
    );
  }
  if (!app.worksWith(where)) {
    return XpencStatus(
      tone: StatusTone.off,
      icon: Icons.cloud_off_outlined,
      title: "${where.label} can't keep it",
      detail: 'Choose Google Drive or GitHub to back up ${app.name}',
    );
  }
  if (connected.value != true) {
    return XpencStatus(
      tone: StatusTone.off,
      icon: Icons.link_off,
      title: 'Not connected',
      detail: where == BackupDestination.exoCloud
          ? 'Unlock ExoCloud on this phone to back up'
          : 'Connect ${where.label} to back up ${app.name}',
    );
  }
  if (folder.value == null) {
    return XpencStatus(
      tone: StatusTone.off,
      icon: Icons.folder_off_outlined,
      title: 'Almost connected',
      detail: "Pick ${app.name}'s backup folder to finish",
    );
  }

  final view = ref.watch(backupControllerProvider(app));
  final sync = view.sync;
  final remote = sync.remote;
  final last = remote?.backupModifiedAt;
  final lastLine = last == null
      ? null
      : '${where.label} · last backup ${formatWhen(last)}';

  XpencStatus make(StatusTone tone, IconData icon, String title, String d) =>
      XpencStatus(
        tone: tone,
        icon: icon,
        title: title,
        detail: d,
        lastBackup: last,
      );

  if (view.busy != null) {
    return make(StatusTone.busy, Icons.sync, 'Syncing…', lastLine ?? '');
  }
  if (sync.problem != null) {
    return make(
      StatusTone.problem,
      Icons.error_outline,
      'Backup paused',
      sync.problem!,
    );
  }
  if (sync.pendingImport != null) {
    return make(
      StatusTone.attention,
      Icons.download_done,
      'Ready to import',
      'Open ${app.name} to take in the newest backup',
    );
  }
  if (view.waitingForImport) {
    return make(
      StatusTone.attention,
      Icons.pause_circle_outline,
      'Waiting for import',
      'A newer backup from ${remote?.deviceName ?? 'another phone'} is in '
          '${where.label}',
    );
  }
  if (view.uploadPending) {
    return make(
      StatusTone.attention,
      Icons.cloud_upload_outlined,
      'New backup to upload',
      lastLine ?? "${app.name} made a backup ${where.label} doesn't have yet",
    );
  }
  if (remote == null) {
    return make(
      StatusTone.attention,
      Icons.cloud_off_outlined,
      'Not backed up yet',
      'Make a backup in ${app.name}, then upload it',
    );
  }
  return make(
    StatusTone.ok,
    Icons.check_circle_outline,
    'Up to date',
    lastLine!,
  );
});

/// How an app's connection stands: Connector's rings, linked or apart, and
/// the words for it. Monochrome, so only trouble gets a colour.
class StatusLine extends StatelessWidget {
  const StatusLine({
    super.key,
    required this.tone,
    required this.text,
    this.icon,
  });

  final StatusTone tone;
  final String text;

  /// Instead of the linked rings, where it isn't about being connected.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = switch (tone) {
      StatusTone.problem => scheme.error,
      StatusTone.attention => scheme.onSurface,
      _ => scheme.onSurfaceVariant,
    };
    final style = theme.textTheme.bodyMedium?.copyWith(
      color: color,
      fontWeight: switch (tone) {
        StatusTone.problem || StatusTone.attention => FontWeight.w600,
        _ => null,
      },
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // As tall as a line of the text, to sit in the middle of the first.
        SizedBox(
          height:
              MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 14) *
              (style?.height ?? 1.4),
          child: Center(
            child: icon == null
                ? LinkMark(
                    linked: tone != StatusTone.off,
                    color: tone == StatusTone.ok ? scheme.onSurface : color,
                  )
                : Icon(icon, size: 18, color: color),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: style)),
      ],
    );
  }
}
