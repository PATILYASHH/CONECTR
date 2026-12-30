import 'package:supabase_flutter/supabase_flutter.dart';

import '../apps/sync_app.dart';
import '../background/auto_sync.dart';
import '../config/app_config.dart';
import '../shared/shared_sync.dart';
import '../google/google_auth.dart';
import '../storage/secure_store.dart';

/// Wraps Supabase Auth for the one thing Connector needs from it: a GitHub
/// login that hands back a token good enough to call the GitHub REST API.
///
/// Supabase only returns `session.providerToken` (the GitHub access token)
/// in the redirect that completes the OAuth flow — it is *not* included in
/// a session restored from disk on a later launch, and Supabase's own
/// token refresh does not renew it. So the moment it appears in
/// [onAuthStateChange], it's captured here and persisted in
/// [SecureStore]. Everything after that reads it from there, not from
/// `supabase.auth.currentSession`.
class AuthService {
  /// [auth] is for tests; the app uses the one Supabase was started with.
  AuthService(this._secureStore, {GoTrueClient? auth}) : _given = auth;

  final SecureStore _secureStore;

  final GoTrueClient? _given;
  GoTrueClient get _auth => _given ?? Supabase.instance.client.auth;

  Stream<AuthState> get onAuthStateChange => _auth.onAuthStateChange;

  bool get isSignedIn => _auth.currentSession != null;

  /// Set for email sign-ins, and for GitHub ones whose GitHub email is
  /// visible to the OAuth app.
  String? get currentEmail => _auth.currentUser?.email;

  /// Call once at startup (after `Supabase.initialize`) to persist the
  /// GitHub token the instant a sign-in redirect delivers one — from a
  /// GitHub sign-in or from [connectGithub] alike. [onSaved] runs after
  /// it's stored, so whatever cached "no token yet" can re-read it.
  ///
  /// Only a sign-in that just finished (`signedIn`, the OAuth redirect) is
  /// sure to carry the newest token. A session restored from disk at
  /// startup carries whichever token its own sign-in got — possibly older
  /// than one saved since, maybe one GitHub has revoked — so it may fill in
  /// a missing token but never replace one. (Replacing it was one way a
  /// working connection read as "revoked" on the next background run.)
  void listenAndPersistGithubToken({required void Function() onSaved}) {
    _auth.onAuthStateChange.listen((state) async {
      final session = state.session;
      final providerToken = session?.providerToken;
      if (providerToken == null || providerToken.isEmpty) return;
      final fresh = state.event == AuthChangeEvent.signedIn;
      final String? stored;
      try {
        stored = await _secureStore.getGithubToken();
      } on SecureStoreException {
        if (!fresh) return;
        // A fresh token overwrites whatever couldn't be read.
        await _secureStore.setGithubToken(providerToken);
        await _secureStore.setGithubRefreshToken(session!.providerRefreshToken);
        onSaved();
        return;
      }
      if (stored == providerToken || (!fresh && stored != null)) return;
      await _secureStore.setGithubToken(providerToken);
      // Only a sign-in that just finished carries the refresh token that
      // belongs with this access token; a restored one may carry an older,
      // spent one.
      if (fresh) {
        await _secureStore.setGithubRefreshToken(session!.providerRefreshToken);
      }
      final login = _githubLogin(session!.user);
      if (login != null) {
        await _secureStore.setGithubLogin(login);
      }
      // A fresh token is exactly what a "Reconnect GitHub" problem needed —
      // for every app that syncs, not only XPENC: PLANR's card stayed red.
      for (final app in SyncApp.values) {
        await _secureStore.updateSyncState((s) {
          if (s.problemNeedsReconnect) s.clearProblem();
        }, app: app);
      }
      onSaved();
    });
  }

  /// Read from the GitHub identity rather than the top-level metadata: for
  /// an email account that connected GitHub later, that metadata came from
  /// the email sign-up and has no `user_name`.
  static String? _githubLogin(User user) {
    final github = user.identities
        ?.where((i) => i.provider == 'github')
        .firstOrNull;
    final data = github?.identityData ?? user.userMetadata;
    return data?['user_name'] as String? ??
        data?['preferred_username'] as String?;
  }

  /// In a Custom Tab over the app, not the browser app: GitHub remembers an
  /// earlier "Authorize", so reconnecting is usually a blink — the tab opens,
  /// GitHub redirects straight back, and the tab closes as the redirect
  /// reaches the activity (`singleTask`, see AndroidManifest.xml).
  static const _authLaunchMode = LaunchMode.inAppBrowserView;

  Future<bool> signInWithGithub() {
    return _auth.signInWithOAuth(
      OAuthProvider.github,
      redirectTo: AppConfig.loginRedirect,
      // `repo` scope is required to create the XPENC-BACKUP repo and push
      // to it. GitHub shows this scope on the consent screen by name.
      scopes: 'repo',
      authScreenLaunchMode: _authLaunchMode,
    );
  }

