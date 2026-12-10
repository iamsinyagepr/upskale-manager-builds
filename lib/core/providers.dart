import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/auth/password_session.dart';
import '../models/catalogue.dart';
import '../models/roles.dart';
import 'backend/api_exception.dart';
import 'backend/auth_token.dart';
import 'backend/backend.dart';
import 'backend/demo/demo_backend.dart';
import 'backend/tiptap/tiptap_backend.dart';
import 'config/app_config.dart';
import 'edition.dart';
import 'security/hardening.dart';

/// Overridden in `main()` once the real instance has loaded.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('sharedPreferencesProvider not overridden'),
);

/// What this installation is pointed at, and the only writer of it.
///
/// Every state it holds has been through [AppConfig.forEdition], so the driver
/// app is always a driver's phone and the manager app never is — whatever was
/// stored, and whatever a caller asks for.
class AppConfigController extends StateNotifier<AppConfig> {
  AppConfigController(this._prefs, {AppEdition? edition})
    : _edition = edition ?? AppEdition.current,
      super(AppConfig.read(_prefs).forEdition(edition ?? AppEdition.current));

  final SharedPreferences _prefs;
  final AppEdition _edition;

  @override
  set state(AppConfig value) => super.state = value.forEdition(_edition);

  Future<void> setBaseUrl(String baseUrl, {String? merchantName}) async {
    // Changing the backend invalidates the store binding along with it — a
    // store id from one deployment means nothing in another, and carrying it
    // over produces a till bound to a store that does not exist.
    state = state.copyWith(
      baseUrl: AppConfig.normalise(baseUrl),
      merchantName: merchantName,
      clearStore: true,
    );
    await state.write(_prefs);
  }

  /// What the server picker calls once an instance is tapped.
  ///
  /// The same effect as [setBaseUrl], plus marking the choice as deliberate —
  /// see [AppConfig.serverChosen] for why that bit exists at all.
  Future<void> chooseServer(String baseUrl, {String? merchantName}) async {
    state = state.copyWith(
      baseUrl: AppConfig.normalise(baseUrl),
      merchantName: merchantName,
      serverChosen: true,
      clearStore: true,
    );
    await state.write(_prefs);
  }

  /// What this device is for. Also clears the store binding, because a device
  /// changing job is a device being set up again - a counter that becomes a
  /// kitchen screen should not keep a till's shop by accident.
  Future<void> setDeviceRole(DeviceRole role) async {
    state = state.copyWith(deviceRole: role, clearStore: true);
    await state.write(_prefs);
  }

  /// Puts the device back to the setup question.
  ///
  /// Clears the store binding with it, for the same reason setDeviceRole does:
  /// a device changing job is a device being set up again.
  Future<void> clearDeviceRole() async {
    state = state.copyWith(clearDeviceRole: true, clearStore: true);
    await state.write(_prefs);
  }

  Future<void> setStore(String storeId) async {
    state = state.copyWith(storeId: storeId);
    await state.write(_prefs);
  }

  Future<void> clearStore() async {
    state = state.copyWith(clearStore: true);
    await state.write(_prefs);
  }

  Future<void> setDemoMode(bool demo) async {
    state = state.copyWith(demoMode: demo, clearStore: true);
    await state.write(_prefs);
  }
}

final appConfigProvider = StateNotifierProvider<AppConfigController, AppConfig>(
  (ref) => AppConfigController(ref.watch(sharedPreferencesProvider)),
);

/// The credential this session has.
///
/// One kind reaches the server from this app: a session it issued to an account
/// an operator created with a password. Firebase authenticates customers, and
/// the customer app is where that happens — nothing here holds a Google
/// credential, so there is no second token to choose between.
final authTokenProvider = Provider<AuthTokenProvider>(
  (ref) => SessionTokenProvider(ref.watch(passwordSessionProvider)),
);

