import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../shared/shared_api.dart';
import 'ai_files.dart';

/// `ai_snapshots` and `ai_requests` over Supabase's REST API, as the
/// signed-in user — the same in the app and the background job (see
/// `SessionTokens`). Errors are [SharedApiException] /
/// [SessionRefusedException], like shared entries'.
class AiApi {
  AiApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static String get _base => '${AppConfig.supabaseUrl}/rest/v1';

  Map<String, String> _headers(String token, {String? prefer}) => {
    'apikey': AppConfig.supabaseAnonKey,
    'Authorization': 'Bearer $token',
    'Accept': 'application/json',
    'Content-Type': 'application/json',
    'Prefer': ?prefer,
  };

  /// Replaces this account's snapshot of [app].
  Future<void> putSnapshot(
    String token,
    AiApp app,
    Map<String, dynamic> data,
    int updatedAt,
  ) async {
    final res = await _client
        .post(
          Uri.parse('$_base/ai_snapshots?on_conflict=user_id,app'),
          headers: _headers(
            token,
            prefer: 'resolution=merge-duplicates,return=minimal',
          ),
          body: jsonEncode({
            'app': app.name,
            'data': data,
            'app_updated_at': DateTime.fromMillisecondsSinceEpoch(
              updatedAt,
              isUtc: true,
            ).toIso8601String(),
            'uploaded_at': DateTime.now().toUtc().toIso8601String(),
          }),
        )
        .timeout(const Duration(seconds: 60));
    _check(res);
  }

  /// The app stopped sharing: the server forgets its snapshot.
  Future<void> deleteSnapshot(String token, AiApp app) async {
    final res = await _client
        .delete(
          Uri.parse('$_base/ai_snapshots?app=eq.${app.name}'),
          headers: _headers(token, prefer: 'return=minimal'),
        )
        .timeout(const Duration(seconds: 30));
    _check(res);
  }

  /// Records what the user did with a suggestion.
  Future<void> answer(
    String token,
    String id,
    String status,
    Map<String, dynamic>? result,
  ) async {
    final res = await _client
        .post(
          Uri.parse('$_base/rpc/ai_request_decide'),
          headers: _headers(token),
          body: jsonEncode({
            'p_id': id,
            'p_status': status,
            'p_result': result,
          }),
        )
        .timeout(const Duration(seconds: 30));
    _check(res);
  }

  /// Queues a suggestion from this phone (an NFCC tag tap) under its own
  /// [id], so sending it again can't make a second one: the server answers
  /// a repeat with 409.
  Future<void> propose(
    String token, {
    required String id,
    required AiApp app,
    required String action,
    required Map<String, dynamic> payload,
    required String summary,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$_base/ai_requests'),
          headers: _headers(token, prefer: 'return=minimal'),
          body: jsonEncode({
            'id': id,
            'app': app.name,
            'action': action,
            'payload': payload,
            'summary': summary,
          }),
        )
        .timeout(const Duration(seconds: 30));
    _check(res);
  }

  /// Suggestions for [app] still waiting, oldest first.
  Future<List<Map<String, dynamic>>> pending(String token, AiApp app) async {
    final res = await _client
        .get(
          Uri.parse('$_base/ai_requests').replace(
            queryParameters: {
              'select': 'id,action,payload,summary,client_id,created_at',
              'app': 'eq.${app.name}',
              'status': 'eq.pending',
              'order': 'created_at.asc',
              'limit': '100',
            },
          ),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 30));
    _check(res);
    return (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  }

  /// The AI apps the user allowed, by client id: `{'…': 'Claude'}` — what
  /// the consent page lists (`website/oauth/consent.html`).
  Future<Map<String, String>> clientNames(String token) async {
    final res = await _client
        .get(
          Uri.parse('${AppConfig.supabaseUrl}/auth/v1/user/oauth/grants'),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 15));
    _check(res);
    return {
      for (final grant in jsonDecode(res.body) as List)
        if (grant case {
          'client': {'id': final String id, 'name': final String name},
        } when name.trim().isNotEmpty)
          id: name.trim(),
    };
  }

  static void _check(http.Response res) {
    if (res.statusCode == 401) throw SessionRefusedException();
    if (res.statusCode < 200 || res.statusCode >= 300) {
      var message = res.body;
      try {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        message = (json['message'] ?? json['error'] ?? message).toString();
      } catch (_) {}
      throw SharedApiException(res.statusCode, message);
    }
  }
}
