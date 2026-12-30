import 'dart:convert';

import 'package:conectr/core/profile/profile_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _me = '00000000-0000-0000-0000-000000000001';
const _friend = '00000000-0000-0000-0000-000000000002';

/// The `profiles` table as PostgREST serves it, down to the 406 it answers
/// when one object is asked for and no row matches.
class _Server {
  _Server([Map<String, String> names = const {}]) : names = {...names};

  /// Username by account id.
  final Map<String, String> names;
  final writes = <String>[];

  Future<http.Response> handle(http.Request req) async {
    expect(req.url.path, '/rest/v1/profiles');
    writes.add(req.method);
    final body = jsonDecode(req.body) as Map<String, dynamic>;
    final name = body['username'] as String;

    final String id;
    if (req.method == 'PATCH') {
      id = req.url.queryParameters['id']!.substring('eq.'.length);
      if (!names.containsKey(id)) return _rows(req, const []);
    } else {
      expect(req.method, 'POST');
      id = body['id'] as String;
      if (names.containsKey(id)) return _duplicate(req, 'profiles_pkey');
    }
    if (names.entries.any((e) => e.key != id && e.value == name)) {
      return _duplicate(req, 'profiles_username_key');
    }
    names[id] = name;
    return _rows(req, [
      {'id': id, 'username': name, 'display_name': null},
    ]);
  }

  http.Response _rows(http.Request req, List<Map<String, dynamic>> rows) {
    final one = req.headers.entries.any(
      (h) =>
          h.key.toLowerCase() == 'accept' &&
          h.value.contains('application/vnd.pgrst.object+json'),
    );
    if (!one) return _json(req, 200, rows);
    if (rows.length == 1) return _json(req, 200, rows.single);
    return _json(req, 406, {
      'code': 'PGRST116',
      'details': 'The result contains ${rows.length} rows',
      'hint': null,
      'message': 'Cannot coerce the result to a single JSON object',
    });
  }

  http.Response _duplicate(http.Request req, String constraint) => _json(
    req,
    409,
    {
      'code': '23505',
      'details': null,
      'hint': null,
      'message': 'duplicate key value violates unique constraint "$constraint"',
    },
  );

  http.Response _json(http.Request req, int status, Object body) =>
      http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
        request: req,
      );
}

/// A repository signed in as [_me], talking to [server].
Future<ProfileRepository> _signedIn(_Server server) async {
  final client = SupabaseClient(
    'https://example.test',
    'key',
    httpClient: MockClient(server.handle),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  addTearDown(client.dispose);
  await client.auth.setInitialSession(
    jsonEncode({
      'access_token': 'token',
      'token_type': 'bearer',
      'user': {
        'id': _me,
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'aud': 'authenticated',
        'created_at': '2026-12-30T00:00:00Z',
      },
    }),
  );
  return ProfileRepository(client: client);
}

void main() {
  group('claimUsername', () {
    test('makes the profile of an account that has none yet', () async {
      final server = _Server();
      final repository = await _signedIn(server);

      final profile = await repository.claimUsername('yash');

      expect(profile.id, _me);
      expect(profile.username, 'yash');
      expect(server.names, {_me: 'yash'});
    });

    test('renames the profile an account already has', () async {
      final server = _Server({_me: 'from_email'});
      final repository = await _signedIn(server);

      final profile = await repository.claimUsername('yash');

      expect(profile.username, 'yash');
      expect(server.names, {_me: 'yash'});
      expect(server.writes, ['PATCH']);
    });

    test('says so when the name went to someone else, new account', () async {
      final repository = await _signedIn(_Server({_friend: 'yash'}));

      await expectLater(
        repository.claimUsername('yash'),
        throwsA(isA<UsernameTakenException>()),
      );
    });

    test('says so when the name went to someone else, rename', () async {
      final repository = await _signedIn(
        _Server({_friend: 'yash', _me: 'from_email'}),
      );

      await expectLater(
        repository.claimUsername('yash'),
        throwsA(isA<UsernameTakenException>()),
      );
    });
  });
}
