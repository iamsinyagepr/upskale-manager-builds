import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/backend/api_exception.dart';
import '../../core/backend/auth_token.dart';
import '../../core/config/app_config.dart';
import '../../core/providers.dart';
import '../../core/security/hardening.dart';

/// Signing in against the business's own backend, for the people who work here.
///
/// **The only door this app uses.** A driver hired this morning and a cashier
/// on their first shift both need to be working today, and an account that only
/// came into being the first time somebody signed in through Firebase could not
/// be created ahead of them. So an operator creates it outright, with an email
/// and a password, and the server issues the token. See the backend's migration
/// 0017.
///
/// The customer app still authenticates through Firebase and the server still
/// accepts those tokens — customers are what Firebase is for. Staff, drivers
/// and admins are the server's own, so that the credential and the roles it
/// grants come from the same place.
class PasswordSession {
  const PasswordSession({
    required this.token,
    required this.expiresAt,
    required this.userId,
    this.email,
    this.displayName,
  });

  final String token;
  final DateTime expiresAt;
  final String userId;
  final String? email;
  final String? displayName;

  /// Sessions last a month; this is the check that a stored one has not run
  /// out while the app was closed.
  bool get isExpired => DateTime.now().isAfter(expiresAt);

  String get label => displayName ?? email ?? 'Signed in';

  Map<String, dynamic> toJson() => {
    'token': token,
    'expires_at': expiresAt.toIso8601String(),
    'user_id': userId,
    'email': email,
    'display_name': displayName,
  };

  static PasswordSession? fromJson(Map<String, dynamic> j) {
    final token = j['token'];
    final userId = j['user_id'];
    final expires = DateTime.tryParse(j['expires_at'] as String? ?? '');
    if (token is! String || userId is! String || expires == null) return null;
    return PasswordSession(
      token: token,
      expiresAt: expires,
      userId: userId,
      email: j['email'] as String?,
      displayName: j['display_name'] as String?,
    );
  }
}

/// Holds the session, and persists it so a till does not ask again every
/// morning.
class PasswordSessionController extends StateNotifier<PasswordSession?> {
  /// [secrets] and [origin] only with [hardenedStorage] on: the session is
  /// then kept in secure storage, under the server it was issued by, so a
  /// device re-pointed at another server never sends this one's token there.
  PasswordSessionController(this._prefs, {this._secrets, this._origin})
    : super(null) {
    _restore();
  }

  final SharedPreferences _prefs;
  final SecretStore? _secrets;
  final String? _origin;

  static const _key = 'onln.session';

  String get _secretKey => 'session:$_origin';

  String? _readRaw() {
    final secrets = _secrets;
    if (secrets == null) return _prefs.getString(_key);
    // The first hardened start: the session in plain preferences moves into
    // secure storage (for the server configured now) and leaves preferences.
    final old = _prefs.getString(_key);
    if (old != null) {
      unawaited(secrets.write(_secretKey, old));
      unawaited(_prefs.remove(_key));
      return old;
    }
    return secrets.read(_secretKey);
  }

  Future<void> _writeRaw(String raw) {
    final secrets = _secrets;
    return secrets == null
        ? _prefs.setString(_key, raw)
        : secrets.write(_secretKey, raw);
  }

  Future<void> _removeRaw() {
    final secrets = _secrets;
    return secrets == null ? _prefs.remove(_key) : secrets.delete(_secretKey);
  }

  void _restore() {
    final raw = _readRaw();
    if (raw == null) return;
    try {
      final session = PasswordSession.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      // An expired session is discarded rather than kept and rejected: every
      // call it made would 401, which reads as a broken app rather than as a
      // sign-in that ran out.
      if (session != null && !session.isExpired) state = session;
    } on FormatException {
      // A malformed entry is not worth surfacing; it just means signing in
      // again.
    }
  }

  /// Exchanges an email and password for a session.
  ///
  /// Throws [ApiException] so the sign-in screen reports it the same way it
  /// reports every other server failure.
  Future<PasswordSession> signIn({
    required String baseUrl,
    required String email,
    required String password,
  }) async {
    final response = await _dio(baseUrl).post<dynamic>(
      '/auth/sign-in',
      data: {'email': email.trim(), 'password': password},
    );
    return _keep(response);
  }

