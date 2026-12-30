/// The rules for a new username. Accounts live in the ExoSynk project now,
/// and the ExoSynk username is the one every app shows, so CONECTR accepts
/// any name ExoSynk gives out: a to z, 0 to 9 and _, up to 30 characters
/// (ExoSynk makes names from an email, up to 28 letters plus a number).
/// The database is the real gate — this only lets the UI explain a bad name
/// before a round trip.
class Username {
  static const minLength = 3;
  static const maxLength = 30;

  /// The longest name someone can pick here. The old CONECTR project, still
  /// the one in use, refuses more than 20 characters; this becomes
  /// [maxLength] with the move to ExoSynk (docs/EXOSYNK_ACCOUNTS.md).
  static const maxNewLength = 20;

  static final _allowed = RegExp(r'^[a-z0-9_]+$');

  /// What the user typed, in the form it's stored: trimmed, lowercase, no
  /// leading "@" (the UI shows one as a prefix, so people type it too).
  static String normalize(String input) {
    final s = input.trim().toLowerCase();
    return s.startsWith('@') ? s.substring(1) : s;
  }

  /// Why [username] (already [normalize]d) can't be used, or null if its
  /// format is fine. Says nothing about whether it's taken. A name being
  /// picked, not looked up, is held to [maxNewLength].
  static String? formatError(String username, {bool isNew = false}) {
    final maxLength = isNew ? maxNewLength : Username.maxLength;
    if (username.length < minLength) return 'At least $minLength characters.';
    if (username.length > maxLength) return 'At most $maxLength characters.';
    if (!_allowed.hasMatch(username)) {
      return 'Only lowercase letters, numbers and _.';
    }
    return null;
  }
}
