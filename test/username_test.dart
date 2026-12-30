import 'package:conectr/core/profile/username.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Username.normalize', () {
    test('trims, lowercases and drops a leading @', () {
      expect(Username.normalize('  @Yash_P '), 'yash_p');
    });

    test(
      'leaves an @ that is not leading alone, for formatError to reject',
      () {
        expect(Username.normalize('ya@sh'), 'ya@sh');
      },
    );
  });

  group('Username.formatError', () {
    test('accepts names at both length bounds', () {
      expect(Username.formatError('abc'), isNull);
      expect(Username.formatError('a' * 30), isNull);
    });

    test('accepts letters, digits and underscore', () {
      expect(Username.formatError('yash_99'), isNull);
    });

    test('accepts every name ExoSynk hands out, long ones too', () {
      expect(Username.formatError('yashpatil575757'), isNull);
      expect(Username.formatError('a' * 28 + '12'), isNull);
    });

    test('rejects names outside the length bounds', () {
      expect(Username.formatError('ab'), isNotNull);
      expect(Username.formatError('a' * 31), isNotNull);
    });

    test('holds a new name to the 20 characters the server takes', () {
      expect(Username.formatError('a' * 20, isNew: true), isNull);
      expect(
        Username.formatError('a' * 21, isNew: true),
        'At most 20 characters.',
      );
    });

    test('rejects every character the database check rejects', () {
      for (final bad in ['ya sh', 'yash!', 'yásh', 'ya-sh', 'ya.sh', 'Yash']) {
        expect(Username.formatError(bad), isNotNull, reason: bad);
      }
    });
  });
}
