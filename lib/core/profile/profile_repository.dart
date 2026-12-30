import 'package:supabase_flutter/supabase_flutter.dart';

class Profile {
  const Profile({required this.id, required this.username, this.displayName});

  factory Profile.fromJson(Map<String, dynamic> json) => Profile(
    id: json['id'] as String,
    username: json['username'] as String,
    displayName: json['display_name'] as String?,
  );

  final String id;
  final String username;
  final String? displayName;
}

/// Someone else claimed the username between the availability check and
/// the save — the database's unique constraint is the real referee.
class UsernameTakenException implements Exception {}

/// The `profiles` table and its RPCs (see `supabase/migrations/`). RLS lets
/// a user read and write only their own row, so every call here is scoped
/// to the signed-in user by the database itself, not by this class.
class ProfileRepository {
  /// [client] is for tests; the app uses the one Supabase was started with.
  ProfileRepository({SupabaseClient? client}) : _given = client;

  static const _columns = 'id, username, display_name';

  final SupabaseClient? _given;
  SupabaseClient get _client => _given ?? Supabase.instance.client;

  /// Null if this account hasn't picked a username yet. In the ExoSynk
  /// project every account gets a profile row the moment it signs up, with
  /// a username made from its email; one with no email (some GitHub
  /// sign-ins) has a row with no username, which counts as not picked.
  Future<Profile?> fetchMine(String userId) async {
    final row = await _client
        .from('profiles')
        .select(_columns)
        .eq('id', userId)
        .maybeSingle();
    if (row == null || row['username'] == null) return null;
    return Profile.fromJson(row);
  }

  Future<bool> isUsernameAvailable(String username) async {
    final available = await _client.rpc(
      'username_available',
      params: {'p_username': username},
    );
    return available as bool;
  }

  /// Throws [UsernameTakenException] if [username] went to someone else
  /// since it was checked.
  ///
  /// Updates the row when there is one (the ExoSynk project makes it at
  /// sign-up) and inserts it otherwise (the old CONECTR project), so this
  /// works against either until every build points at ExoSynk.
  Future<Profile> claimUsername(String username) async {
    final id = _client.auth.currentUser!.id;
    try {
      // Read as a list, not with maybeSingle(): on a write that throws when
      // no row matches, and it hides the error code checked below.
      final updated = await _client
          .from('profiles')
          .update({'username': username})
          .eq('id', id)
          .select(_columns);
      if (updated.isNotEmpty) return Profile.fromJson(updated.first);
      final row = await _client
          .from('profiles')
          .insert({'id': id, 'username': username})
          .select(_columns)
          .single();
      return Profile.fromJson(row);
    } on PostgrestException catch (e) {
      // 23505 = unique violation. Only the username one means "taken" — a
      // primary-key clash would be this account saving twice.
      if (e.code == '23505' && e.message.contains('username')) {
        throw UsernameTakenException();
      }
      rethrow;
    }
  }
}
