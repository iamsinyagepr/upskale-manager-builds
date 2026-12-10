import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../core/backend/api_exception.dart';

import '../../core/providers.dart';
import '../shell/app_mode.dart';
import 'google_account.dart';
import 'password_session.dart';
import '../../models/driver.dart';

/// Signing in to Upskale Manager.
///
/// **One door, and it is the server's.** This app used to try Firebase first
/// and fall back to the backend's own accounts, which meant a person's password
/// might live at Google or in our `users` table and nothing on screen said
/// which. Firebase authenticates CUSTOMERS — that is the whole of its job — and
/// the people who work here sign in against the server that grants them their
/// roles.
///
/// What that buys, beyond one fewer dependency: the credential and the
/// authorisation now come from the same place. An operator who creates a
/// cashier gives them a password and a role in one action, and the account
/// exists before the person's first shift rather than after their first
/// download.
///
/// **The consequence, stated plainly:** an address that only ever signed in
/// through Firebase has no password on this server and cannot sign in here. An
/// operator creates it a password-backed account — see the new staff dialog,
/// which requires one.

/// What went wrong on the sign-in screen, in words for the person at the till.
class SignInFailure implements Exception {
  const SignInFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Holds the in-flight state of a sign-in attempt.
///
/// `AsyncValue<void>` rather than a user object: the session itself is the
/// thing worth holding, and it lives in [passwordSessionProvider]. This only
/// carries "working" and "that did not work", which is all the screen renders.
class AuthController extends StateNotifier<AsyncValue<void>> {
  AuthController(this._ref) : super(const AsyncValue.data(null));

  final Ref _ref;

  /// Exchanges an email and password for a session on the configured server.
  Future<void> signIn(String email, String password) async {
    final config = _ref.read(appConfigProvider);

    // Demo mode has no server to authenticate against, and the gate never
    // routes here in that state; this is belt and braces rather than a path.
    if (config.demoMode) {
      state = AsyncValue.error(
        const SignInFailure('Demo data does not sign in.'),
        StackTrace.current,
      );
      return;
    }

    state = const AsyncValue.loading();
    try {
      await _ref
          .read(passwordSessionProvider.notifier)
          .signIn(baseUrl: config.baseUrl, email: email, password: password);
      // Nothing to publish: the gate reads signedInProvider, which sees the
      // session the line above stored.
      state = const AsyncValue.data(null);
    } on Object catch (error, stack) {
      // **The server's own words are not repeated here.** It answers every
      // failed attempt identically on purpose — telling a wrong password from
      // an unknown address is how somebody finds out who works here — so the
      // screen says the one thing that is true of both.
      state = AsyncValue.error(SignInFailure(_explain(error)), stack);
    }
  }

  /// "Continue with Google" (the driver app): Google's account picker, then
  /// the server's own session for that account, made on first use. True
  /// once signed in; false if the person closed the picker or it failed, and
  /// the state then holds the reason.
  Future<bool> signInWithGoogle() async {
    final config = _ref.read(appConfigProvider);
    if (config.demoMode) {
      state = AsyncValue.error(
        const SignInFailure('Demo data does not sign in.'),
        StackTrace.current,
      );
      return false;
    }
    state = const AsyncValue.loading();
    try {
      final idToken = await GoogleAccount.idToken();
      if (idToken == null) {
        state = const AsyncValue.data(null);
        return false;
      }
      await _ref
          .read(passwordSessionProvider.notifier)
          .signInWithGoogle(baseUrl: config.baseUrl, idToken: idToken);
      state = const AsyncValue.data(null);
      return true;
    } on Object catch (error, stack) {
      state = AsyncValue.error(SignInFailure(_explainGoogle(error)), stack);
      return false;
    }
  }

  static String _explainGoogle(Object error) {
    if (error is GoogleSignInException) {
      return 'Google sign-in is not working on this phone. Use your email '
          'and a password instead.';
    }
    if (error is ApiException) {
      return switch (error.error) {
        'email_taken' =>
          'That email already has an account here. Sign in with its password.',
        'google_unavailable' =>
          'This business has not switched on Google sign-in. Use your email '
              'and a password instead.',
        _ => error.displayMessage,
      };
    }
    return 'Could not reach the server. Try again.';
  }

  Future<void> signOut() async {
    // **Go offline before the token goes.**
    //
    // A driver who signs out is not working, but dispatch reads a status column
    // and knows nothing about tokens - so an "available" driver who has left
    // kept being offered deliveries, and every offer to them was sixty seconds
    // an order spent not reaching somebody who could take it.
    //
    // First, because it needs the credential that the next line destroys.
    // Failure is swallowed: a driver on a dying battery must still get out, and
    // the dispatch sweeper expires a stale offer either way.
    try {
      await _ref.read(backendProvider).setOwnDriverStatus(DriverStatus.offline);
    } catch (_) {
      // Not a driver, no network, or already offline. None of them is a reason
      // to keep somebody signed in.
    }

    await _ref.read(passwordSessionProvider.notifier).signOut();
    await GoogleAccount.signOut();
    // The mode is a fact about the shift, not about the device. Signing out is
    // when "what are you doing today" becomes an open question again.
    await _ref.read(appModeProvider.notifier).clear();
    state = const AsyncValue.data(null);
  }

  /// Deletes the signed-in account, then forgets it here as signing out does.
  /// Throws the server's refusal (an [ApiException], 409) without signing
  /// out, so the screen can say why.
  Future<void> deleteAccount() async {
    await _ref.read(backendProvider).deleteAccount();
    // The account is gone and its token with it: only the local half of
    // signing out is left. Its device tokens went with the account.
    await _ref.read(passwordSessionProvider.notifier).signOut();
    await GoogleAccount.signOut();
    await _ref.read(appModeProvider.notifier).clear();
    state = const AsyncValue.data(null);
  }

  /// A failure in words somebody at a counter can act on.
  ///
  /// A 401 is the ordinary case and gets the ordinary sentence. Anything else —
  /// no network, a server that is down, a misconfigured address — is a
  /// different problem with a different fix, and saying "wrong password" to it
  /// sends somebody hunting for a password that was never wrong.
  static String _explain(Object error) {
    final text = error.toString();
    if (text.contains('401') ||
        text.toLowerCase().contains('do not match') ||
        text.toLowerCase().contains('invalid_credentials')) {
      return 'That email and password do not match an account.';
    }
    if (text.toLowerCase().contains('auth_unavailable')) {
      return 'Sign-in is switched off on this server.';
    }
    return 'Could not reach the server. Check the address and try again.';
  }
}

final authControllerProvider =
    StateNotifierProvider<AuthController, AsyncValue<void>>(
      (ref) => AuthController(ref),
    );
