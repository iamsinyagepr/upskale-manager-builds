/// Supplies the `Authorization: Bearer <token>` on every authenticated call.
///
/// **Unlike the customer app, nothing here is public.** The catalogue reads are
/// open on TipTap's API, but a manager app has no screen that should work
/// without a credential — so the adapter authenticates everything and this is
/// never optional.
///
/// The token is a session this backend issued to an account an operator created
/// with a password. Firebase authenticates customers; nothing in this app holds
/// a Google credential.
abstract interface class AuthTokenProvider {
  /// Called before EVERY request rather than cached.
  ///
  /// A session can expire between two taps, and the implementation withholds
  /// an expired one — so asking each time is what makes the app notice, rather
  /// than sending a token every call rejects.
  Future<String?> idToken();

  /// A stable identifier for whoever is signed in, for scoping local state —
  /// the parked baskets and the sync queue belong to an account, not to a
  /// device.
  Future<String?> uid();

  /// Whether anyone is signed in at all.
  Future<bool> get isSignedIn;
}
