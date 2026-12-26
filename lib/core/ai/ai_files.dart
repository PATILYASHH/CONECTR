import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// The apps that can share with AI apps through CONECTR. Their names are
/// the folders under `filesDir/` and the `app` column on the server.
///
/// Each app's round comes in this order, and one the server refuses ends the
/// sync: an app newer than some servers goes last.
enum AiApp {
  xpenc,
  planr,
  exomaps,
  fitns;

  String get label => this == exomaps ? 'ExoMaps' : name.toUpperCase();
}

/// One answer the user gave in an app, waiting to go out.
class QueuedAnswer {
  const QueuedAnswer(this.file, this.id, this.status, this.result);
  final File file;
  final String id;

  /// `applied`, `rejected` or `failed`.
  final String status;
  final Map<String, dynamic>? result;
}

/// One NFC tag tap from NFCC, to send as a suggestion for [app].
class NfccTap {
  const NfccTap(
    this.file,
    this.id,
    this.app,
    this.action,
    this.payload,
    this.summary,
  );
  final File file;

  /// Chosen on the phone, so a tap sent twice is still one suggestion.
  final String id;
  final AiApp app;
  final String action;
  final Map<String, dynamic> payload;
  final String summary;
}

/// Connector's half of the CONECTR-for-AI hand-off — files in
/// `filesDir/<app>/ai/`, also read and written by `AiHandoff.kt`:
///
/// * `snapshot.json` — the app's latest snapshot (the provider writes it);
///   `snapshot.off` once the app stopped sharing.
/// * `uploaded.json` — which snapshot last reached the server (ours).
/// * `answers/` — the user's answers to suggestions (the provider writes,
///   [AiSync] sends and deletes).
/// * `requests.json` — suggestions waiting for the app (ours; the provider
///   serves it and tells the app it changed).
/// * `seen.json` — suggestions already announced (ours).
/// * `handed.json` — suggestions the app may do without asking, so not
///   announced so far, and since when it has them (ours).
class AiFiles {
  AiFiles([Future<Directory> Function()? root])
    : _root = root ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _root;

  Future<Directory> _dir(AiApp app, [String? sub]) async {
    final base = '${(await _root()).path}/${app.name}/ai';
    final dir = Directory(sub == null ? base : '$base/$sub');
    await dir.create(recursive: true);
    return dir;
  }

  /// The app shares, or did and stopped (a server copy may need deleting).
  Future<bool> inUse(AiApp app) async {
    final base = Directory('${(await _root()).path}/${app.name}/ai');
    if (!base.existsSync()) return false;
    return File('${base.path}/snapshot.json').existsSync() ||
        File('${base.path}/snapshot.off').existsSync() ||
        File('${base.path}/uploaded.json').existsSync();
  }

  Future<bool> sharingOff(AiApp app) async =>
      File('${(await _dir(app)).path}/snapshot.off').existsSync();

  Future<void> clearSharingOff(AiApp app) async {
    final off = File('${(await _dir(app)).path}/snapshot.off');
    if (off.existsSync()) await off.delete();
  }

  /// The snapshot and when the app built it, or null when there's none to
  /// send or it's unreadable.
  Future<({Map<String, dynamic> data, int updatedAt})?> snapshot(
    AiApp app,
  ) async {
    final json = await _readJson(app, 'snapshot.json');
    if (json is! Map<String, dynamic>) return null;
    final at = json['updatedAt'];
    if (at is! num || at <= 0) return null;
    return (data: json, updatedAt: at.toInt());
  }

  /// When the snapshot that last reached the server was built; 0 for none.
  Future<int> uploadedAt(AiApp app) async {
    final json = await _readJson(app, 'uploaded.json');
    return json is Map && json['updatedAt'] is num
        ? (json['updatedAt'] as num).toInt()
        : 0;
  }

  Future<void> setUploaded(AiApp app, int? updatedAt) async {
    if (updatedAt == null) {
      final f = File('${(await _dir(app)).path}/uploaded.json');
      if (f.existsSync()) await f.delete();
      return;
    }
    await _writeJson(app, 'uploaded.json', {'updatedAt': updatedAt});
  }

  /// Queues the user's answer to suggestion [id], as the app's provider
  /// does: a Reject from the notification lands here.
  Future<void> queueAnswer(AiApp app, String id, String status) async {
    final dir = await _dir(app, 'answers');
    final now = DateTime.now().millisecondsSinceEpoch.toString().padLeft(13, '0');
    final seq = (_seq++ % 1000000).toString().padLeft(6, '0');
    final name = '$now-$seq-$id.json';
    final temp = File('${dir.path}/$name.tmp');
    await temp.writeAsString(jsonEncode({'id': id, 'status': status}), flush: true);
    await temp.rename('${dir.path}/$name');
  }

  static var _seq = 0;

