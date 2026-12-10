import 'package:dio/dio.dart';

/// Every API error shares one envelope:
/// `{"error": "...", "message": "...", "fields": {...}}`.
///
/// Screens depend on this type, never on Dio or a status code — it is half of
/// what the [Backend] seam is for.
class ApiException implements Exception {
  ApiException(this.statusCode, this.error, this.message, this.fields);

  final int statusCode;
  final String error;
  final String? message;
  final Map<String, String> fields; // present only on validation failures

  /// The server boots and serves /health even when Postgres is unreachable, so
  /// the app can be reachable while every catalogue call fails.
  bool get isRetryable => statusCode == 503 || statusCode >= 500;
  bool get isValidation => statusCode == 422 && fields.isNotEmpty;
  bool get isUnauthenticated => statusCode == 401;
  bool get isForbidden => statusCode == 403;

  /// An order you may not see returns 404, not 403 — order numbers are
  /// sequential and therefore guessable.
  bool get isNotFound => statusCode == 404;

  /// An illegal status transition, or a second driver accepting an offer that
  /// is already taken. **A normal outcome, not something to log loudly.**
  bool get isConflict => statusCode == 409;

  /// The server writes `order_rejected` messages for a human to read — show
  /// [message] verbatim rather than paraphrasing it.
  bool get isOrderRejected => error == 'order_rejected';

  /// An override's authorization code was wrong (403). The device's own
  /// sign-in is fine: never treat this as signed out.
  bool get isInvalidAuthorizationCode => error == 'invalid_authorization_code';

  /// Too many wrong codes in a row; the message says how long to wait.
  bool get isTooManyAttempts =>
      statusCode == 429 || error == 'too_many_attempts';

  /// Transport-level failure: no response at all.
  bool get isOffline => statusCode == 0;

  /// Whether replaying this is worth trying. A 409 or a 422 will never succeed
  /// on retry; a 5xx or a dropped connection might. The sync queue reads this
  /// to decide between waiting and stopping, so getting it wrong either spins
  /// forever or discards a sale.
  bool get isTransient => isOffline || isRetryable;

  factory ApiException.fromResponse(Response<dynamic> res) {
    final body = res.data;
    if (body is Map) {
      return ApiException(
        res.statusCode ?? 0,
        body['error'] as String? ?? 'unknown_error',
        body['message'] as String?,
        (body['fields'] as Map?)?.map(
              (k, v) => MapEntry(k.toString(), v.toString()),
            ) ??
            const {},
      );
    }
    return ApiException(
      res.statusCode ?? 0,
      'unknown_error',
      'Something went wrong.',
      const {},
    );
  }

  factory ApiException.offline([Object? cause]) => ApiException(
    0,
    'network_unreachable',
    'No connection to the server.',
    const {},
  );

  /// A message to put in front of the person running the till.
  ///
  /// Deliberately blunter than the customer app's equivalent: an operator
  /// needs to know whether to retry, wait, or call someone, and a soothing
  /// phrase costs them that.
  String get displayMessage {
    if (isOffline) return 'No connection to the server.';
    if (statusCode == 503) return 'The server is not answering. Try again.';
    // **Not every 401 is a session that ran out.** The access-code route
    // answers a wrong four digits with 401 and the sentence "that code does
    // not open this till", which is exactly what somebody at a counter needs -
    // and this replaced it with "Signed out", sending them to look for a
    // sign-in screen instead of retyping the code.
    //
    // Keyed on the error CODE rather than the status: `unauthenticated` is
    // what requireAuth emits when the token is missing or dead, and that is
    // the only case where the session is really the problem.
    if (isUnauthenticated) {
      if (error == 'unauthenticated' || (message ?? '').isEmpty) {
        return 'Signed out. Sign in again to continue.';
      }
      return message!;
    }
    // A wrong authorization code is a 403 too, but it's about the code that
    // was typed, not this account, and the server's sentence says what to do.
    if (isInvalidAuthorizationCode && (message ?? '').isNotEmpty) {
      return message!;
    }
    // A module switched off on this deployment is not this account's fault,
    // and "cannot do that" sent an owner looking for a permission to fix.
    if (error == 'module_not_enabled') {
      return 'That part of the app isn\'t switched on for this business yet.';
    }
    if (isForbidden) return 'This account cannot do that.';
    if (isNotFound) return 'Not found.';
    if (message != null && message!.isNotEmpty) return message!;
    return 'Something went wrong.';
  }

  @override
  String toString() => 'ApiException($statusCode, $error, $message, $fields)';
}