/// Whether anybody is signed in. What the gate opens on.
///
/// **Expiry counts.** This used to test the session for null alone, and a
/// session that had run out is not null - it is a stored object whose token
/// every call rejects. The gate therefore stayed open on a device where
/// nothing worked: the till showed its keypad, every request came back 401,
/// and because the gate was satisfied there was no route to the sign-in screen
/// to fix it. A shift token expires at the end of the trading day, so this was
/// a device stranded every morning.
///
/// SessionTokenProvider already refuses to send an expired token. The two
/// agree about what "signed in" means.
final signedInProvider = Provider<bool>((ref) {
  final session = ref.watch(passwordSessionProvider);
  return session != null && !session.isExpired;
});

/// **The seam, resolved.** Everything above this line asks for [Backend] and
/// gets whichever implementation the configuration calls for.
///
/// Watching [appConfigProvider] rather than reading it means pointing the app
/// at a different backend rebuilds the client, and every dependent provider
/// with it — which is what makes the configuration screen take effect without
/// a restart.
final backendProvider = Provider<Backend>((ref) {
  final config = ref.watch(appConfigProvider);
  if (config.demoMode) {
    final demo = DemoBackend();
    ref.onDispose(demo.dispose);
    return demo;
  }
  return TipTapBackend.forBaseUrl(config.baseUrl, ref.watch(authTokenProvider));
});

/// Reachability, for the bootstrap gate: a backend that is merely waking up
/// should show a retry rather than an empty dashboard.
final healthProvider = FutureProvider<bool>(
  (ref) => ref.watch(backendProvider).health(),
);

/// Whether the last successful [rolesProvider] resolution came from the
/// local cache rather than a live call — a side channel rather than part of
/// [Roles] itself, so the many places that already read
/// `rolesProvider.valueOrNull` do not need to change shape to learn this.
final rolesAreStaleProvider = StateProvider<bool>((ref) => false);

/// Whether the session this device is currently using was adopted from
/// [OfflineCodeCache] rather than a live sign-in — see staff_code_screen.dart
/// and access_code_screen.dart. A screen offering something that needs the
/// server to check a permission or a limit in real time (not just replay a
/// token) should watch this and refuse while it's true and the device is
/// still offline.
///
/// Cleared here rather than only where it's set: the first live call that
/// actually succeeds — [rolesProvider] resolving normally — is proof the
/// connection (and the credential) are both good again, which is a more
/// reliable "we're back" signal than waiting for whichever screen happens
/// to make the next request.
final offlineAdoptedProvider = StateProvider<bool>((ref) => false);

/// The code from the last `upskalemanager://pair/<CODE>` link this app was
/// opened or resumed with — see main.dart, which is the only writer, and
/// device_pairing_screen.dart, which is the only reader. Cleared by whoever
/// consumes it, so a link is never replayed once acted on (or ignored because
/// the device wasn't on the pairing screen when it arrived).
final pendingPairingCodeProvider = StateProvider<String?>((ref) => null);

/// The same, for Upskale Driver: a join code from an
/// `upskaledriver://join/<code>` link, read by DriverJoinScreen.
final pendingJoinCodeProvider = StateProvider<String?>((ref) => null);

const _rolesCacheKey = 'onln.roles_cache';

/// How long a cached [Roles] answer is trusted for while offline — see
/// NOTES.md: "cache till credentials for at least a week."
const _rolesCacheMaxAge = Duration(days: 7);

/// Where the roles cache is kept: one place (plain), or per server and person
/// (hardened, M-S02), so a transient failure never answers with another
/// account's or another server's roles.
String _rolesKey(Ref ref) {
  if (ref.watch(secretStoreProvider) == null) return _rolesCacheKey;
  final origin = originOf(
    ref.watch(appConfigProvider.select((c) => c.baseUrl)),
  );
  final user = ref.watch(passwordSessionProvider)?.userId ?? '';
  return '$_rolesCacheKey:$origin:$user';
}

