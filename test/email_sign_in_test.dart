import 'dart:async';
import 'dart:convert';

import 'package:conectr/app.dart';
import 'package:conectr/core/providers.dart';
import 'package:conectr/core/storage/secure_store.dart';
import 'package:conectr/core/supabase/auth_service.dart';
import 'package:conectr/features/auth/email_login_screen.dart';
import 'package:conectr/features/auth/login_screen.dart';
import 'package:conectr/features/profile/username_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _signedOut = AuthState(AuthChangeEvent.initialSession, null);

final _signedIn = AuthState(
  AuthChangeEvent.signedIn,
  Session(
    accessToken: 'token',
    tokenType: 'bearer',
    user: const User(
      id: 'me',
      appMetadata: {},
      userMetadata: {},
      aud: 'authenticated',
      createdAt: '2026-12-30T00:00:00Z',
    ),
  ),
);

/// What the library makes of `?error=access_denied&error_code=otp_expired`.
const _expired = AuthException(
  'Email link is invalid or has expired',
  statusCode: 'otp_expired',
  code: 'access_denied',
);

/// Sign-in as Supabase tells it: a new listener hears everything so far.
class _Auth implements AuthService {
  _Auth(this._soFar);

  /// [AuthState]s and errors.
  final List<Object> _soFar;
  final _listeners = <MultiStreamController<AuthState>>[];
  final sentTo = <String>[];

  void happens(Object event) {
    _soFar.add(event);
    for (final listener in _listeners) {
      _tell(listener, event);
    }
  }

  void _tell(MultiStreamController<AuthState> listener, Object event) =>
      event is AuthState ? listener.add(event) : listener.addError(event);

  @override
  Stream<AuthState> get onAuthStateChange => Stream.multi((listener) {
    for (final event in _soFar) {
      _tell(listener, event);
    }
    _listeners.add(listener);
  });

  @override
  Future<void> sendSignInEmail(String email) async => sentTo.add(email);

  @override
  Future<void> verifyEmailCode(String email, String code) async =>
      happens(_signedIn);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Memory extends GotrueAsyncStorage {
  final items = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => items[key];
  @override
  Future<void> removeItem({required String key}) async => items.remove(key);
  @override
  Future<void> setItem({required String key, required String value}) async =>
      items[key] = value;
}

/// The whole app, for someone who hasn't picked a username: signed in shows
/// [UsernameScreen], signed out [LoginScreen].
Future<void> _open(WidgetTester tester, _Auth auth) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authServiceProvider.overrideWithValue(auth),
        myProfileProvider.overrideWith((ref) async => null),
      ],
      child: const ConectrApp(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _askForEmail(WidgetTester tester) async {
  await tester.tap(find.text('Continue with email'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), 'asha@example.com');
  await tester.tap(find.text('Send email'));
  await tester.pumpAndSettle();
}

void main() {
  test("the email's link comes back to the app", () async {
    final asked = <http.Request>[];
    final client = SupabaseClient(
      'https://example.test',
      'key',
      httpClient: MockClient((req) async {
        asked.add(req);
        return http.Response('{}', 200, request: req);
      }),
      authOptions: AuthClientOptions(
        autoRefreshToken: false,
        pkceAsyncStorage: _Memory(),
      ),
    );
    addTearDown(client.dispose);

    await AuthService(
      SecureStore(),
      auth: client.auth,
    ).sendSignInEmail('asha@example.com');

    expect(asked.single.url.path, '/auth/v1/otp');
    expect(
      asked.single.url.queryParameters['redirect_to'],
      'conectr://login-callback',
    );
    expect(jsonDecode(asked.single.body)['email'], 'asha@example.com');
  });

  testWidgets('opening the link signs in and closes the email page', (
    tester,
  ) async {
    final auth = _Auth([_signedOut]);
    await _open(tester, auth);
    await _askForEmail(tester);
    expect(auth.sentTo, ['asha@example.com']);
    expect(find.textContaining('Open the link in it'), findsOneWidget);

    auth.happens(_signedIn);
    await tester.pumpAndSettle();

    expect(find.byType(EmailLoginScreen), findsNothing);
    expect(find.byType(UsernameScreen), findsOneWidget);
  });

  testWidgets('a code still signs in, and closes only the email page', (
    tester,
  ) async {
    final auth = _Auth([_signedOut]);
    await _open(tester, auth);
    await _askForEmail(tester);

    await tester.enterText(find.byType(TextField), '12345678');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(find.byType(EmailLoginScreen), findsNothing);
    expect(find.byType(UsernameScreen), findsOneWidget);
  });

  testWidgets('an expired link says so on the email page', (tester) async {
    final auth = _Auth([_signedOut]);
    await _open(tester, auth);
    await _askForEmail(tester);

    auth.happens(_expired);
    await tester.pumpAndSettle();

    expect(find.byType(EmailLoginScreen), findsOneWidget);
    expect(find.textContaining('expired or was already used'), findsOneWidget);
    expect(find.text('Send a new email'), findsOneWidget);
  });

  testWidgets('an expired link that starts the app still lets you sign in', (
    tester,
  ) async {
    await _open(tester, _Auth([_signedOut, _expired]));

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.textContaining('expired or was already used'), findsOneWidget);
  });

  testWidgets('an old link leaves whoever is signed in alone', (tester) async {
    await _open(tester, _Auth([_signedIn, _expired]));
    expect(find.byType(UsernameScreen), findsOneWidget);
  });

  group('linkErrorMessage', () {
    test('sends a link from an older email to the newest one', () {
      for (final error in const [
        AuthException('Code verifier could not be found in local storage.'),
        AuthApiException(
          'code challenge does not match previously saved code verifier',
          statusCode: '400',
          code: 'bad_code_verifier',
        ),
      ]) {
        expect(AuthService.linkErrorMessage(error), contains('newest email'));
      }
    });

    test('says nothing about errors that are not from a link', () {
      const error = AuthApiException(
        'Invalid Refresh Token: Already Used',
        statusCode: '400',
        code: 'refresh_token_already_used',
      );
      expect(AuthService.linkErrorMessage(error), isNull);
    });
  });
}