  /// "Continue with Google": Play Services' account picker, then the ID
  /// token straight to Supabase — no browser, no client secret. Needs the
  /// Google provider enabled in Supabase with the Web client's id.
  Future<void> signInWithGoogle() async {
    final idToken = await GoogleAuth.signIn();
    await _auth.signInWithIdToken(
      provider: OAuthProvider.google,
      idToken: idToken,
    );
  }

  /// [signInWithGoogle]'s errors, in words.
  static String googleErrorMessage(Object error) {
    final text = '$error'.toLowerCase();
    if (error is GoogleNotConfiguredException) return '$error';
    if (text.contains('canceled') || text.contains('cancelled')) return '';
    if (text.contains('provider is not enabled') ||
        text.contains('unsupported provider')) {
      return "Google sign-in isn't switched on for this Connector yet.";
    }
    if (text.contains('socket') || text.contains('network')) {
      return "Couldn't reach Google. Check your connection.";
    }
    return "Couldn't sign in with Google: $error";
  }

  /// Emails a way to sign in. Creates the account on first use — there's no
  /// separate sign-up. Supabase's own emails hold only a link, which comes
  /// back to the app like GitHub's sign-in does; it works on the phone that
  /// asked for it. There's a code for [verifyEmailCode] too once both the
  /// "Magic Link" and "Confirm signup" templates include `{{ .Token }}`,
  /// which a free Supabase project can only change with its own SMTP server.
  Future<void> sendSignInEmail(String email) {
    return _auth.signInWithOtp(
      email: email,
      emailRedirectTo: AppConfig.loginRedirect,
      shouldCreateUser: true,
    );
  }

  /// Why a link back to the app ([AppConfig.loginRedirect]) didn't sign in,
  /// in words. Those arrive as errors on [onAuthStateChange], among others
  /// that aren't the user's business: null for these.
  static String? linkErrorMessage(Object? error) {
    if (error is! AuthException) return null;
    // The library puts a link's `error_code` in statusCode.
    final codes = {error.code, error.statusCode};
    if (codes.contains('otp_expired') ||
        codes.contains('flow_state_expired') ||
        codes.contains('flow_state_not_found')) {
      return 'That link has expired or was already used. Send a new email.';
    }
    if (codes.contains('bad_code_verifier') ||
        error.message.contains('Code verifier')) {
      return "That link didn't match. Open the one in the newest email, on "
          'the phone you asked for it on.';
    }
    if (codes.contains('access_denied')) return 'Sign-in was cancelled.';
    if (error is AuthRetryableFetchException) {
      return "Couldn't reach Connector's server. Check your connection.";
    }
    return null;
  }

  Future<void> verifyEmailCode(String email, String code) async {
    await _auth.verifyOTP(email: email, token: code, type: OtpType.email);
  }

  /// Gets a GitHub token for backups without changing which account this
  /// is. A GitHub sign-in already has the identity, so signing in again
  /// just hands back a fresh token. An email account gets GitHub attached
  /// to it instead — Supabase "manual linking", which must be enabled under
  /// Authentication → Sign In / Providers.
  Future<bool> connectGithub() {
    final hasGithub =
        _auth.currentUser?.identities?.any((i) => i.provider == 'github') ??
        false;
    if (hasGithub) return signInWithGithub();
    return _auth.linkIdentity(
      OAuthProvider.github,
      redirectTo: AppConfig.loginRedirect,
      scopes: 'repo',
      authScreenLaunchMode: _authLaunchMode,
    );
  }

  /// [connectGithub]'s errors, in words. Supabase's own are terse and name
  /// dashboard settings the user never sees.
  static String connectErrorMessage(Object error) {
    final text = '$error'.toLowerCase();
    if (text.contains('manual linking')) {
      return 'Connecting GitHub to an email account is switched off for '
          'this Connector. Sign out and continue with GitHub instead.';
    }
    if (text.contains('already') && text.contains('linked')) {
      return 'That GitHub account already belongs to another Connector '
          'account. Sign out and continue with GitHub to use it.';
    }
    if (text.contains('socket') || text.contains('network')) {
      return "Couldn't reach Connector's server. Check your connection.";
    }
    return "Couldn't open GitHub: $error";
  }

  Future<void> signOut() async {
    // Nothing should keep syncing a signed-out account in the background.
    await AutoSyncScheduler.cancel();
    await SharedSyncScheduler.cancel();
    // Store next: signing out re-reads every per-account provider (see
    // `currentUserIdProvider`), and they should find it already empty.
    await _secureStore.clearAll();
    // So the next Google sign-in or Drive connection shows the picker.
    await GoogleAuth.signOut().catchError((Object _) {});
    await _auth.signOut();
    // XPENC hears "signed out", and nothing it queued goes out later under
    // whoever signs in next.
    await SharedSync().run(wait: const Duration(seconds: 20));
  }

  Future<String?> getStoredGithubToken() => _secureStore.getGithubToken();

  Future<String?> getStoredGithubLogin() => _secureStore.getGithubLogin();
}
