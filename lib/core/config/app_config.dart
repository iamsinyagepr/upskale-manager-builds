import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../edition.dart';
import '../env.dart';

/// What this particular installation is pointed at.
///
/// The reference React app opened on a screen asking for a pasted Firebase
/// configuration before it would do anything — that is where a deployment got
/// named, and it is the reason one binary could serve more than one merchant.
/// This is the same idea against an HTTP backend: the URL, the store this till
/// is bound to, and the demo switch.
///
/// Persisted, so it survives a restart, and cleared on sign-out of the device
/// rather than of the user — swapping accounts at a till is routine; swapping
/// backends is not.
/// What this device is FOR, decided when it is set up rather than by whoever
/// picks it up.
///
/// **The reason cashiers do not get passwords.** A counter device is a fixture:
/// it sits on one counter, in one shop, and the only question it ever asks is
/// which member of staff has arrived. Four digits answer that. Requiring an
/// email and a password meant every expired session became a job for whoever
/// holds the admin account - somebody driving to a shop to type a password
/// into a till so a cashier could start their shift.
///
/// The other three are people's devices rather than a room's, and a person with
/// their own phone can hold their own credential.
enum DeviceRole {
  counter,
  kitchen,
  coordinator,
  driver,
  manager;

  static DeviceRole? parse(String? raw) => switch (raw) {
    'counter' => counter,
    'kitchen' => kitchen,
    'coordinator' => coordinator,
    'driver' => driver,
    'manager' => manager,
    _ => null,
  };

  String get label => switch (this) {
    counter => 'Counter till',
    kitchen => 'Kitchen screen',
    coordinator => 'Coordinator',
    driver => 'Driver phone',
    manager => 'Manager or owner',
  };

  String get detail => switch (this) {
    counter =>
      'Stays on one counter. Staff take it over with their access code - no '
          'email, no password, no signing out between shifts.',
    kitchen =>
      'Stays in one kitchen. Cooks unlock it with the same access code they '
          'use at the till - no email, no password.',
    coordinator =>
      'Works the order queue for one or more shops. Signs in with an email '
          'and password, like a driver or manager.',
    driver => 'Takes delivery offers and runs jobs.',
    manager => 'Everything the account is allowed to do.',
  };

  /// Whether this device is taken over with an access code rather than signed
  /// in to.
  ///
  /// **A room, not a person.** A counter and a kitchen screen are both
  /// fixtures used by whoever is on shift, and giving cooks and cashiers
  /// emails and passwords is what made every expired session somebody's
  /// errand. A driver's phone and a manager's device are personal and carry a
  /// personal credential.
  ///
  /// The two take different routes: a counter opens a SHIFT, because it takes
  /// the drawer, and a kitchen only opens a session - one shop has one open
  /// shift, and a kitchen taking that slot would lock the counter out.
  bool get usesAccessCode => this == counter || this == kitchen;

  /// Which shop a device is bound to before anybody signs in.
  ///
  /// Both access-code devices have to know, because that route is per store
  /// and there is no credential to look the shop up from. The personal devices
  /// learn it from the account that signs in.
  bool get needsStoreUpFront => usesAccessCode;

  /// The jobs the setup question offers in this build. The manager app is a
  /// counter or a manager's device; each of the others is one job only, so
  /// it never asks — see [AppEdition].
  static List<DeviceRole> offeredIn(AppEdition edition) => switch (edition) {
    AppEdition.manager => const [counter, manager],
    AppEdition.kitchen => const [kitchen],
    AppEdition.coordinator => const [coordinator],
    AppEdition.driver => const [driver],
  };
}

class AppConfig {
  const AppConfig({
    required this.baseUrl,
    this.merchantName,
    this.storeId,
    this.deviceRole,
    this.demoMode = false,
    this.serverChosen = false,
  });

  /// Scheme and host, no `/api/v1` — the adapter appends its own prefix,
  /// because that path is a fact about TipTap's API rather than about the
  /// merchant.
  final String baseUrl;

  /// What to call this deployment on screen. Cosmetic, and worth having: a
  /// support call that starts "which one are you on?" is a bad start.
  final String? merchantName;

  /// The store this till is bound to, for staff who have more than one. Null
  /// until picked; the picker writes it.
  final String? storeId;

  /// What this device is for. Null on a fresh install, which is what puts the
  /// setup question on screen.
  final DeviceRole? deviceRole;

  /// Fixtures instead of the network. Set by the build flag, or by tapping the
  /// demo option on the configuration screen.
  final bool demoMode;

