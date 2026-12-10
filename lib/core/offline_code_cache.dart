import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/shift.dart';
import 'security/hardening.dart';

/// Remembers the last several access codes that worked, so a kitchen screen
/// or a counter can still be unlocked without a network call — see
/// NOTES.md: "temporarily store the authorization code locally... whenever
/// network is restored, check the authorization code if it is valid."
///
/// **Only ever writes on a call that already succeeded live.** This is not a
/// PIN store somebody could try codes against — it is a memory of "this
/// exact code worked, here, within the last week," which is why [find]
/// takes both the store and the code rather than just the code.
///
/// A cached entry replays the *session* that code produced last time, not
/// the code's validity itself — there is no way to check server-side
/// revocation while offline, which is why an offline-adopted session is
/// worth marking (see `rolesAreStaleProvider`'s sibling flag in
/// providers.dart) rather than treated as equivalent to a fresh one.
///
/// **Hardened** ([hardenedStorage], via [OfflineCodeCache.of]): the cache lives
/// in secure storage, one per server, and a code is kept only as a keyed hash
/// ([codeDigest]), never as typed. A plain cache from before is converted on
/// first use and removed from preferences.
class OfflineCodeCache {
  OfflineCodeCache(this._prefs) : _secrets = null, _origin = null;

  OfflineCodeCache._hardened(this._prefs, SecretStore secrets, String origin)
    : _secrets = secrets,
      _origin = origin;

  /// The cache to use: hardened when [secrets] is given (hardened builds),
  /// the plain one otherwise. [baseUrl] is the configured server.
  factory OfflineCodeCache.of(SharedPreferences prefs, SecretStore? secrets, String baseUrl) =>
      secrets == null ? OfflineCodeCache(prefs) : OfflineCodeCache._hardened(prefs, secrets, originOf(baseUrl));

  final SharedPreferences _prefs;
  final SecretStore? _secrets;
  final String? _origin;

  static const _key = 'onln.offline_codes';

  String get _secretKey => 'offline_codes:$_origin';

  /// How an entry identifies its code: the code itself (plain), or its keyed
  /// hash for this server and store (hardened).
  bool _matches(Map<String, dynamic> e, String storeId, String code) {
    if (e['store_id'] != storeId) return false;
    final secrets = _secrets;
    if (secrets == null) return e['code'] == code;
    return e['code_digest'] == codeDigest(deviceCodeKey(secrets), _origin!, storeId, code);
  }

  /// Capped rather than unbounded: a till only ever needs to recall the
  /// handful of people who actually work there, not every code ever typed.
  static const _maxEntries = 20;

  /// How long a remembered code stays usable offline — see NOTES.md's "at
  /// least a week."
  static const maxAge = Duration(days: 7);

  List<Map<String, dynamic>> _decode(String? raw) {
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  List<Map<String, dynamic>> _read() {
    final secrets = _secrets;
    if (secrets == null) return _decode(_prefs.getString(_key));
    _migrate(secrets);
    return _decode(secrets.read(_secretKey));
  }

  Future<void> _write(List<Map<String, dynamic>> entries) {
    final secrets = _secrets;
    return secrets == null
        ? _prefs.setString(_key, jsonEncode(entries))
        : secrets.write(_secretKey, jsonEncode(entries));
  }

  /// The first hardened use: the plain cache (raw codes) becomes hashed
  /// entries in secure storage, for the server configured now, and leaves
  /// preferences.
  void _migrate(SecretStore secrets) {
    final old = _decode(_prefs.getString(_key));
    if (old.isEmpty && _prefs.getString(_key) == null) return;
    final key = deviceCodeKey(secrets);
    final converted = [
      for (final e in old)
        if (e['store_id'] is String && e['code'] is String)
          {
            'store_id': e['store_id'],
            'code_digest': codeDigest(key, _origin!, e['store_id'] as String, e['code'] as String),
            'session': e['session'],
            'cached_at': e['cached_at'],
          },
    ];
    final existing = _decode(secrets.read(_secretKey));
    unawaited(secrets.write(_secretKey, jsonEncode([...converted, ...existing].take(_maxEntries).toList())));
    unawaited(_prefs.remove(_key));
  }

  /// Records a code that just worked live. Replaces any existing entry for
  /// the same (store, code) pair rather than duplicating it.
  Future<void> remember(String storeId, String code, StaffSession session) async {
    final secrets = _secrets;
    final entries = _read()..removeWhere((e) => _matches(e, storeId, code));
    entries.insert(0, {
      'store_id': storeId,
      if (secrets == null)
        'code': code
      else
        'code_digest': codeDigest(deviceCodeKey(secrets), _origin!, storeId, code),
      'session': {
        'token': session.token,
        'expires_at': session.expiresAt.toIso8601String(),
        'user_id': session.userId,
        'name': session.name,
      },
      'cached_at': DateTime.now().toIso8601String(),
    });
    if (entries.length > _maxEntries) {
      entries.removeRange(_maxEntries, entries.length);
    }
    await _write(entries);
  }

  /// The session [code] produced last time it worked at [storeId], if it's
  /// still within [maxAge] and its own token hasn't separately expired.
  /// Null for anything else — an unknown code, a stale one, or a corrupt
  /// entry all read the same way a till has no use for telling apart.
  StaffSession? find(String storeId, String code) {
    for (final e in _read()) {
      if (!_matches(e, storeId, code)) continue;

      final cachedAt = DateTime.tryParse(e['cached_at'] as String? ?? '');
      if (cachedAt == null || DateTime.now().difference(cachedAt) > maxAge) {
        return null;
      }

      final session = StaffSession.fromJson(
        (e['session'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
      if (session.expiresAt.isBefore(DateTime.now())) return null;
      return session;
    }
    return null;
  }
}
