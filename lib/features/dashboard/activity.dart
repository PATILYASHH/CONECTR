import '../../core/apps/app_catalog.dart';
import '../../core/format/when.dart';
import '../connections/xpenc_status.dart';

typedef AppAndStatus = ({LinkedApp app, XpencStatus status});

enum ActivityKind {
  /// Backups have stopped until the user does something.
  problem,

  /// Someone or something waits on the user.
  waiting,

  /// Working, or all well.
  quiet,

  /// No app is connected.
  empty,
}

/// The Dashboard's one line about everything: what matters most right now,
/// and how many other things wait behind it.
class Activity {
  const Activity(this.kind, this.text, {this.when, this.app, this.more = 0});

  final ActivityKind kind;
  final String text;

  /// Said quietly after [text]: when the newest backup was made.
  final String? when;

  /// Whose page to open; null for friend requests, or nothing to open.
  final LinkedApp? app;

  /// Other things that need the user.
  final int more;

  /// Trouble first, then people, then apps waiting on the user; only when
  /// none of those, how things are going.
  factory Activity.of(
    List<AppAndStatus> apps, {
    required int requests,
    DateTime? now,
  }) {
    Iterable<AppAndStatus> having(StatusTone tone) =>
        apps.where((a) => a.status.tone == tone);

    final needsYou = [
      for (final a in having(StatusTone.problem))
        (ActivityKind.problem, _say(a), a.app),
      if (requests > 0)
        (
          ActivityKind.waiting,
          requests == 1 ? '1 friend request' : '$requests friend requests',
          null,
        ),
      for (final a in having(StatusTone.attention))
        (ActivityKind.waiting, _say(a), a.app),
    ];
    if (needsYou.isNotEmpty) {
      final (kind, text, app) = needsYou.first;
      return Activity(kind, text, app: app, more: needsYou.length - 1);
    }

    final busy = having(StatusTone.busy).firstOrNull;
    if (busy != null) return Activity(ActivityKind.quiet, busy.status.title);

    DateTime? newest;
    for (final a in apps) {
      final last = a.status.lastBackup;
      if (last != null && (newest == null || last.isAfter(newest))) {
        newest = last;
      }
    }
    if (!apps.any((a) => a.status.connected)) {
      return const Activity(ActivityKind.empty, 'No app connected yet');
    }
    return Activity(
      ActivityKind.quiet,
      'All backed up',
      when: newest == null ? null : formatWhenInline(newest, now: now),
    );
  }

  /// "XPENC: backup paused".
  static String _say(AppAndStatus a) {
    final title = a.status.title;
    return '${a.app.name}: ${title[0].toLowerCase()}${title.substring(1)}';
  }
}