  /// Whether [baseUrl] was picked deliberately, through the server picker,
  /// rather than left on the shared default a fresh install starts on.
  ///
  /// **The gate cannot tell the two apart any other way.** `baseUrl` always
  /// has a value — [initial] points it at Env.defaultBaseUrl — so "has an
  /// address" cannot be what decides whether this device still owes the
  /// Upskale Labs sign-in and the picker. This is that decision, made once and
  /// remembered.
  final bool serverChosen;

  static const _key = 'onln.config';

  /// The state a fresh install is in: pointed somewhere sensible, bound to
  /// nothing.
  static AppConfig get initial =>
      AppConfig(baseUrl: Env.defaultBaseUrl, demoMode: Env.demoMode);

  bool get hasStore => storeId != null && storeId!.isNotEmpty;

  /// This config as [edition] allows it.
  ///
  /// **A one-job app never asks what the device is**: Upskale Kitchen is a
  /// kitchen screen and Upskale Driver a driver's phone, so the role is
  /// pinned and the question never shows (a kitchen screen still picks its
  /// shop). The manager app no longer offers those jobs at all, so an install
  /// that was set up as one before the split goes back to the setup question
  /// rather than opening on a surface this app no longer has.
  AppConfig forEdition(AppEdition edition) {
    final offered = DeviceRole.offeredIn(edition);
    if (deviceRole != null && offered.contains(deviceRole)) return this;
    if (offered.length == 1) {
      return copyWith(deviceRole: offered.single, clearStore: true);
    }
    if (deviceRole == null) return this;
    return copyWith(clearDeviceRole: true, clearStore: true);
  }

  /// Whether this device is set up enough to be used.
  bool get isConfigured =>
      deviceRole != null && (!deviceRole!.needsStoreUpFront || hasStore);

  AppConfig copyWith({
    String? baseUrl,
    String? merchantName,
    String? storeId,
    DeviceRole? deviceRole,
    bool? demoMode,
    bool? serverChosen,
    bool clearStore = false,
    bool clearDeviceRole = false,
  }) => AppConfig(
    baseUrl: baseUrl ?? this.baseUrl,
    merchantName: merchantName ?? this.merchantName,
    storeId: clearStore ? null : (storeId ?? this.storeId),
    deviceRole: clearDeviceRole ? null : (deviceRole ?? this.deviceRole),
    demoMode: demoMode ?? this.demoMode,
    serverChosen: serverChosen ?? this.serverChosen,
  );

  Map<String, dynamic> toJson() => {
    'base_url': baseUrl,
    'merchant_name': merchantName,
    'store_id': storeId,
    'device_role': deviceRole?.name,
    'demo_mode': demoMode,
    'server_chosen': serverChosen,
  };

  factory AppConfig.fromJson(Map<String, dynamic> j) => AppConfig(
    baseUrl: j['base_url'] as String? ?? Env.defaultBaseUrl,
    merchantName: j['merchant_name'] as String?,
    storeId: j['store_id'] as String?,
    // Null for anything installed before device roles existed, which puts the
    // setup question in front of it once and never again.
    deviceRole: DeviceRole.parse(j['device_role'] as String?),
    demoMode: j['demo_mode'] as bool? ?? Env.demoMode,
    // False for anything installed before the server picker existed, which
    // puts the Upskale Labs sign-in in front of it once and never again.
    serverChosen: j['server_chosen'] as bool? ?? false,
  );

  static AppConfig read(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return initial;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return AppConfig.fromJson(decoded);
    } on FormatException {
      // A corrupted preference is not worth failing a launch over — a till
      // that will not open because of a bad string is worse than one that
      // asks to be configured again.
    }
    return initial;
  }

  Future<void> write(SharedPreferences prefs) =>
      prefs.setString(_key, jsonEncode(toJson()));

  /// Whether [candidate] is something the HTTP client can be pointed at.
  ///
  /// Deliberately shallow: an unreachable host is not a malformed one, and the
  /// configuration screen finds that out by calling `/health` rather than by
  /// guessing from the string.
  static String? validate(String candidate) {
    final trimmed = candidate.trim();
    if (trimmed.isEmpty) return 'Enter the address of your backend.';

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.isAbsolute) {
      return 'That is not a full address. Include https://';
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return 'The address must start with http:// or https://';
    }
    if (uri.host.isEmpty) return 'That address has no host.';
    return null;
  }

  /// Trailing slashes are the difference between `/api/v1/stores` and
  /// `//api/v1/stores`, and only one of those resolves.
  static String normalise(String candidate) {
    var trimmed = candidate.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }
}