  /// Makes a new account on the configured server and signs in as it.
  ///
  /// **Only the driver app offers this.** Somebody who works a till is given
  /// an account by an operator; a driver makes their own, applies, and waits
  /// to be approved — the approval is the gate, not the account. The server
  /// answers sign-up with a session exactly as it answers sign-in (its
  /// handleSignUp), so the same code keeps it.
  Future<PasswordSession> signUp({
    required String baseUrl,
    required String email,
    required String password,
    String? displayName,
  }) async {
    final response = await _dio(baseUrl).post<dynamic>(
      '/auth/sign-up',
      data: {
        'email': email.trim(),
        'password': password,
        if (displayName != null && displayName.trim().isNotEmpty)
          'display_name': displayName.trim(),
      },
    );
    return _keep(response);
  }

  /// Signs in, or makes an account and signs in, with the ID token Google
  /// Sign-In gave this app. The server checks it with Google's keys and
  /// answers with its own session, as sign-in does (its google_auth.go).
  Future<PasswordSession> signInWithGoogle({
    required String baseUrl,
    required String idToken,
  }) async {
    final response = await _dio(
      baseUrl,
    ).post<dynamic>('/auth/google', data: {'id_token': idToken});
    return _keep(response);
  }

  Dio _dio(String baseUrl) => Dio(
    BaseOptions(
      baseUrl: '$baseUrl/api/v1',
      connectTimeout: const Duration(seconds: 10),
      // Generous: the server hashes at a deliberately high cost.
      receiveTimeout: const Duration(seconds: 30),
      headers: {'Content-Type': 'application/json'},
      validateStatus: (_) => true,
    ),
  );

  /// The session in a sign-in or sign-up answer, stored and published.
  Future<PasswordSession> _keep(Response<dynamic> response) async {
    final body = response.data;
    // Sign-in answers 200; sign-up answers 201 for a new account (200 when it
    // upgrades a guest). Both carry the session, so any 2xx is one.
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300 || body is! Map) {
      throw ApiException.fromResponse(response);
    }

    final user = (body['user'] as Map?)?.cast<String, dynamic>() ?? const {};
    final session = PasswordSession(
      token: body['token'] as String,
      expiresAt:
          DateTime.tryParse(body['expires_at'] as String? ?? '') ??
          DateTime.now().add(const Duration(days: 30)),
      userId: user['id'] as String? ?? '',
      email: user['email'] as String?,
      displayName: user['display_name'] as String?,
    );

    await _writeRaw(jsonEncode(session.toJson()));
    state = session;
    return session;
  }

  /// Takes on a session this device was handed rather than one it signed in
  /// for.
  ///
  /// A shift handover produces a token the same way a sign-in does — the
  /// cashier proved who they were with an access code at the counter — so the
  /// device adopts it wholesale. Replacing whatever was held before is the
  /// point: the previous cashier stops being this device the moment the
  /// drawer changes hands.
  Future<void> adopt({
    required String token,
    required DateTime expiresAt,
    required String userId,
    String? displayName,
    String? email,
  }) async {
    final session = PasswordSession(
      token: token,
      expiresAt: expiresAt,
      userId: userId,
      email: email,
      displayName: displayName,
    );
    await _writeRaw(jsonEncode(session.toJson()));
    state = session;
  }

  Future<void> signOut() async {
    await _removeRaw();
    state = null;
  }
}

final passwordSessionProvider =
    StateNotifierProvider<PasswordSessionController, PasswordSession?>((ref) {
      final secrets = ref.watch(secretStoreProvider);
      return PasswordSessionController(
        ref.watch(sharedPreferencesProvider),
        secrets: secrets,
        // Hardened only: a session per server, re-read when the server changes.
        origin: secrets == null
            ? null
            : originOf(ref.watch(appConfigProvider.select((c) => c.baseUrl))),
      );
    });

/// Sends the session this app signed in for.
///
/// **An expired session sends nothing.** It is not null — it is a stored object
/// whose token every call rejects — and returning it would leave a till showing
/// its keypad while every request came back 401. Withholding it makes the app
/// read as signed out, which is what it is.
class SessionTokenProvider implements AuthTokenProvider {
  const SessionTokenProvider(this._session);

  final PasswordSession? _session;

  @override
  Future<String?> idToken() async {
    final session = _session;
    return session != null && !session.isExpired ? session.token : null;
  }

  @override
  Future<String?> uid() async {
    final session = _session;
    return session != null && !session.isExpired ? session.userId : null;
  }

  @override
  Future<bool> get isSignedIn async {
    final session = _session;
    return session != null && !session.isExpired;
  }
}

/// The base URL a password sign-in posts to.
///
/// Demo mode has no server to authenticate against, so the sign-in screen never
/// reaches here in that state; this is only ever the configured backend.
String signInBaseUrl(AppConfig config) => config.baseUrl;
