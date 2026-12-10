import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Hardened storage for credentials and per-server separation
/// (MANAGER_APP_REPORT.md M-S01, M-S02). **Off unless the app is built with
///
///   flutter build apk --dart-define=MANAGER_HARDENED_STORAGE=true
///
/// so a build without it stores and reads exactly as it always has.** It's
/// meant to be switched on once every till in production runs a build that
/// has this code: the first hardened start moves what it finds into the new
/// places (see the callers' migrations), and there's no going back to an
/// older build afterwards without signing in again.
///
/// With it on:
/// - the signed-in session, the offline access-code cache and the credentials
///   a queued shift open/close needs live in the OS's secure storage (Android
///   Keystore, iOS Keychain), not plain preferences or the queue's JSON;
/// - access codes are kept only as a keyed hash, never as typed;
/// - the session, the code cache, the roles cache and queued work are tied to
///   the server they came from, so re-pointing a device at another server
///   never sends one server's sales or tokens to the other.
const hardenedStorage = bool.fromEnvironment(
  'MANAGER_HARDENED_STORAGE',
  defaultValue: false,
);

/// Where credentials are kept when [hardenedStorage] is on: the OS's secure
/// storage, read once at start into memory so reads stay synchronous (the
/// session is needed before the first frame), with writes going through.
abstract class SecretStore {
  String? read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);

  /// Every key starting with [prefix] (a server's entries, say).
  Iterable<String> keysWith(String prefix);
}

class SecureSecretStore implements SecretStore {
  SecureSecretStore._(this._storage, this._values);

  final FlutterSecureStorage _storage;
  final Map<String, String> _values;

  static const _options = FlutterSecureStorage(
    // Not restored onto another device from a backup: a credential belongs
    // to the device it was issued on.
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  static Future<SecureSecretStore> load() async {
    final values = await _options.readAll();
    return SecureSecretStore._(_options, Map.of(values));
  }

  @override
  String? read(String key) => _values[key];

  @override
  Future<void> write(String key, String value) {
    _values[key] = value;
    return _storage.write(key: key, value: value);
  }

  @override
  Future<void> delete(String key) {
    _values.remove(key);
    return _storage.delete(key: key);
  }

  @override
  Iterable<String> keysWith(String prefix) => _values.keys.where((key) => key.startsWith(prefix)).toList();
}

/// For tests, and anywhere a store must exist without a device.
class MemorySecretStore implements SecretStore {
  final Map<String, String> values = {};

  @override
  String? read(String key) => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Iterable<String> keysWith(String prefix) => values.keys.where((key) => key.startsWith(prefix)).toList();
}

/// The secret store when [hardenedStorage] is on (main.dart provides it);
/// null otherwise, and every caller then behaves as it always did.
final secretStoreProvider = Provider<SecretStore?>((ref) => null);

/// A server's identity for keeping its data apart: scheme, host and port,
/// lower-cased. `https://Shop.example.com/` and `https://shop.example.com`
/// are the same server; `http://` and `https://` are not.
String originOf(String baseUrl) {
  final uri = Uri.tryParse(baseUrl.trim());
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return baseUrl.trim().toLowerCase();
  final port = uri.hasPort ? ':${uri.port}' : '';
  return '${uri.scheme.toLowerCase()}://${uri.host.toLowerCase()}$port';
}

const _deviceKeyName = 'device.code_key';

/// The device's own key for hashing access codes, made once and kept in the
/// secret store. A stolen copy of the code cache is then no list of PINs.
/// (A 4–6 digit code is still guessable by someone holding both the cache
/// and this key; the cache's real protection is the secure storage itself.)
List<int> deviceCodeKey(SecretStore secrets) {
  final saved = secrets.read(_deviceKeyName);
  if (saved != null) return base64Decode(saved);
  final random = Random.secure();
  final key = List<int>.generate(32, (_) => random.nextInt(256));
  // Synchronous for the caller (a code is checked as it's typed); the
  // in-memory copy has it at once, the device's storage a moment later.
  unawaited(secrets.write(_deviceKeyName, base64Encode(key)));
  return key;
}

/// The keyed hash an access code is kept as: for this server and store only.
String codeDigest(List<int> key, String origin, String storeId, String code) =>
    Hmac(sha256, key).convert(utf8.encode('$origin\n$storeId\n$code')).toString();
