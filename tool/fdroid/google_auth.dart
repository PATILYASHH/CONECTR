/// F-Droid's stand-in for `lib/core/google/google_auth.dart`, put there by
/// `prepare.sh`: the same members, without Google Play Services behind them.
/// The app offers none of this when `GOOGLE_WEB_CLIENT_ID` is empty, as it
/// is in that build, so nothing here is reached.
library;

class GoogleNotConfiguredException implements Exception {
  const GoogleNotConfiguredException();

  @override
  String toString() => "This version of Connector can't use Google.";
}

class GoogleAuth {
  static Future<String> signIn() async =>
      throw const GoogleNotConfiguredException();

  static Future<String> connectDrive() async =>
      throw const GoogleNotConfiguredException();

  static Future<String?> driveToken(String email) async =>
      throw const GoogleNotConfiguredException();

  static Future<void> forgetToken(String token) async {}

  static Future<void> signOut() async {}
}
