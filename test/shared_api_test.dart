import 'dart:convert';

import 'package:conectr/core/shared/shared_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _row(int n, {String? createdAt}) => {
  'id': '00000000-0000-0000-0000-${n.toString().padLeft(12, '0')}',
  'created_by': 'me',
  'client_ref': 'ref-$n-abcdefgh',
  'owed_by': 'friend',
  'owed_to': 'me',
  'amount_minor': 100 + n,
  'currency': 'INR',
  'entry_date': '2026-11-05',
  'due_date': null,
  'note': null,
  'is_opening': false,
  'status': 'pending',
  'version': 1,
  'created_at':
      createdAt ??
      DateTime.utc(2026, 11, 5).add(Duration(seconds: n)).toIso8601String(),
  'updated_at': '2026-11-05T00:00:00Z',
};

void main() {
  group('SharedApiException.permanent', () {
    test('function refusals and broken constraints are permanent', () {
      for (final code in [400, 409, 413, 422]) {
        expect(SharedApiException(code, 'x').permanent, isTrue, reason: '$code');
      }
    });

    test('a server not ready yet is worth retrying', () {
      // 404: migration not run / schema cache stale. 403: grant missing.
      for (final code in [403, 404, 408, 429, 500, 503]) {
        expect(
          SharedApiException(code, 'x').permanent,
          isFalse,
          reason: '$code',
        );
      }
    });
  });

  group('fetchEntries', () {
    test('reads every page, past the server cap, by id', () async {
      // A server whose max-rows (700) is below the page asked for, so pages
      // come back short without being the last.
      final all = [for (var i = 1; i <= 1500; i++) _row(i)];
      final asked = <Map<String, String>>[];
      final api = SharedApi(
        client: MockClient((req) async {
          final q = req.url.queryParameters;
          asked.add(q);
          final after = q['id']?.substring('gt.'.length);
          final page = all
              .where(
                (r) => after == null || (r['id'] as String).compareTo(after) > 0,
              )
              .take(700)
              .toList();
          return http.Response(jsonEncode(page), 200);
        }),
      );

      final entries = await api.fetchEntries('token');

      expect(entries, hasLength(1500));
      expect(entries.map((e) => e.id).toSet(), hasLength(1500));
      expect(asked, hasLength(4)); // 700, 700, 100, then an empty page.
      expect(asked.first['id'], isNull);
      expect(asked[1]['id'], 'gt.${all[699]['id']}');
      expect(asked.every((q) => q['order'] == 'id.asc'), isTrue);
    });

    test('comes back oldest first, whatever the id order', () async {
      final rows = [
        _row(1, createdAt: '2026-11-05T10:00:02.5+00:00'),
        _row(2, createdAt: '2026-11-05T10:00:01.25+00:00'),
        _row(3, createdAt: '2026-11-05T10:00:03+00:00'),
      ];
      var calls = 0;
      final api = SharedApi(
        client: MockClient(
          (_) async =>
              http.Response(jsonEncode(calls++ == 0 ? rows : []), 200),
        ),
      );

      final entries = await api.fetchEntries('token');

      expect(entries.map((e) => e.amountMinor), [102, 101, 103]);
    });
  });
}
