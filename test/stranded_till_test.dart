// A till that cannot sign in and cannot sign out.
//
// Reported as: switch to the till after using the manager side, come back
// later, and the keypad says "signed out" with no way to reach a password.
// Three separate defects produced that one experience, and each is pinned
// here.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/backend/api_exception.dart';
import 'package:upskale_manager/features/auth/password_session.dart';

void main() {
  group('a refused access code', () {
    test('says what the server said, not "signed out"', () {
      // The server answers a wrong four digits with 401 and a sentence written
      // for somebody at a counter. displayMessage checked the STATUS first and
      // replaced it, sending a cashier to look for a sign-in screen instead of
      // retyping their code.
      final refused = ApiException(
        401,
        'invalid_access_code',
        'that code does not open this till',
        {},
      );

      expect(refused.displayMessage, 'that code does not open this till');
    });

    test('a genuinely dead session still says so', () {
      // The other side of the same rule: when the token really is the problem,
      // "sign in again" is the correct instruction and must survive.
      final expired = ApiException(
        401,
        'unauthenticated',
        'a bearer token is required',
        {},
      );

      expect(expired.displayMessage, 'Signed out. Sign in again to continue.');
    });

    test('a 401 with nothing to say falls back to the generic line', () {
      final bare = ApiException(401, 'nope', '', {});
      expect(bare.displayMessage, 'Signed out. Sign in again to continue.');
    });
  });

  group('an expired session', () {
    final expired = PasswordSession(
      token: 't',
      expiresAt: DateTime.now().subtract(const Duration(hours: 1)),
      userId: 'u1',
    );
    final live = PasswordSession(
      token: 't',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      userId: 'u1',
    );

    test('knows it has run out', () {
      expect(expired.isExpired, isTrue);
      expect(live.isExpired, isFalse);
    });

    test('is not sent on a request', () async {
      // SessionTokenProvider already refused to send it. The gate did not
      // agree, which is what stranded the device: no token went out, every
      // call came back 401, and the app still believed somebody was signed in.
      final provider = SessionTokenProvider(expired);
      expect(await provider.idToken(), isNull);
      expect(await provider.isSignedIn, isFalse);

      final good = SessionTokenProvider(live);
      expect(await good.idToken(), 't');
      expect(await good.isSignedIn, isTrue);
    });
  });
}
