import 'package:conectr/core/profile/profile_repository.dart';
import 'package:conectr/core/providers.dart';
import 'package:conectr/features/profile/username_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every name is free, and claims are only written down.
class _Profiles extends ProfileRepository {
  final claimed = <String>[];

  @override
  Future<bool> isUsernameAvailable(String username) async => true;

  @override
  Future<Profile> claimUsername(String username) async {
    claimed.add(username);
    return Profile(id: 'me', username: username);
  }
}

void main() {
  testWidgets('a new name stops at the 20 characters the server takes', (
    tester,
  ) async {
    final profiles = _Profiles();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          profileRepositoryProvider.overrideWithValue(profiles),
          currentUserIdProvider.overrideWithValue(null),
        ],
        child: const MaterialApp(home: UsernameScreen()),
      ),
    );
    expect(find.textContaining('3–20 characters'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'a' * 25);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(profiles.claimed, ['a' * 20]);
  });
}
