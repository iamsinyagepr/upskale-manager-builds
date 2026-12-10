import 'package:google_sign_in/google_sign_in.dart';

/// Google Sign-In, for "Continue with Google" in the driver app.
///
/// Only the ID token is wanted: the business's server checks it and issues
/// its own session (POST /auth/google), so Google holds no session for us.
/// The token is issued to the web client ID of the Firebase project the app
/// is registered in. Android reads it from `default_web_client_id`, which the
/// google-services plugin generates from google-services.json once Google
/// sign-in is switched on in Firebase Authentication;
/// `--dart-define=GOOGLE_SERVER_CLIENT_ID=...` overrides it. Each business's
/// server lists the same ID in GOOGLE_CLIENT_IDS.
class GoogleAccount {
  GoogleAccount._();

  static const _serverClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
  );

  static Future<void>? _ready;

  static Future<void> _initialize() => _ready ??= GoogleSignIn.instance
      .initialize(
        serverClientId: _serverClientId.isEmpty ? null : _serverClientId,
      );

  /// Shows Google's account picker and returns the chosen account's ID
  /// token, or null if the person closed the picker.
  static Future<String?> idToken() async {
    await _initialize();
    try {
      final account = await GoogleSignIn.instance.authenticate();
      return account.authentication.idToken;
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled ||
          error.code == GoogleSignInExceptionCode.interrupted) {
        return null;
      }
      rethrow;
    }
  }

  /// Forgets the chosen account, so the next sign-in asks again. Best effort.
  static Future<void> signOut() async {
    if (_ready == null) return;
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
  }
}