Roles? _readCachedRoles(SharedPreferences prefs, String key) {
  final raw = prefs.getString(key);
  if (raw == null) return null;
  try {
    final j = jsonDecode(raw) as Map<String, dynamic>;
    final cachedAt = DateTime.tryParse(j['cached_at'] as String? ?? '');
    if (cachedAt == null ||
        DateTime.now().difference(cachedAt) > _rolesCacheMaxAge) {
      return null;
    }
    return Roles.fromJson(j['roles'] as Map<String, dynamic>);
  } catch (_) {
    // A cache entry that cannot be read is the same as no cache.
    return null;
  }
}

/// **The app's first authenticated call**, and what decides which surfaces the
/// shell offers.
///
/// Keyed on who is signed in, so signing out and back in as somebody else
/// re-resolves rather than showing the previous person's stores.
///
/// **Falls back to a cached answer when offline.** [PasswordSession] already
/// survives weeks on a device with no network call to check it, but until
/// this fell back to a cache, that cached session was useless the moment the
/// till lost its connection: this call is live-only, and `app_gate.dart`
/// takes any failure here to a hard error screen. A cache younger than a
/// week now stands in for a *transient* failure — [ApiException.isTransient]
/// — only; an actual 401/403 (a genuinely revoked account) still surfaces
/// normally rather than being papered over by yesterday's answer.
final rolesProvider = FutureProvider<Roles>((ref) async {
  // Watched, not read: signing in must re-resolve roles, and nothing else
  // would tell this provider that it happened.
  ref.watch(passwordSessionProvider);
  final prefs = ref.watch(sharedPreferencesProvider);
  final rolesKey = _rolesKey(ref);

  try {
    final roles = await ref.watch(backendProvider).roles();
    await prefs.setString(
      rolesKey,
      jsonEncode({
        'roles': roles.toJson(),
        'cached_at': DateTime.now().toIso8601String(),
      }),
    );
    ref.read(rolesAreStaleProvider.notifier).state = false;
    ref.read(offlineAdoptedProvider.notifier).state = false;
    return roles;
  } catch (error) {
    if (error is ApiException && error.isTransient) {
      final cached = _readCachedRoles(prefs, rolesKey);
      if (cached != null) {
        ref.read(rolesAreStaleProvider.notifier).state = true;
        return cached;
      }
    }
    rethrow;
  }
});

/// The store this session is working on.
///
/// A user may staff several — the `store_staff` primary key is the (store,
/// user) pair — so this is a choice, persisted in [AppConfig] so a till does
/// not ask again every morning. It falls back to the only membership when there
/// is exactly one, because asking someone to choose from a list of one is a
/// screen that exists for the developer's convenience.
/// The current store's own record — logo, address, whatever [StaffMembership]
/// does not carry. Kept separate from it: a membership is a role at a store,
/// resolved from `/me/roles`, and does not need every field the store screen
/// or a receipt does.
final storeDetailProvider = FutureProvider.family<Store, String>(
  (ref, storeId) => ref.watch(backendProvider).store(storeId),
);

/// Whether a kitchen heartbeat has arrived recently enough to mean somebody
/// is actually there — see Backend.kitchenPresence. Watched by the checkout
/// sheet to decide whether "Send to kitchen" means anything; a loading or
/// failed check reads as false there (fail closed — see checkout_sheet.dart).
final kitchenActiveProvider = FutureProvider.family<bool, String>(
  (ref, storeId) => ref.watch(backendProvider).kitchenPresence(storeId),
);

final activeStoreProvider = Provider<StaffMembership?>((ref) {
  final roles = ref.watch(rolesProvider).valueOrNull;
  if (roles == null || roles.stores.isEmpty) return null;

  // Only an account whose work already spans more than one shop — an admin
  // grant, or a coordinator watching several queues — may actively choose
  // which one this device is bound to. Anyone else works exactly one store
  // as far as this device is concerned, however many they're technically
  // listed against.
  if (!roles.isAdmin && !roles.isCoordinator) return roles.stores.first;

  final chosen = ref.watch(appConfigProvider).storeId;
  if (chosen != null) {
    final match = roles.storeById(chosen);
    if (match != null) return match;
  }
  return roles.stores.length == 1 ? roles.stores.first : null;
});
