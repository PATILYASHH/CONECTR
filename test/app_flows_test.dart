import 'dart:convert';
import 'dart:io';

import 'package:conectr/core/apps/app_catalog.dart';
import 'package:conectr/core/apps/app_flows.dart';
import 'package:conectr/features/connections/app_row.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('flows'));
  tearDown(() => root.deleteSync(recursive: true));

  void put(String path, [Object json = const {}]) {
    File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(json));
  }

  Future<AppFlows> read() => AppFlows.read(() async => root);

  test('nothing there, nothing on', () async {
    final flows = await read();
    for (final app in AppCatalog.passingOn) {
      expect(passesOn(app, flows).where((f) => f.on), isEmpty);
      expect(passingOnLine(app, flows), 'Nothing shared yet');
    }
  });

  test("ExoMaps' switches, by the files its provider keeps", () async {
    put('exomaps/trips.json');
    put('exomaps/places.json');
    put('exomaps/ai/snapshot.json', {'updatedAt': 1});
    final flows = await read();
    expect(
      passingOnLine(AppCatalog.exomaps, flows),
      'Shares with FITNS, PLANR and AI apps',
    );
  });

  test('sharing turned off counts as off', () async {
    put('exomaps/ai/snapshot.json', {'updatedAt': 1});
    put('exomaps/ai/snapshot.off');
    expect((await read()).exomapsToAi, isFalse);
  });

  test('ORBTR logs only where suggestions are taken', () async {
    put('xpenc/ai/snapshot.json', {'updatedAt': 1, 'canSuggest': false});
    put('fitns/ai/snapshot.json', {'updatedAt': 1, 'canSuggest': true});
    final flows = await read();
    expect(flows.logsToXpenc, isFalse);
    expect(passingOnLine(AppCatalog.orbtr, flows), 'Logs to FITNS');
  });

  test("XPENC's own switch for tags counts over the AI apps' one", () async {
    put('xpenc/ai/snapshot.json', {
      'updatedAt': 1,
      'canSuggest': false,
      'taps': 'ask',
    });
    expect((await read()).logsToXpenc, isTrue);
    put('xpenc/ai/snapshot.json', {
      'updatedAt': 1,
      'canSuggest': true,
      'taps': 'off',
    });
    expect((await read()).logsToXpenc, isFalse);
  });

  test('every app has its icon', () {
    for (final app in AppCatalog.all) {
      expect(File(app.icon!).existsSync(), isTrue, reason: app.icon);
    }
  });
}
