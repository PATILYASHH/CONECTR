import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/ai_files.dart';
import '../../core/apps/app_catalog.dart';
import '../../core/format/when.dart';
import '../../core/providers.dart';

/// An app that can share with AI apps, and where its switch is.
typedef AiSource = ({AiApp ai, LinkedApp app, String where});

final aiSources = <AiSource>[
  (
    ai: AiApp.xpenc,
    app: AppCatalog.xpenc,
    where: 'Settings → CONECTR → Share with AI through CONECTR',
  ),
  (
    ai: AiApp.planr,
    app: AppCatalog.planr,
    where: 'Settings → Connected apps → Share with AI through CONECTR',
  ),
  (
    ai: AiApp.fitns,
    app: AppCatalog.fitns,
    where: 'Settings → CONECTR → AI suggestions',
  ),
  (
    ai: AiApp.exomaps,
    app: AppCatalog.exomaps,
    where: 'Settings → CONECTR → Share with AI apps',
  ),
];

/// What the hand-over files say about one app. The times are when the app
/// built its data (ms, 0 for none): the last it handed to Connector, and the
/// last that reached the server, which is what AI apps read.
typedef AiAppState = ({bool inUse, bool off, int handedAt, int uploadedAt});

Future<Map<AiApp, AiAppState>> readAiAppStates(AiFiles files) async => {
  for (final app in AiApp.values)
    app: (
      inUse: await files.inUse(app),
      off: await files.sharingOff(app),
      handedAt: (await files.snapshot(app))?.updatedAt ?? 0,
      uploadedAt: await files.uploadedAt(app),
    ),
};

/// Re-read when Connector comes back to the foreground (see `HomeShell`):
/// that's when an app was just opened, or its switch flipped.
final aiAppStatesProvider = FutureProvider.autoDispose<Map<AiApp, AiAppState>>(
  (ref) => readAiAppStates(AiFiles()),
);

/// How the last sync for AI ended: the AI apps page's or the background's.
final aiLastSyncProvider =
    FutureProvider.autoDispose<({String result, int at})?>(
      (ref) => AiFiles().lastSync(),
    );

/// Each app that can share with AI apps, and how that's going.
final aiSharesProvider = Provider.autoDispose<List<(AiSource, AiShare)>>((ref) {
  final states = ref.watch(aiAppStatesProvider).value;
  return [
    for (final source in aiSources)
      (
        source,
        AiShare.of(
          source,
          states?[source.ai],
          installed: ref
              .watch(packageInstalledProvider(source.app.packageName))
              .value,
        ),
      ),
  ];
});

enum AiShareKind {
  loading,

  /// Sent less than a day ago.
  fresh,

  /// Sent a day ago or more. Opening the app has it hand over new data.
  old,

  /// Handed to Connector, but not on the server yet.
  waiting,
  off,

  /// The app isn't on this phone.
  notHere,
}

/// What AI apps can read of one app, and how old that is.
class AiShare {
  const AiShare(this.kind, this.text, {this.hint, this.shared = false});

  final AiShareKind kind;
  final String text;

  /// What to do about it, or what happens next.
  final String? hint;

  /// AI apps can read something of this app now.
  final bool shared;

  factory AiShare.of(
    AiSource source,
    AiAppState? state, {
    required bool? installed,
    DateTime? now,
  }) {
    if (state == null || installed == null) {
      return const AiShare(AiShareKind.loading, '');
    }
    final current = now ?? DateTime.now();
    final sentAt = state.uploadedAt == 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(state.uploadedAt);
    final sent = sentAt == null ? null : formatAgo(sentAt, now: current);
    final where = 'In ${source.app.name}: ${source.where}';

    if (state.off) {
      return AiShare(
        AiShareKind.off,
        'Sharing is off',
        hint: sent == null
            ? where
            : 'The next sync deletes what AI apps could read',
        shared: sent != null,
      );
    }
    if (!installed) {
      return AiShare(
        AiShareKind.notHere,
        'Not on this phone',
        hint: sent == null ? null : 'AI apps still read what it sent $sent',
        shared: sent != null,
      );
    }
    if (!state.inUse) {
      return AiShare(AiShareKind.off, 'Not shared', hint: where);
    }
    if (sentAt == null ||
        (state.handedAt != 0 && state.handedAt != state.uploadedAt)) {
      return AiShare(
        AiShareKind.waiting,
        sent == null ? 'Waiting to send' : 'New data waiting to send',
        hint: 'Goes out with the next sync',
        shared: sent != null,
      );
    }
    if (current.difference(sentAt) >= const Duration(days: 1)) {
      return AiShare(
        AiShareKind.old,
        'Sent $sent',
        hint: 'Open it to send new data',
        shared: true,
      );
    }
    return AiShare(AiShareKind.fresh, 'Sent $sent', shared: true);
  }
}

/// "4 apps shared, 2 need opening", or null while nothing is shared.
String? aiSharesLine(Iterable<AiShare> shares) {
  final shared = shares.where((s) => s.shared).length;
  if (shared == 0) return null;
  final old = shares.where((s) => s.kind == AiShareKind.old).length;
  return [
    shared == 1 ? '1 app shared' : '$shared apps shared',
    if (old > 0) old == 1 ? '1 needs opening' : '$old need opening',
  ].join(', ');
}
