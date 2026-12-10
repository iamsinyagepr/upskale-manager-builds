import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/roles.dart';
import '../../widgets/page_body.dart';
import 'shell_destination.dart';
import '../../core/config/app_config.dart';
import '../../core/edition.dart';

/// What this device is being used as right now.
///
/// **A layout, never a permission.** The server decides what a credential
/// opens; `GET /me/roles` is still the only thing that grants anything, and
/// picking `owner` here does not make anybody an administrator. What this
/// chooses is which of the surfaces somebody ALREADY has should be in front of
/// them — because one person is frequently several of these at once, and a
/// till that also shows a driver's job list is a till with a wrong button on
/// it.
///
/// It is asked at launch because it is a fact about the shift, not about the
/// account: the same phone is a driver's on Tuesday and the manager's on
/// Saturday, and the same tablet is a till all week.
enum AppMode {
  staff('On the till', 'Take orders, sell, and cash up.', Icons.point_of_sale),
  driver(
    'Driving',
    'Take delivery offers and run jobs.',
    Icons.delivery_dining,
  ),
  owner(
    'Managing',
    'Orders, stock, and Tillset for everything else.',
    Icons.tune,
  ),

  /// Several shops' queues and none of their tills.
  ///
  /// For shops with no device of their own: one person moves each order along
  /// until a driver takes it, after which the order is the driver's.
  coordinator(
    'Coordinating',
    'Work the order queues for several stores.',
    Icons.headset_mic_outlined,
  ),

  /// The tickets, and nothing that involves money.
  kitchen(
    'In the kitchen',
    'Cook the tickets as they come in.',
    Icons.soup_kitchen,
  );

  const AppMode(this.label, this.detail, this.icon);

  final String label;
  final String detail;
  final IconData icon;

  /// Which module this mode needs turned on, besides the role itself — see
  /// Roles.modules and live-upskale-labs' requireModule, which enforces the
  /// same mapping server-side. Staff/coordinator/kitchen all need till: none
  /// of the three touch anything outside a store's day-to-day operation, the
  /// same reasoning that put shifts, terminals and the order feed behind
  /// till on the server.
  String get requiredModule => switch (this) {
    AppMode.staff => 'till',
    AppMode.coordinator => 'till',
    AppMode.kitchen => 'till',
    AppMode.driver => 'driver',
    AppMode.owner => 'manager',
  };

  /// Whether these roles include this mode. A mode nobody can use is never
  /// offered, which is what keeps the chooser from being a list of ways to
  /// reach an empty screen.
  ///
  /// **Two different reasons a mode can be unavailable**, both checked here
  /// rather than at the call sites: no role for it at all, or a role that is
  /// granted but whose module this deployment has not bought. A caller that
  /// only checked the role would offer a mode whose every route 403s the
  /// moment it is opened.
  ///
  /// A third: the mode belongs to another app. The till and the owner's
  /// screens are Upskale Manager's, and the kitchen, coordinating and driving
  /// each have an app of their own — see [AppEdition]. [grantedTo] is the
  /// same question without that, for telling somebody they opened the wrong
  /// app.
  bool availableTo(Roles roles, {AppEdition? edition}) =>
      inEdition(edition ?? AppEdition.current) && grantedTo(roles);

  /// Whether this build of the app has this mode at all.
  bool inEdition(AppEdition edition) => edition == this.edition;

  /// The app this mode is in.
  AppEdition get edition => switch (this) {
    AppMode.staff || AppMode.owner => AppEdition.manager,
    AppMode.kitchen => AppEdition.kitchen,
    AppMode.coordinator => AppEdition.coordinator,
    AppMode.driver => AppEdition.driver,
  };

  /// Whether the account has the role and the module, whichever app it is in.
  bool grantedTo(Roles roles) {
    final hasRole = switch (this) {
      AppMode.staff => roles.isStaff,
      AppMode.driver => roles.isDriver,
      AppMode.owner => roles.isAdmin,
      AppMode.coordinator => roles.isCoordinator,
      AppMode.kitchen => roles.isKitchen,
    };
    // Absent key means an older server or a fixture built without modules —
    // see Roles.modules — and both mean "treat it as enabled".
    return hasRole && (roles.modules[requiredModule] ?? true);
  }

  /// Which destinations this mode shows, narrowed from what the roles allow.
  ///
  /// Account is always last and always present: it is how somebody changes
  /// mode, changes store, or signs out, and a mode with no way out of it is a
  /// trap.
  List<ShellDestination> destinations(Roles roles) {
    final all = destinationsFor(roles);
    final keep = switch (this) {
      AppMode.staff => const {
        ShellDestination.orders,
        ShellDestination.sell,
        ShellDestination.menu,
      },
      AppMode.driver => const {ShellDestination.jobs},
      AppMode.owner => const {
        ShellDestination.orders,
        ShellDestination.menu,
        ShellDestination.stock,
        ShellDestination.tills,
        ShellDestination.console,
      },
      // **Orders and nothing else.** No sell, no cash-up, no card machine: a
      // coordinator is not at a counter, and a till that cannot be reconciled
      // against a drawer nobody is standing at is worse than no till at all.
      AppMode.coordinator => const {
        ShellDestination.orders,
        ShellDestination.shops,
      },
      // **The board and nothing else.** Not even the order queue: it shows
      // customers and money, and a kitchen that can read a total is a kitchen
      // somebody asks to read one out.
      AppMode.kitchen => const {ShellDestination.kitchen},
    };

    final out = [
      for (final d in all)
        if (keep.contains(d)) d,
    ];
    out.add(ShellDestination.account);
    return out;
  }
}

