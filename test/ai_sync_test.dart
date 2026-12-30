import 'dart:convert';
import 'dart:io';

import 'package:conectr/core/ai/ai_api.dart';
import 'package:conectr/core/ai/ai_files.dart';
import 'package:conectr/core/ai/ai_sync.dart';
import 'package:conectr/core/shared/session_tokens.dart';
import 'package:conectr/core/shared/shared_api.dart';
import 'package:flutter_test/flutter_test.dart';

/// CONECTR for AI through real files, as `AiHandoff.kt` leaves them: the
/// server is a fake.
void main() {
  late Directory root;
  late AiFiles files;
  late _FakeApi api;
  late List<String> announced;
  late List<String> withdrawn;
  TokenResult token = const HaveToken('access', 'me');

  AiSync sync() => AiSync(
    api: api,
    files: files,
    tokens: () async => token,
    announce: (app, id, summary) async => announced.add('${app.name}:$id'),
    withdraw: (id) async => withdrawn.add(id),
  );

  File file(String path) => File('${root.path}/$path')..parent.createSync(recursive: true);

  void snapshot(String app, int updatedAt) => file('$app/ai/snapshot.json')
      .writeAsStringSync(jsonEncode({'format': '$app-ai', 'version': 1, 'updatedAt': updatedAt}));

  Map<String, dynamic> requests(String app) =>
      jsonDecode(file('$app/ai/requests.json').readAsStringSync()) as Map<String, dynamic>;

  setUp(() {
    root = Directory.systemTemp.createTempSync('ai_sync');
    files = AiFiles(() async => root);
    api = _FakeApi();
    announced = [];
    withdrawn = [];
    token = const HaveToken('access', 'me');
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('nothing shared: nothing touches the server', () async {
    expect(await sync().run(), AiSyncOutcome.idle);
    expect(api.calls, isEmpty);
  });

  test('uploads a new snapshot once, then only when the app builds another', () async {
    snapshot('xpenc', 100);
    expect(await sync().run(), AiSyncOutcome.synced);
    expect(api.calls, ['put xpenc 100', 'pending xpenc']);

    api.calls.clear();
    await sync().run();
    expect(api.calls, ['pending xpenc']);

    api.calls.clear();
    snapshot('xpenc', 200);
    await sync().run();
    expect(api.calls, ['put xpenc 200', 'pending xpenc']);
  });

  test('sharing turned off: the server copy goes, and the marker with it', () async {
    snapshot('planr', 100);
    await sync().run();
    file('planr/ai/snapshot.json').deleteSync();
    file('planr/ai/snapshot.off').writeAsStringSync('1');
    api.calls.clear();

    await sync().run();
    expect(api.calls, ['delete planr', 'pending planr']);
    expect(file('planr/ai/snapshot.off').existsSync(), isFalse);

    api.calls.clear();
    await sync().run(); // Nothing left to do for PLANR.
    expect(api.calls, isEmpty);
  });

  test('answers go out oldest first; one already answered is dropped, not retried', () async {
    snapshot('xpenc', 100);
    file('xpenc/ai/answers/0001-a.json').writeAsStringSync(jsonEncode({'id': 'r1', 'status': 'applied', 'result': {'id': 9}}));
    file('xpenc/ai/answers/0002-b.json').writeAsStringSync(jsonEncode({'id': 'r2', 'status': 'rejected'}));
    api.refuse['r2'] = SharedApiException(400, 'not_pending');

    expect(await sync().run(), AiSyncOutcome.synced);
    expect(api.calls.where((c) => c.startsWith('answer')), ['answer r1 applied {"id":9}', 'answer r2 rejected null']);
    expect(Directory('${root.path}/xpenc/ai/answers').listSync(), isEmpty);
  });

  test('an answer the server can\'t take yet stays queued', () async {
    snapshot('xpenc', 100);
    file('xpenc/ai/answers/0001-a.json').writeAsStringSync(jsonEncode({'id': 'r1', 'status': 'applied'}));
    api.refuse['r1'] = SharedApiException(503, 'down');

    expect(await sync().run(), AiSyncOutcome.unavailable);
    expect(Directory('${root.path}/xpenc/ai/answers').listSync(), hasLength(1));
  });

  test('waiting suggestions reach the app; each is announced once', () async {
    snapshot('xpenc', 100);
    api.waiting['xpenc'] = [
      {'id': 'r1', 'action': 'add_transaction', 'payload': {'amount': 45000}, 'summary': 'Add expense ₹450', 'created_at': 't1'},
    ];
    await sync().run();
    final r = requests('xpenc');
    expect(r['signedIn'], isTrue);
    expect(r['me'], 'me');
    expect((r['requests'] as List).single, {
      'id': 'r1',
      'action': 'add_transaction',
      'payload': {'amount': 45000},
      'summary': 'Add expense ₹450',
      'createdAt': 't1',
      'fromAi': false,
    });
    expect(announced, ['xpenc:r1']);

    api.waiting['xpenc']!.add({'id': 'r2', 'action': 'add_reminder', 'payload': {}, 'summary': 'x', 'created_at': 't2'});
    await sync().run();
    expect(announced, ['xpenc:r1', 'xpenc:r2']);
  });

  test('a notification goes once its suggestion waits no more', () async {
    snapshot('xpenc', 100);
    Map<String, dynamic> spent(String id) =>
        {'id': id, 'action': 'add_transaction', 'payload': {}, 'summary': id, 'created_at': 't1'};
    api.waiting['xpenc'] = [spent('r1'), spent('r2')];
    await sync().run();
    expect(withdrawn, isEmpty);

    api.waiting['xpenc'] = [spent('r2')]; // Accepted in XPENC, say.
    await sync().run();
    expect(withdrawn, ['r1']);
    await sync().run();
    expect(withdrawn, ['r1']);
  });

  group('what the app may do without asking', () {
    var now = DateTime(2026, 12, 26, 9);

    Future<void> round() => AiSync(
      api: api,
      files: files,
      tokens: () async => token,
      announce: (app, id, summary) async => announced.add('${app.name}:$id'),
      withdraw: (id) async => withdrawn.add(id),
      now: () => now,
    ).run();

    Map<String, dynamic> suggested(String id, String action) => {
      'id': id,
      'action': action,
      'payload': <String, dynamic>{},
      'summary': id,
      'created_at': 't1',
    };

    setUp(() {
      now = DateTime(2026, 12, 26, 9);
      file('planr/ai/snapshot.json').writeAsStringSync(jsonEncode({
        'format': 'planr-ai',
        'version': 1,
        'updatedAt': 100,
        'without': ['add_alarm', 'change_alarm'],
      }));
    });

    test('is not announced: the app says itself what it did', () async {
      api.waiting['planr'] = [
        suggested('r1', 'add_alarm'),
        suggested('r2', 'delete_alarm'),
      ];
      await round();
      expect(announced, ['planr:r2']);
      expect(
        [for (final r in requests('planr')['requests'] as List) (r as Map)['id']],
        ['r1', 'r2'],
        reason: 'both still reach the app',
      );
    });

    test('in XPENC, a tapped tag goes by its own choice', () async {
      void xpenc(String taps) => file('xpenc/ai/snapshot.json')
          .writeAsStringSync(jsonEncode({
            'updatedAt': 100,
            'without': ['add_transaction'],
            'taps': taps,
          }));
      api.waiting['xpenc'] = [
        {...suggested('ai', 'add_transaction'), 'client_id': 'c1'},
        suggested('tap', 'add_transaction'),
      ];
      xpenc('ask');
      await round();
      expect(announced, ['xpenc:tap']);
      expect(
        [for (final r in requests('xpenc')['requests'] as List) (r as Map)['fromAi']],
        [true, false],
      );

      announced.clear();
      api.waiting['xpenc'] = [suggested('tap2', 'add_transaction')];
      xpenc('auto');
      await round();
      expect(announced, isEmpty);
    });

    test('is announced once if it still waits a good while later', () async {
      // Some phones don't let one app wake another.
      api.waiting['planr'] = [suggested('r1', 'add_alarm')];
      await round();
      now = now.add(const Duration(minutes: 9));
      await round();
      expect(announced, isEmpty);
      now = now.add(const Duration(minutes: 2));
      await round();
      expect(announced, ['planr:r1']);
      now = now.add(const Duration(minutes: 15));
      await round();
      expect(announced, ['planr:r1']);
    });

    test('is announced at once when the app has to ask after all', () async {
      api.waiting['planr'] = [suggested('r1', 'add_alarm')];
      await round();
      snapshot('planr', 200); // Now with nothing it may do by itself.
      await round();
      expect(announced, ['planr:r1']);
    });

    test('a step on a computer is always announced: the app asks', () async {
      file('planr/ai/snapshot.json').writeAsStringSync(jsonEncode({
        'format': 'planr-ai',
        'version': 1,
        'updatedAt': 100,
        'without': ['add_routine'],
      }));
      Map<String, dynamic> routine(String id, Object? steps) =>
          suggested(id, 'add_routine')..['payload'] = {'steps': steps};
      api.waiting['planr'] = [
        routine('r1', [{'type': 'wifi', 'on': true}]),
        routine('r2', [{'type': 'wifi', 'on': true}, {'type': 'on_computer', 'command': 'lockPc'}]),
        routine('r3', 'on_computer'),
        routine('r4', [null, 7]),
      ];
      await round();
      expect(announced, ['planr:r2']);
    });

    test('nobody waits for a clock that was set back', () async {
      api.waiting['planr'] = [suggested('r1', 'add_alarm')];
      await round();
      now = now.subtract(const Duration(days: 1));
      await round();
      expect(announced, ['planr:r1']);
    });

    test('only what still waits is remembered', () async {
      api.waiting['planr'] = [suggested('r1', 'add_alarm')];
      await round();
      expect((await files.handed(AiApp.planr)).keys, ['r1']);
      api.waiting['planr'] = [];
      await round();
      expect(await files.handed(AiApp.planr), isEmpty);
      expect(withdrawn, isEmpty, reason: 'there was no notification');
    });

    test('each app has its own', () async {
      snapshot('fitns', 100);
      api.waiting['fitns'] = [suggested('r1', 'add_alarm')];
      await round();
      expect(announced, ['fitns:r1']);
    });

    test('a snapshot with anything else in there changes nothing', () async {
      for (final (i, odd) in <Object?>['add_alarm', {'add_alarm': true}, [7, null], null].indexed) {
        file('planr/ai/snapshot.json').writeAsStringSync(jsonEncode({
          'format': 'planr-ai',
          'version': 1,
          'updatedAt': 100 + i,
          'without': odd,
        }));
        api.waiting['planr'] = [suggested('r$i', 'add_alarm')];
        await round();
        expect(announced.last, 'planr:r$i');
      }
    });
  });

  test('a suggestion says which AI app made it, when the server knows', () async {
    snapshot('fitns', 100);
    Map<String, dynamic> ate(String id, String? client) => {
      'id': id,
      'action': 'add_food',
      'payload': {'name': 'Ice cream', 'kcal': 210},
      'summary': 'Add Ice cream',
      'client_id': client,
      'created_at': 't1',
    };
    api.waiting['fitns'] = [ate('r1', 'c1'), ate('r2', 'c2'), ate('r3', null)];
    api.names = {'c1': 'Claude'};
    List<Object?> names() => [
      for (final r in requests('fitns')['requests'] as List)
        (r as Map)['clientName'],
    ];
    expect(await sync().run(), AiSyncOutcome.synced);
    expect(names(), ['Claude', null, null]);
    expect(api.calls, ['put fitns 100', 'pending fitns', 'names']);

    // No name is no reason to fail.
    api.names = null;
    expect(await sync().run(), AiSyncOutcome.synced);
    expect(names(), [null, null, null]);

    // Nothing waiting: nobody to ask about.
    api.waiting.clear();
    api.calls.clear();
    await sync().run();
    expect(api.calls, ['pending fitns']);
  });

  test('a server that doesn\'t know FITNS yet still serves the other apps', () async {
    snapshot('fitns', 100);
    snapshot('exomaps', 100);
    api.unknown = 'fitns';
    api.waiting['exomaps'] = [
      {'id': 'e1', 'action': 'add_place', 'payload': {}, 'summary': 'x', 'created_at': 't1'},
    ];
    final s = sync();
    expect(await s.run(), AiSyncOutcome.unavailable);
    expect(s.detail, contains('400'));
    expect((requests('exomaps')['requests'] as List).single['id'], 'e1');
    // Tried again next time.
    expect(await files.uploadedAt(AiApp.fitns), 0);
  });

  test('signed out: each app is told, nothing is sent', () async {
    snapshot('xpenc', 100);
    token = const SignedOut();
    expect(await sync().run(), AiSyncOutcome.signedOut);
    expect(requests('xpenc')['signedIn'], isFalse);
    expect(api.calls, isEmpty);
  });

  test('a stuck answer doesn\'t keep the waiting suggestions from the apps', () async {
    snapshot('xpenc', 100);
    snapshot('planr', 100);
    file('xpenc/ai/answers/0001-a.json').writeAsStringSync(jsonEncode({'id': 'r1', 'status': 'rejected'}));
    api.refuse['r1'] = SharedApiException(503, 'down');
    api.waiting['planr'] = [
      {'id': 'p1', 'action': 'add_note', 'payload': {'title': 'x'}, 'summary': 'New note: x', 'created_at': 't1'},
    ];

    final s = sync();
    expect(await s.run(), AiSyncOutcome.unavailable);
    expect(s.detail, contains('503'));
    expect(api.calls, contains('pending xpenc'));
    expect(api.calls, contains('pending planr'));
    expect((requests('planr')['requests'] as List).single['id'], 'p1');
    expect(Directory('${root.path}/xpenc/ai/answers').listSync(), hasLength(1));
  });

  test('every round leaves its result for the AI apps screen', () async {
    snapshot('xpenc', 100);
    await sync().run();
    expect((await files.lastSync())?.result, 'Synced');

    api.throwOnPending = true;
    final s = sync();
    expect(await s.run(), AiSyncOutcome.failed);
    expect((await files.lastSync())?.result, startsWith('Sync failed: '));
  });

  group('NFCC taps', () {
    void tap(String name, String id, String app, {String action = 'add_food'}) =>
        file('nfcc/outbox/$name.json').writeAsStringSync(jsonEncode({
          'id': id,
          'app': app,
          'action': action,
          'payload': {'name': 'Chai', 'kcal': 100},
          'summary': 'Add Chai, 100 kcal · NFC tag',
          'at': 1,
        }));
    List<String> outbox() => [
      for (final f in Directory('${root.path}/nfcc/outbox').listSync()) f.uri.pathSegments.last,
    ];

    test('go out oldest first, before the app round that brings them back', () async {
      snapshot('fitns', 100);
      tap('0002-b', 't2', 'fitns', action: 'add_water');
      tap('0001-a', 't1', 'fitns');
      expect(await sync().run(), AiSyncOutcome.synced);
      expect(api.calls, [
        'propose fitns add_food t1',
        'propose fitns add_water t2',
        'put fitns 100',
        'pending fitns',
      ]);
      expect(outbox(), isEmpty);
    });

    test('one already on the server is done; a refused one is dropped and said', () async {
      snapshot('xpenc', 100);
      tap('0001-a', 't1', 'xpenc', action: 'add_transaction');
      tap('0002-b', 't2', 'xpenc', action: 'add_transaction');
      api.refuse['t1'] = SharedApiException(409, 'duplicate key value');
      api.refuse['t2'] = SharedApiException(400, 'violates check constraint');
      final s = sync();
      expect(await s.run(), AiSyncOutcome.synced);
      expect(outbox(), isEmpty);
      expect(s.detail, contains('NFCC tap'));
    });

    test('server down or inbox full: they stay queued, and the apps are still served', () async {
      snapshot('fitns', 100);
      tap('0001-a', 't1', 'fitns');
      tap('0002-b', 't2', 'fitns');
      api.refuse['t1'] = SharedApiException(503, 'down');
      api.refuse['t2'] = SharedApiException(400, 'ai_requests_full');
      expect(await sync().run(), AiSyncOutcome.unavailable);
      expect(outbox(), hasLength(2));
      expect(api.calls, contains('pending fitns'));
    });

    test('a tap for an app that stopped sharing is dropped', () async {
      snapshot('xpenc', 100);
      tap('0001-a', 't1', 'fitns');
      expect(await sync().run(), AiSyncOutcome.synced);
      expect(outbox(), isEmpty);
      expect(api.calls.where((c) => c.startsWith('propose')), isEmpty);
    });

    test('an expired token is swapped once for them too', () async {
      snapshot('fitns', 100);
      tap('0001-a', 't1', 'fitns');
      api.refuseSessionOnce = true;
      expect(await sync().run(), AiSyncOutcome.synced);
      expect(api.calls.first, 'propose fitns add_food t1');
      expect(outbox(), isEmpty);
    });
  });

  test('an expired token is swapped once', () async {
    snapshot('xpenc', 100);
    api.refuseSessionOnce = true;
    expect(await sync().run(), AiSyncOutcome.synced);
    expect(api.calls, ['put xpenc 100', 'pending xpenc']);
  });
}

class _FakeApi implements AiApi {
  final calls = <String>[];
  final refuse = <String, SharedApiException>{};
  final waiting = <String, List<Map<String, dynamic>>>{};
  bool refuseSessionOnce = false;
  bool throwOnPending = false;

  /// AI apps by client id; null can't be read.
  Map<String, String>? names = {};

  /// An app this server's migrations don't cover.
  String? unknown;

  void _maybeRefuseSession() {
    if (refuseSessionOnce) {
      refuseSessionOnce = false;
      throw SessionRefusedException();
    }
  }

  @override
  Future<void> putSnapshot(String token, AiApp app, Map<String, dynamic> data, int updatedAt) async {
    _maybeRefuseSession();
    calls.add('put ${app.name} $updatedAt');
    if (app.name == unknown) {
      throw SharedApiException(400, 'violates check constraint "ai_snapshots_app"');
    }
  }

  @override
  Future<Map<String, String>> clientNames(String token) async {
    calls.add('names');
    return names ?? (throw SharedApiException(500, 'down'));
  }

  @override
  Future<void> deleteSnapshot(String token, AiApp app) async => calls.add('delete ${app.name}');

  @override
  Future<void> answer(String token, String id, String status, Map<String, dynamic>? result) async {
    calls.add('answer $id $status ${result == null ? null : jsonEncode(result)}');
    final e = refuse[id];
    if (e != null) throw e;
  }

  @override
  Future<void> propose(
    String token, {
    required String id,
    required AiApp app,
    required String action,
    required Map<String, dynamic> payload,
    required String summary,
  }) async {
    _maybeRefuseSession();
    calls.add('propose ${app.name} $action $id');
    final e = refuse[id];
    if (e != null) throw e;
  }

  @override
  Future<List<Map<String, dynamic>>> pending(String token, AiApp app) async {
    calls.add('pending ${app.name}');
    if (throwOnPending) throw StateError('unexpected reply');
    return [...?waiting[app.name]];
  }
}
