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

enum AiSyncOutcome { synced, unavailable, signedOut, busy, idle }

/// One round of CONECTR for AI, for each app that shares (or stopped):
///
/// 1. the app stopped sharing → delete the server's snapshot;
/// 2. a newer snapshot than the server's → upload it;
/// 3. send the user's answers to suggestions;
/// 4. read the suggestions still waiting into `requests.json` (the provider
///    tells the app), and announce new ones.
///
/// The same in the app and the background job. Answers the server refuses
/// for good (already answered, cancelled by the AI app) are dropped.
class AiSync {
  AiSync({
    AiApi? api,
    AiFiles? files,
    Future<TokenResult> Function()? tokens,
    this.announce,
    DateTime Function()? now,
  }) : _api = api ?? AiApi(),
       _files = files ?? AiFiles(),
       _tokens = tokens ?? SessionTokens.get,
       _now = now ?? DateTime.now;

  final AiApi _api;
  final AiFiles _files;
  final Future<TokenResult> Function() _tokens;
  final AnnounceSuggestion? announce;
  final DateTime Function() _now;

  Future<AiSyncOutcome> run({Duration wait = Duration.zero}) async {
    try {
      return await SyncLock.run(_run, lock: SyncLock.aiName, wait: wait);
    } on SyncBusyException {
      return AiSyncOutcome.busy;
    }
  }

  Future<AiSyncOutcome> _run() async {
    final apps = [
      for (final app in AiApp.values)
        if (await _files.inUse(app)) app,
    ];
    if (apps.isEmpty) return AiSyncOutcome.idle;

    final first = await _tokens();
    if (first is SignedOut) {
      for (final app in apps) {
        await _files.writeRequests(app, signedIn: false, now: _now());
      }
      return AiSyncOutcome.signedOut;
    }
    if (first is! HaveToken) return AiSyncOutcome.unavailable;
    HaveToken token = first;
    try {
      for (final app in apps) {
        try {
          await _app(token, app);
        } on SessionRefusedException {
          // Expired between asking and using it: one fresh token, once.
          final fresh = await _tokens();
          if (fresh is! HaveToken) return AiSyncOutcome.unavailable;
          token = fresh;
          await _app(token, app);
        }
      }
      return AiSyncOutcome.synced;
    } on SessionRefusedException {
      return AiSyncOutcome.unavailable;
    } on SocketException {
      return AiSyncOutcome.unavailable;
    } on http.ClientException {
      return AiSyncOutcome.unavailable;
    } on TimeoutException {
      return AiSyncOutcome.unavailable;
    } on SharedApiException {
      // Server not ready (migration not run) or down: next round.
      return AiSyncOutcome.unavailable;
    }
  }

  Future<void> _app(HaveToken token, AiApp app) async {
    final t = token.accessToken;

    if (await _files.sharingOff(app)) {
      await _api.deleteSnapshot(t, app);
      await _files.setUploaded(app, null);
      await _files.clearSharingOff(app);
    } else {
      final snap = await _files.snapshot(app);
      if (snap != null && snap.updatedAt != await _files.uploadedAt(app)) {
        await _api.putSnapshot(t, app, snap.data, snap.updatedAt);
        await _files.setUploaded(app, snap.updatedAt);
      }
    }

    for (final a in await _files.answers(app)) {
      try {
        await _api.answer(t, a.id, a.status, a.result);
      } on SharedApiException catch (e) {
        // Already answered, or withdrawn by the AI app: nothing to send.
        if (!e.permanent && !e.message.contains('not_pending')) rethrow;
      }
      await _files.done(a.file);
    }

    final waiting = await _api.pending(t, app);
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
          },
      ],
      now: _now(),
    );

    final seen = await _files.seen(app);
    final live = {for (final r in waiting) r['id'] as String};
    for (final r in waiting) {
      final id = r['id'] as String;
      if (seen.contains(id)) continue;
      await announce?.call(app, id, r['summary'] as String? ?? 'A suggestion');
    }
    // Remember only what still waits, so the list can't grow forever.
    await _files.setSeen(app, live);
  }
}
