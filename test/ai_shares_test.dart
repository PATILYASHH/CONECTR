import 'dart:convert';
import 'dart:io';

import 'package:conectr/core/ai/ai_files.dart';
import 'package:conectr/features/ai/ai_shares.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 30, 10);
  int before(Duration d) => now.subtract(d).millisecondsSinceEpoch;
  final fitns = aiSources.firstWhere((s) => s.ai == AiApp.fitns);

  AiAppState sent(Duration ago) =>
      (inUse: true, off: false, handedAt: before(ago), uploadedAt: before(ago));
  AiShare row(AiAppState? state, {bool? installed = true}) =>
      AiShare.of(fitns, state, installed: installed, now: now);

  group('a row', () {
    test('is fresh for a day', () {
      final share = row(sent(const Duration(hours: 23, minutes: 59)));
      expect(share.kind, AiShareKind.fresh);
      expect(share.text, 'Sent 23 hours ago');
      expect(share.hint, isNull);
      expect(share.shared, isTrue);
    });

    test('is old from a day on, and says what helps', () {
      expect(row(sent(const Duration(days: 1))).kind, AiShareKind.old);
      final share = row(sent(const Duration(days: 2, hours: 3)));
      expect(share.kind, AiShareKind.old);
      expect(share.text, 'Sent 2 days ago');
      expect(share.hint, 'Open it to send new data');
    });

    test("doesn't ask to open an app whose new data only waits to go", () {
      final share = row((
        inUse: true,
        off: false,
        handedAt: before(const Duration(minutes: 1)),
        uploadedAt: before(const Duration(days: 2)),
      ));
      expect(share.kind, AiShareKind.waiting);
      expect(share.text, 'New data waiting to send');
      expect(share.hint, 'Goes out with the next sync');
      expect(share.shared, isTrue);
    });

    test('waits for its first upload', () {
      final share = row((
        inUse: true,
        off: false,
        handedAt: before(Duration.zero),
        uploadedAt: 0,
      ));
      expect(share.kind, AiShareKind.waiting);
      expect(share.text, 'Waiting to send');
      expect(share.shared, isFalse);
    });

    test('that shares nothing says where the switch is', () {
      final share = row((inUse: false, off: false, handedAt: 0, uploadedAt: 0));
      expect(share.kind, AiShareKind.off);
      expect(share.text, 'Not shared');
      expect(share.hint, 'In FITNS: Settings → CONECTR → AI suggestions');
      expect(share.shared, isFalse);
    });

    test('just turned off still has a copy to delete', () {
      final share = row((
        inUse: true,
        off: true,
        handedAt: 0,
        uploadedAt: before(const Duration(days: 2)),
      ));
      expect(share.kind, AiShareKind.off);
      expect(share.text, 'Sharing is off');
      expect(share.hint, 'The next sync deletes what AI apps could read');
    });

    test("of an app that isn't here says if its copy still is", () {
      final gone = row(sent(const Duration(days: 4)), installed: false);
      expect(gone.kind, AiShareKind.notHere);
      expect(gone.text, 'Not on this phone');
      expect(gone.hint, 'AI apps still read what it sent 4 days ago');
      expect(gone.shared, isTrue);

      final never = row((
        inUse: false,
        off: false,
        handedAt: 0,
        uploadedAt: 0,
      ), installed: false);
      expect(never.kind, AiShareKind.notHere);
      expect(never.hint, isNull);
      expect(never.shared, isFalse);
    });

    test('says nothing until everything is read', () {
      expect(row(null).kind, AiShareKind.loading);
      expect(
        row(sent(Duration.zero), installed: null).kind,
        AiShareKind.loading,
      );
    });

    test("isn't put off by a phone clock that was set back", () {
      final share = row(sent(const Duration(hours: -3)));
      expect(share.kind, AiShareKind.fresh);
      expect(share.text, 'Sent just now');
    });
  });

  test('in one line for Connections', () {
    final fresh = row(sent(Duration.zero));
    final old = row(sent(const Duration(days: 3)));
    final off = row((inUse: false, off: false, handedAt: 0, uploadedAt: 0));
    expect(
      aiSharesLine([fresh, fresh, old, old]),
      '4 apps shared, 2 need opening',
    );
    expect(aiSharesLine([fresh, old, off]), '2 apps shared, 1 needs opening');
    expect(aiSharesLine([fresh, off]), '1 app shared');
    expect(aiSharesLine([off, off]), isNull);
    expect(aiSharesLine([]), isNull);
  });

  test('lists the apps that share with AI apps, each one once', () {
    expect(aiSources.map((s) => s.ai).toSet(), AiApp.values.toSet());
    expect(aiSources, hasLength(AiApp.values.length));
  });

  test('reads what was handed over and what went out', () async {
    final root = Directory.systemTemp.createTempSync('shares');
    addTearDown(() => root.deleteSync(recursive: true));
    void put(String path, Object json) => File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(json));
    put('xpenc/ai/snapshot.json', {'updatedAt': 20});
    put('xpenc/ai/uploaded.json', {'updatedAt': 10});
    put('planr/ai/snapshot.off', 1);

    final states = await readAiAppStates(AiFiles(() async => root));
    expect(states[AiApp.xpenc], (
      inUse: true,
      off: false,
      handedAt: 20,
      uploadedAt: 10,
    ));
    expect(states[AiApp.planr]!.off, isTrue);
    expect(states[AiApp.fitns], (
      inUse: false,
      off: false,
      handedAt: 0,
      uploadedAt: 0,
    ));
  });
}
