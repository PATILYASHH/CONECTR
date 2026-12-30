/// Build-time configuration. Values come from `--dart-define` (or
/// `--dart-define-from-file`) at build/run time — never hardcode a
/// Supabase key or GitHub identifier here, and never commit one to git. The
/// one exception is `tool/fdroid/dart_define.json`: F-Droid builds from this
/// repo alone, so the official project's public values have to be in it.
///
/// Run with, e.g.:
///   flutter run --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
///               --dart-define=SUPABASE_ANON_KEY=eyJ...
///
/// See README.md "Build from source" for how to obtain these values. The
/// Supabase anon key is safe to ship in a client (it's public by design,
/// gated by Row Level Security) — the GitHub OAuth Client Secret is not
/// used here at all, because it lives server-side in the Supabase Auth
/// provider config instead. See docs/ARCHITECTURE.md "Auth".
class AppConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// The *Web* OAuth client's id from Google Cloud — what Google signs ID
  /// tokens for, and what Supabase's Google provider checks. Empty: Google
  /// sign-in and Drive are shown as not set up instead of failing.
  static const googleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
  );

  static bool get googleConfigured => googleWebClientId.isNotEmpty;

  /// Where GitHub sign-in and the link in a sign-in email come back to. Must
  /// match an intent-filter in AndroidManifest.xml AND a redirect URL
  /// allow-listed in the Supabase project's Auth > URL Configuration.
  static const loginRedirect = 'conectr://login-callback';

  /// One private repo for every app's backups, a folder per app inside
  /// (see `SyncApp`).
  static const backupRepoName = 'EXOBACKUPS';

  /// Where XPENC's backups went before `EXOBACKUPS`. Read once, to carry
  /// the latest backup across; never written again.
  static const legacyBackupRepoName = 'XPENC-BACKUP';

  /// The pulled backup Connector saves into XPENC's folder.
  static const backupFileName = 'xpenc_backup.json';

  static bool get isConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}
