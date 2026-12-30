import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../backup/sync_lock.dart';
import '../shared/session_tokens.dart';
import '../shared/shared_api.dart';
import 'ai_api.dart';
import 'ai_files.dart';

/// A new suggestion worth a notification.
typedef AnnounceSuggestion =
    Future<void> Function(AiApp app, String id, String summary);

/// An announced suggestion that waits no more: its notification can go.
typedef WithdrawSuggestion = Future<void> Function(String id);

enum AiSyncOutcome { synced, unavailable, signedOut, busy, idle, failed }

/// One round of CONECTR for AI, for each app that shares (or stopped):
///
/// 1. the app stopped sharing → delete the server's snapshot;
/// 2. a newer snapshot than the server's → upload it;
/// 3. send the user's answers to suggestions;
/// 4. read the suggestions still waiting into `requests.json` (the provider
///    tells the app), and announce new ones, except those the app may do
///    without asking: it does them, and says so itself. The notification of
///    one that waits no more goes.
///
/// The same in the app and the background job. Answers the server refuses
/// for good (already answered, cancelled by the AI app) are dropped.
class AiSync {
  AiSync({
    AiApi? api,
    AiFiles? files,
    Future<TokenResult> Function()? tokens,
    this.announce,
    this.withdraw,
    DateTime Function()? now,
  }) : _api = api ?? AiApi(),
       _files = files ?? AiFiles(),
       _tokens = tokens ?? SessionTokens.get,
       _now = now ?? DateTime.now;

  final AiApi _api;
  final AiFiles _files;
  final Future<TokenResult> Function() _tokens;
  final AnnounceSuggestion? announce;
  final WithdrawSuggestion? withdraw;
  final DateTime Function() _now;

  /// Why the last [run] ended as it did, in words, when there's more to say
  /// than its outcome: the server's refusal, the exception. Null otherwise.
  String? detail;

  Future<AiSyncOutcome> run({Duration wait = Duration.zero}) async {
    detail = null;
    AiSyncOutcome outcome;
    try {
      outcome = await SyncLock.run(_run, lock: SyncLock.aiName, wait: wait);
    } on SyncBusyException {
      return AiSyncOutcome.busy;
    } catch (e) {
      // Anything unexpected ends the round with a reason, not silently: a
      // round that throws never gets to tell the apps what waits.
      detail = '$e';
      outcome = AiSyncOutcome.failed;
    }
    if (outcome != AiSyncOutcome.idle) await _record(outcome);
    return outcome;
  }

  /// What the AI apps screen shows as the last sync.
  static String describe(AiSyncOutcome outcome, String? detail) {
    final what = switch (outcome) {
      AiSyncOutcome.synced => 'Synced',
      AiSyncOutcome.idle =>
        'Nothing to sync yet: turn on sharing in one of your apps first',
      AiSyncOutcome.signedOut => 'Signed out of CONECTR',
      AiSyncOutcome.busy => 'Already syncing',
      AiSyncOutcome.unavailable => "Couldn't reach CONECTR's server",
      AiSyncOutcome.failed => 'Sync failed',
    };
    return detail == null ? what : '$what: $detail';
  }

  Future<void> _record(AiSyncOutcome outcome) async {
    try {
      await _files.setLastSync(describe(outcome, detail), _now());
    } catch (_) {
      // Only a record; the sync itself is done.
    }
  }

  Future<AiSyncOutcome> _run() async {
    final apps = [
      for (final app in AiApp.values)
        if (await _files.inUse(app)) app,
    ];
    // An NFCC tap for an app that stopped sharing can't reach it any more.
    final taps = <NfccTap>[];
    for (final tap in await _files.nfccOutbox()) {
      if (apps.contains(tap.app)) {
        taps.add(tap);
      } else {
        await _files.done(tap.file);
      }
    }
    if (apps.isEmpty) return AiSyncOutcome.idle;

    final first = await _tokens();
    if (first is SignedOut) {
      for (final app in apps) {
        await _files.writeRequests(app, signedIn: false, now: _now());
      }
      return AiSyncOutcome.signedOut;
    }
    if (first is! HaveToken) {
      detail = 'no sign-in token right now (offline?)';
      return AiSyncOutcome.unavailable;
    }
    HaveToken token = first;
    try {
      SharedApiException? notYet;
      // NFCC's taps first, so this round already brings them to the apps.
      try {
        notYet = await _sendTaps(token, taps);
      } on SessionRefusedException {
        final fresh = await _tokens();
        if (fresh is! HaveToken) {
          detail = 'no fresh sign-in token';
          return AiSyncOutcome.unavailable;
        }
        token = fresh;
        notYet = await _sendTaps(token, taps);
      }
      for (final app in apps) {
        try {
          final failed = await _app(token, app);
          notYet ??= failed;
        } on SessionRefusedException {
          // Expired between asking and using it: one fresh token, once.
          final fresh = await _tokens();
          if (fresh is! HaveToken) {
            detail = 'no fresh sign-in token';
            return AiSyncOutcome.unavailable;
          }
          token = fresh;
          final failed = await _app(token, app);
          notYet ??= failed;
        }
      }
      if (notYet != null) throw notYet;
      return AiSyncOutcome.synced;
    } on SessionRefusedException {
      detail = 'the server refused this sign-in';
      return AiSyncOutcome.unavailable;
    } on SocketException {
      detail = 'no connection';
      return AiSyncOutcome.unavailable;
    } on http.ClientException catch (e) {
      detail = e.message;
      return AiSyncOutcome.unavailable;
    } on TimeoutException {
      detail = 'the server took too long';
      return AiSyncOutcome.unavailable;
    } on SharedApiException catch (e) {
      // Server not ready (migration not run) or down: next round.
      detail = 'the server said ${e.statusCode} ${e.message}';
      return AiSyncOutcome.unavailable;
    }
  }

