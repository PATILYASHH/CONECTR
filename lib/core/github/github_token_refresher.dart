import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../shared/session_tokens.dart';

/// A renewed GitHub sign-in: a new access token, and the refresh token to
/// use next time (GitHub hands out a new one with every renewal).
class GithubTokens {
  const GithubTokens({required this.accessToken, this.refreshToken});

  final String accessToken;
  final String? refreshToken;
}

/// Renews a GitHub sign-in that expired.
///
/// A GitHub *App* with "Expire user authorization tokens" on (GitHub's
/// default for new apps) hands out access tokens that die after 8 hours,
/// with a refresh token that lasts 6 months. Supabase passes both back on
/// the sign-in redirect but never renews them. Without renewing, Connector
/// asked for "Reconnect GitHub" every 8 hours. A GitHub *OAuth App*'s
/// tokens don't expire and come with no refresh token, so none of this
/// runs for them.
abstract class GithubTokenRefresher {
  /// Null when it can't be renewed here: the refresh token is spent or
  /// revoked, or renewing isn't set up. Throws when the server can't be
  /// reached (worth retrying later).
  Future<GithubTokens?> refresh(String refreshToken);
}

/// Renews through the `github-token-refresh` Supabase Edge Function, which
/// holds the GitHub client secret — it never ships in the app.
class EdgeGithubTokenRefresher implements GithubTokenRefresher {
  const EdgeGithubTokenRefresher();

  static const functionName = 'github-token-refresh';

  @override
  Future<GithubTokens?> refresh(String refreshToken) async {
    // The function only answers signed-in Connector accounts.
    final session = await SessionTokens.get();
    if (session is! HaveToken) return null;

    final res = await http
        .post(
          Uri.parse('${AppConfig.supabaseUrl}/functions/v1/$functionName'),
          headers: {
            'apikey': AppConfig.supabaseAnonKey,
            'Authorization': 'Bearer ${session.accessToken}',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'refresh_token': refreshToken}),
        )
        .timeout(const Duration(seconds: 30));
    // 404: the function isn't deployed. 400/401/403: GitHub or the
    // function said no. Either way, only reconnecting helps.
    if (res.statusCode != 200) return null;
    final body = jsonDecode(res.body);
    if (body is! Map<String, dynamic>) return null;
    final access = body['access_token'];
    if (access is! String || access.isEmpty) return null;
    final next = body['refresh_token'];
    return GithubTokens(
      accessToken: access,
      refreshToken: next is String && next.isNotEmpty ? next : null,
    );
  }
}
