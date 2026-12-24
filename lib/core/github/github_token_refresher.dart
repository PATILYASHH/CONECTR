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
  /// Throws [GithubRenewException] when it can't be renewed here, saying
  /// why; any other error (no network) is worth retrying later.
  Future<GithubTokens> refresh(String refreshToken);
}

/// Why an expired GitHub sign-in couldn't be renewed. Each one needs a
/// different fix, so the "Reconnect GitHub" card says which it was.
enum GithubRenewFailure {
  /// This phone's Connector account isn't signed in just now.
  notSignedIn,

  /// The `github-token-refresh` Edge Function isn't deployed (404).
  notDeployed,

  /// It's deployed without GITHUB_CLIENT_ID / GITHUB_CLIENT_SECRET (501).
  notSetUp,

  /// GitHub or the function said no: a spent or revoked refresh token,
  /// wrong client secret, or a different GitHub account.
  refused,
}

class GithubRenewException implements Exception {
  const GithubRenewException(this.reason);
  final GithubRenewFailure reason;

  @override
  String toString() => 'GithubRenewException(${reason.name})';
}

/// Renews through the `github-token-refresh` Supabase Edge Function, which
/// holds the GitHub client secret — it never ships in the app.
class EdgeGithubTokenRefresher implements GithubTokenRefresher {
  const EdgeGithubTokenRefresher();

  static const functionName = 'github-token-refresh';

  @override
  Future<GithubTokens> refresh(String refreshToken) async {
    // The function only answers signed-in Connector accounts.
    final session = await SessionTokens.get();
    if (session is! HaveToken) {
      throw const GithubRenewException(GithubRenewFailure.notSignedIn);
    }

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
    switch (res.statusCode) {
      case 200:
        break;
      case 404:
        throw const GithubRenewException(GithubRenewFailure.notDeployed);
      case 501:
        throw const GithubRenewException(GithubRenewFailure.notSetUp);
      // 400/401/403, or the function failing: only reconnecting helps.
      default:
        throw const GithubRenewException(GithubRenewFailure.refused);
    }
    final body = jsonDecode(res.body);
    final access = body is Map<String, dynamic> ? body['access_token'] : null;
    if (body is! Map<String, dynamic> || access is! String || access.isEmpty) {
      throw const GithubRenewException(GithubRenewFailure.refused);
    }
    final next = body['refresh_token'];
    return GithubTokens(
      accessToken: access,
      refreshToken: next is String && next.isNotEmpty ? next : null,
    );
  }
}