  /// Sends NFCC's taps as suggestions, oldest first. Returns one the server
  /// couldn't take yet (it stays queued, as do the ones after a full inbox).
  Future<SharedApiException?> _sendTaps(
    HaveToken token,
    List<NfccTap> taps,
  ) async {
    SharedApiException? notYet;
    for (final tap in taps) {
      if (!tap.file.existsSync()) continue; // Sent by the run before a retry.
      try {
        await _api.propose(
          token.accessToken,
          id: tap.id,
          app: tap.app,
          action: tap.action,
          payload: tap.payload,
          summary: tap.summary,
        );
      } on SharedApiException catch (e) {
        if (e.message.contains('ai_requests_full')) {
          // 50 waiting already: it goes once the user answers some.
          notYet ??= e;
          continue;
        }
        if (e.statusCode == 409) {
          // Already there: an earlier round sent it and didn't get to say so.
        } else if (e.permanent) {
          detail ??=
              'the server refused an NFCC tap (${e.statusCode} ${e.message})';
        } else {
          notYet ??= e;
          continue;
        }
      }
      await _files.done(tap.file);
    }
    return notYet;
  }

  /// One app's round. Returns an answer the server couldn't take yet (it
  /// stays queued), after the waiting suggestions reached the app.
  Future<SharedApiException?> _app(HaveToken token, AiApp app) async {
    final t = token.accessToken;
    var without = const <String>{};
    // XPENC lets the user choose for ORBTR's tags apart from AI apps.
    var tapsAlone = false;

    if (await _files.sharingOff(app)) {
      await _api.deleteSnapshot(t, app);
      await _files.setUploaded(app, null);
      await _files.clearSharingOff(app);
    } else {
      final snap = await _files.snapshot(app);
      final said = snap?.data['without'];
      if (said is List) without = said.whereType<String>().toSet();
      tapsAlone = snap?.data['taps'] == 'auto';
      if (snap != null && snap.updatedAt != await _files.uploadedAt(app)) {
        await _api.putSnapshot(t, app, snap.data, snap.updatedAt);
        await _files.setUploaded(app, snap.updatedAt);
      }
    }

    // An answer the server can't take yet stays queued, but doesn't stop
    // this round: the waiting suggestions still reach the app below, and
    // the failure is reported once they have.
    SharedApiException? notYet;
    for (final a in await _files.answers(app)) {
      try {
        await _api.answer(t, a.id, a.status, a.result);
      } on SharedApiException catch (e) {
        if (!e.permanent && !e.message.contains('not_pending')) {
          notYet ??= e;
          continue;
        }
        // Already answered, or withdrawn by the AI app: nothing to send.
        // Anything else the server refuses for good is dropped too, but said.
        if (!e.message.contains('not_pending')) {
          detail ??= 'the server refused an answer (${e.statusCode} ${e.message})';
        }
      }
      await _files.done(a.file);
    }

    final waiting = await _api.pending(t, app);
    final names = await _names(t, waiting);
    await _files.writeRequests(
      app,
      signedIn: true,
      myId: token.userId,
      requests: [
        for (final r in waiting)
          {
            'id': r['id'],
            'action': r['action'],
            'payload': r['payload'],
            'summary': r['summary'],
            'createdAt': r['created_at'],
            'clientName': ?names[r['client_id']],
            // From an AI app, or a tag tapped in ORBTR: the server fills
            // client_id in from the sign-in, so an app can't pass as a tag.
            'fromAi': r['client_id'] != null,
          },
      ],
      now: _now(),
    );

    final seen = await _files.seen(app);
    final handed = await _files.handed(app);
    final now = _now().millisecondsSinceEpoch;
    // Remember only what still waits, so the lists can't grow forever.
    final live = <String>{};
    final quiet = <String, int>{};
    for (final r in waiting) {
      final id = r['id'] as String;
      if (!seen.contains(id)) {
        final since = handed[id] ?? now;
        final early = (now - since).abs() < _patience.inMilliseconds;
        final alone = app == AiApp.xpenc && r['client_id'] == null
            ? tapsAlone
            : without.contains(r['action']);
        if (early && alone && !_asksAnyway(r)) {
          quiet[id] = since;
          continue;
        }
        await announce?.call(
          app,
          id,
          r['summary'] as String? ?? 'A suggestion',
        );
      }
      live.add(id);
    }
    for (final id in seen.difference(live)) {
      await withdraw?.call(id);
    }
    await _files.setSeen(app, live);
    await _files.setHanded(app, quiet);
    return notYet;
  }

  /// How long an app has for what it may do without asking. Some phones
  /// don't let CONECTR wake it: then the user hears of it after all.
  static const _patience = Duration(minutes: 10);

  /// PLANR asks before a routine does something on a computer, whatever the
  /// user allowed: it reaches beyond the phone.
  static bool _asksAnyway(Map<String, dynamic> request) {
    final payload = request['payload'];
    final steps = payload is Map ? payload['steps'] : null;
    return steps is List &&
        steps.any((s) => s is Map && s['type'] == 'on_computer');
  }

  Map<String, String>? _clientNames;

  /// Which AI app made each suggestion [waiting], so the app can say so.
  /// Asked at most once a round, and a round never fails for want of a name.
  Future<Map<String, String>> _names(
    String token,
    List<Map<String, dynamic>> waiting,
  ) async {
    if (waiting.every((r) => r['client_id'] == null)) return const {};
    try {
      return _clientNames ??= await _api.clientNames(token);
    } catch (_) {
      return const {};
    }
  }
}