  /// Oldest first. Unreadable ones are deleted: there's nothing to send.
  Future<List<QueuedAnswer>> answers(AiApp app) async {
    final dir = await _dir(app, 'answers');
    final files = [
      for (final e in dir.listSync())
        if (e is File && e.path.endsWith('.json')) e,
    ]..sort((a, b) => a.path.compareTo(b.path));
    final out = <QueuedAnswer>[];
    for (final f in files) {
      try {
        final j = jsonDecode(await f.readAsString());
        if (j is Map<String, dynamic> &&
            j['id'] is String &&
            j['status'] is String) {
          out.add(
            QueuedAnswer(
              f,
              j['id'] as String,
              j['status'] as String,
              j['result'] as Map<String, dynamic>?,
            ),
          );
          continue;
        }
      } on FormatException {
        // Falls through to delete.
      } on FileSystemException {
        continue; // Gone meanwhile.
      }
      await done(f);
    }
    return out;
  }

  Future<void> done(File f) async {
    try {
      await f.delete();
    } on FileSystemException {
      // Already gone.
    }
  }

  /// Taps from NFCC waiting to go out as suggestions, oldest first —
  /// `filesDir/nfcc/outbox/`, written by `NfccProvider.kt`, each already
  /// checked there. Unreadable ones are deleted: there's nothing to send.
  Future<List<NfccTap>> nfccOutbox() async {
    final dir = Directory('${(await _root()).path}/nfcc/outbox');
    if (!dir.existsSync()) return const [];
    final files = [
      for (final e in dir.listSync())
        if (e is File && e.path.endsWith('.json')) e,
    ]..sort((a, b) => a.path.compareTo(b.path));
    final out = <NfccTap>[];
    for (final f in files) {
      try {
        final j = jsonDecode(await f.readAsString());
        if (j is Map<String, dynamic> &&
            j['id'] is String &&
            j['app'] is String &&
            j['action'] is String &&
            j['payload'] is Map<String, dynamic> &&
            j['summary'] is String) {
          final app = AiApp.values.asNameMap()[j['app']];
          if (app != null) {
            out.add(
              NfccTap(
                f,
                j['id'] as String,
                app,
                j['action'] as String,
                j['payload'] as Map<String, dynamic>,
                j['summary'] as String,
              ),
            );
            continue;
          }
        }
      } on FormatException {
        // Falls through to delete.
      } on FileSystemException {
        continue; // Gone meanwhile.
      }
      await done(f);
    }
    return out;
  }

  /// How the last round of CONECTR for AI ended, in words, and when (ms):
  /// shown on the AI apps screen, so a sync that keeps failing says why.
  Future<void> setLastSync(String result, DateTime at) async {
    final root = await _root();
    final file = File('${root.path}/ai_last_sync.json');
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({'result': result, 'at': at.millisecondsSinceEpoch}),
      flush: true,
    );
    await temp.rename(file.path);
  }

  Future<({String result, int at})?> lastSync() async {
    final file = File('${(await _root()).path}/ai_last_sync.json');
    if (!file.existsSync()) return null;
    try {
      final j = jsonDecode(await file.readAsString());
      if (j is Map && j['result'] is String && j['at'] is int) {
        return (result: j['result'] as String, at: j['at'] as int);
      }
    } on FormatException {
      // Unreadable: as if there were none.
    } on FileSystemException {
      // Gone meanwhile.
    }
    return null;
  }

  /// What the app reads as its waiting suggestions.
  Future<void> writeRequests(
    AiApp app, {
    required bool signedIn,
    String? myId,
    List<Map<String, dynamic>> requests = const [],
    required DateTime now,
  }) => _writeJson(app, 'requests.json', {
    'version': 1,
    'signedIn': signedIn,
    'me': myId,
    'syncedAt': now.millisecondsSinceEpoch,
    'requests': requests,
  });

  Future<Set<String>> seen(AiApp app) async {
    final j = await _readJson(app, 'seen.json');
    return j is List ? j.whereType<String>().toSet() : <String>{};
  }

  Future<void> setSeen(AiApp app, Set<String> ids) =>
      _writeJson(app, 'seen.json', ids.toList());

  Future<Map<String, int>> handed(AiApp app) async {
    final j = await _readJson(app, 'handed.json');
    return {
      if (j is Map<String, dynamic>)
        for (final MapEntry(:key, :value) in j.entries)
          if (value is int) key: value,
    };
  }

  Future<void> setHanded(AiApp app, Map<String, int> since) =>
      _writeJson(app, 'handed.json', since);

  Future<Object?> _readJson(AiApp app, String name) async {
    final f = File('${(await _dir(app)).path}/$name');
    if (!f.existsSync()) return null;
    try {
      return jsonDecode(await f.readAsString());
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _writeJson(AiApp app, String name, Object json) async {
    final dir = await _dir(app);
    final file = File('${dir.path}/$name');
    final temp = File('${dir.path}/$name.tmp');
    await temp.writeAsString(jsonEncode(json), flush: true);
    await temp.rename(file.path);
  }
}