/// The chosen mode, remembered across a restart.
///
/// Persisted rather than asked every launch: a till that demands an answer
/// every time the tablet is picked up is a till that gets the answer tapped
/// through without reading. It is cleared on sign-out, which is when the
/// question genuinely becomes open again.
class AppModeController extends StateNotifier<AppMode?> {
  AppModeController(this._prefs) : super(null) {
    final raw = _prefs.getString(_key);
    if (raw == null) return;
    for (final mode in AppMode.values) {
      if (mode.name == raw) state = mode;
    }
  }

  final SharedPreferences _prefs;
  static const _key = 'onln.mode';

  Future<void> choose(AppMode mode) async {
    await _prefs.setString(_key, mode.name);
    state = mode;
  }

  Future<void> clear() async {
    await _prefs.remove(_key);
    state = null;
  }
}

final appModeProvider = StateNotifierProvider<AppModeController, AppMode?>(
  (ref) => AppModeController(ref.watch(sharedPreferencesProvider)),
);

/// The mode this session is actually in.
///
/// Resolves the stored choice against what the account can do, so a mode that
/// was chosen and then revoked falls back rather than rendering a rail of
/// buttons that all 403. With exactly one mode available there is nothing to
/// ask, and it is chosen silently.
/// The mode a device's job implies, where it implies one.
///
/// **A room does not need asking twice.** A till is a till and a kitchen screen
/// is a kitchen screen; putting a mode chooser in front of somebody standing at
/// one asks about something the device already knows. A manager's device is a
/// person rather than a room and keeps the choice, because one person really is
/// often a cashier and a driver and the owner.
///
/// Still resolved against the account: an implied mode the signed-in person
/// cannot use falls through to whatever they can, rather than stranding them on
/// a surface they have no permission for.
extension DeviceModes on DeviceRole {
  AppMode? get impliedMode => switch (this) {
    DeviceRole.counter => AppMode.staff,
    DeviceRole.kitchen => AppMode.kitchen,
    DeviceRole.coordinator => AppMode.coordinator,
    DeviceRole.driver => AppMode.driver,
    DeviceRole.manager => null,
  };
}

/// The mode this device is in — the one answer, for everybody who asks.
///
/// **Two places used to work this out separately and disagreed.** The gate
/// resolved it through the device's job; the account screen resolved it from
/// the stored choice alone, which on a till is null because nobody was ever
/// asked. For anybody with a single role that came to the same thing, so it
/// looked right. For a cashier who was also a driver — or an owner standing at
/// their own counter — the gate said `staff` and put the till in front of
/// them while Account said "not set" and hid everything behind it, including
/// the cash-up. That is the only way off a till, so the effect was a shift
/// nobody could hand over.
///
/// Anything that needs to know what this device is showing asks here.
AppMode? deviceMode(WidgetRef ref, Roles roles) => resolveMode(
  ref.watch(appConfigProvider).deviceRole?.impliedMode ??
      ref.watch(appModeProvider),
  roles,
);

AppMode? resolveMode(AppMode? chosen, Roles roles, {AppEdition? edition}) {
  final available = [
    for (final mode in AppMode.values)
      if (mode.availableTo(roles, edition: edition)) mode,
  ];

  if (available.isEmpty) return null;
  if (available.length == 1) return available.first;
  if (chosen != null && chosen.availableTo(roles, edition: edition)) {
    return chosen;
  }
  return null;
}

/// The launch question.
class ModeChooser extends ConsumerWidget {
  const ModeChooser({super.key, required this.roles});

  final Roles roles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final available = [
      for (final mode in AppMode.values)
        if (mode.availableTo(roles)) mode,
    ];

    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        child: PageBody(
          maxWidth: 520,
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'What are you doing today?',
                textAlign: TextAlign.center,
                style: AppText.title.copyWith(color: palette.text),
              ),
              const SizedBox(height: 6),
              Text(
                'You can change this from your account at any time.',
                textAlign: TextAlign.center,
                style: AppText.micro.copyWith(color: palette.text2),
              ),
              const SizedBox(height: 22),
              for (final mode in available)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: InkWell(
                    onTap: () =>
                        ref.read(appModeProvider.notifier).choose(mode),
                    borderRadius: BorderRadius.circular(15),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: palette.card,
                        border: palette.edge,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Row(
                        children: [
                          Icon(mode.icon, color: AppColors.primary, size: 26),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  mode.label,
                                  style: AppText.bodyStrong.copyWith(
                                    color: palette.text,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  mode.detail,
                                  style: AppText.micro.copyWith(
                                    color: palette.text2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right, color: palette.text2),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
