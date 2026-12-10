import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/providers.dart';
import '../../core/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../models/roles.dart';
import '../account/account_screen.dart';
import '../admin/admin_controller.dart';
import '../admin/admin_screen.dart';
import '../cashback/cashback_screen.dart';
import '../catalogue/catalogue_screen.dart';
import '../console/console_screen.dart';
import '../tills/tills_screen.dart';
import '../driver/jobs_controller.dart';
import '../driver/jobs_screen.dart';
import '../notifications/push_controller.dart';
import '../orders/incoming_order.dart';
import '../orders/orders_controller.dart';
import '../orders/orders_screen.dart';
import '../pos/pos_screen.dart';
import '../shift/access_code_screen.dart';
import '../shift/shift_controller.dart';
import 'app_mode.dart';
import 'shell_destination.dart';
import '../orders/coordinator_orders_screen.dart';
import '../orders/coordinator_shops_screen.dart';
import '../kitchen/kitchen_screen.dart';

/// Which destination is on screen.
final shellDestinationProvider = StateProvider<ShellDestination?>(
  (ref) => null,
);

/// Where the console was opened from: closing it goes back there.
final consoleOpenedFromProvider = StateProvider<ShellDestination?>(
  (ref) => null,
);

/// The frame every screen sits in — `DashWrapper.tsx`.
///
/// A row on a tablet with an 80px rail down the left; a `column-reverse` on a
/// phone, which puts the same entries along the bottom.
///
/// Still not a `NavigationBar` or a `NavigationRail`: those bring Material's
/// own selected-indicator language — a pill behind the icon, a label under it,
/// its own spacing — none of which belongs beside the rest of this app. The
/// current destination is marked by colouring its icon `primary`, and nothing
/// else.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.roles, required this.mode});

  final Roles roles;

  /// What this device is being used as. Chooses the rail; grants nothing.
  final AppMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final r = Responsive.of(context);
    // Narrowed by what this device is being used as, not only by what the
    // account opens. See AppMode.
    final destinations = mode.destinations(roles);

    final current = ref.watch(shellDestinationProvider) ?? destinations.first;
    var active = destinations.contains(current) ? current : destinations.first;

    // **A driver with something to answer cannot wander off to the menu or
    // the till.** Only watched at all when Jobs is one of this account's
    // destinations — a cashier or an admin with no driver record has no
    // reason to pay for the driver controller's own polling and SSE
    // connection just because AppShell happens to be shared with drivers.
    final jobs = destinations.contains(ShellDestination.jobs)
        ? ref.watch(jobsControllerProvider)
        : null;
    final driverBusy =
        jobs != null &&
        (jobs.current != null ||
            jobs.currentRide != null ||
            jobs.jobOffers.isNotEmpty);
    if (driverBusy) active = ShellDestination.jobs;

    final store = ref.watch(activeStoreProvider);

    // **A till with nobody on it shows a keypad, not a till.**
    //
    // Every till, now, rather than the ones a setting had been flipped on for.
    // That setting asked each device whether it was shared, and the answer was
    // always yes: a counter is a room, not a person, and the till is worked by
    // whoever is on shift. Left off - which it was by default - sales rang up
    // against no shift at all, so there was nothing to cash up and nothing to
    // attribute the drawer to.
    //
    // **Whole screen only where the device IS the till.** On a counter there
    // is nothing else to reach, so the keypad is the screen. On somebody's own
    // tablet it is the till's body instead (see _bodyFor), leaving the rail up
    // - an owner with no codes handed out yet needs to reach the staff list,
    // and a keypad over the whole app is a door locked from the inside.
    final onACounter =
        ref.watch(appConfigProvider).deviceRole == DeviceRole.counter;

    if (mode == AppMode.staff && store != null && onACounter) {
      final shift = ref.watch(shiftControllerProvider(store.storeId));
      if (!shift.loading && !shift.isOpen) {
        return AccessCodeScreen(storeId: store.storeId, storeName: store.name);
      }
    }

    // **Registered here, not at sign-in.** Reaching the shell means the roles
    // came back, which means the credential is good and the server will accept
    // the registration — asking FCM for a token a moment earlier would post it
    // to a route that answers 401 and leave the device unreachable until the
    // next launch.
    ref.read(pushControllerProvider).start();

    // The feed runs for as long as the shell does, not for as long as the
    // queue is on screen.
    //
    // Watching it here is what makes an order announce itself while somebody
    // is on the till: if only OrdersScreen watched the controller, walking away
    // from that tab would take the SSE connection with it and the shop would
    // stop hearing about orders the moment it started serving somebody.
    if (store != null) ref.watch(ordersControllerProvider(store.storeId));

    final rail = _Rail(
      destinations: destinations,
      active: active,
      onSelect: (d) {
        // Opening the queue IS acknowledgement — somebody looking at the list
        // has noticed, so the ringing stops and the cards clear.
        if (d == ShellDestination.orders) acknowledgeOnQueue(ref);
        if (d == ShellDestination.console &&
            active != ShellDestination.console) {
          ref.read(consoleOpenedFromProvider.notifier).state = active;
        }
        ref.read(shellDestinationProvider.notifier).state = d;
      },
    );
    // **The console has the whole screen.** It's the web console, with its
    // own navigation; the app's rail beside it would be two of them. Its
    // header's close button brings the rail back.
    final elsewhere = destinations.where((d) => d != ShellDestination.console);
    final showRail =
        !driverBusy &&
        (active != ShellDestination.console || elsewhere.isEmpty);

    final body = ClipRect(child: _bodyFor(ref, active, mode));

    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        child: Stack(
          children: [
            r.isPhone
                ? Column(
                    children: [
                      Expanded(child: body),
                      // The pill floats on the page; no rule above it.
                      if (showRail) rail,
                    ],
                  )
                : Row(
                    children: [
                      if (showRail) rail,
                      Expanded(child: body),
                    ],
                  ),

            // **Only on the till.**
            //
            // That is the one screen where somebody is standing with a customer
            // in front of them and genuinely cannot go and look — which is the
            // whole case for interrupting them. On the queue the order is
            // already in the list; on the menu, the cashback keypad or the admin
            // panes, whoever is there can walk to the queue, and a card over
            // their work is an interruption that buys nothing.
            //
            // Orders announced while elsewhere are not lost: they stay in
            // [incomingOrdersProvider] and appear the moment the till is opened,
            // and the sound still plays wherever the app is.
            if (store != null && active == ShellDestination.sell)
              IncomingOrderOverlay(storeId: store.storeId),

            // Set by rolesProvider itself when it had to answer from a
            // cached read rather than a live one — see providers.dart. Not
            // dismissible: it should say so for as long as it's actually
            // true, not until somebody taps it away.
            if (ref.watch(rolesAreStaleProvider))
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 12,
                    ),
                    color: AppColors.primary,
                    child: Text(
                      'Offline — showing cached access. Some actions need a connection.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.inkOn(AppColors.primary),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _bodyFor(WidgetRef ref, ShellDestination destination, AppMode mode) {
    // Added to the till's basket: the till is where it's paid for.
    void toTill() => ref.read(shellDestinationProvider.notifier).state =
        ShellDestination.sell;
    // Closing the console: back to where it was opened from.
    void closeConsole() {
      final from = ref.read(consoleOpenedFromProvider);
      final others = mode
          .destinations(roles)
          .where((d) => d != ShellDestination.console);
      ref
          .read(shellDestinationProvider.notifier)
          .state = from != null && from != ShellDestination.console
          ? from
          : others.firstOrNull;
    }

    final canClose = mode
        .destinations(roles)
        .any((d) => d != ShellDestination.console);
    return _destinationBody(
      destination,
      mode,
      toTill,
      canClose ? closeConsole : null,
    );
  }

  Widget _destinationBody(
    ShellDestination destination,
    AppMode mode,
    VoidCallback toTill,
    VoidCallback? closeConsole,
  ) => switch (destination) {
    // Coordinating shows several shops' queues merged; every other mode
    // shows the one store the app is bound to. Same destination, because
    // it is the same job - just more than one kitchen.
    ShellDestination.orders =>
      mode == AppMode.coordinator
          ? const CoordinatorOrdersScreen()
          : const OrdersScreen(),
    ShellDestination.sell => const _TillOrKeypad(),
    ShellDestination.menu => const CatalogueScreen(),
    ShellDestination.cashback => CashbackScreen(
      mode: CashMode.cashback,
      onAdded: toTill,
    ),
    ShellDestination.flash => CashbackScreen(
      mode: CashMode.flash,
      onAdded: toTill,
    ),
    ShellDestination.admin => const AdminScreen(),
    ShellDestination.stock => const AdminScreen(initialPane: AdminPane.stock),
    ShellDestination.staff => const AdminScreen(initialPane: AdminPane.staff),
    ShellDestination.franchises => const AdminScreen(
      initialPane: AdminPane.brands,
    ),
    ShellDestination.console => ConsoleScreen(onClose: closeConsole),
    ShellDestination.tills => const TillsScreen(),
    ShellDestination.jobs => const JobsScreen(),
    ShellDestination.shops => const CoordinatorShopsScreen(),
    ShellDestination.kitchen => const KitchenScreen(),
    ShellDestination.account => const AccountScreen(),
  };
}

/// The till, or the keypad that settles whose till it is.
///
/// **A sale belongs to a shift.** Selling with none open leaves takings that
/// nothing can cash up and a drawer nobody is accountable for, which is the
/// state the old opt-in setting left every device in until somebody found it
/// and turned it on.
///
/// The rail stays up around this, unlike the counter's full-screen keypad: the
/// shop that has handed out no codes yet reaches the staff list through it, and
/// the queue goes on being worked while the till waits for somebody to take it.
class _TillOrKeypad extends ConsumerWidget {
  const _TillOrKeypad();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(activeStoreProvider);
    if (store == null) return const PosScreen();

    final shift = ref.watch(shiftControllerProvider(store.storeId));
    if (shift.loading || shift.isOpen) return const PosScreen();

    return AccessCodeScreen(storeId: store.storeId, storeName: store.name);
  }
}

class _Rail extends StatelessWidget {
  const _Rail({
    required this.destinations,
    required this.active,
    required this.onSelect,
  });

  final List<ShellDestination> destinations;
  final ShellDestination active;
  final ValueChanged<ShellDestination> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final r = Responsive.of(context);

    final buttons = [
      for (final d in destinations)
        _RailButton(
          destination: d,
          selected: d == active,
          vertical: r.isTablet,
          onTap: () => onSelect(d),
        ),
    ];

    // **A pill, floating on the page**, as the console's rail is: a rounded
    // surface with the hairline edge and a soft shadow, the current
    // destination an inset pill inside it.
    final pill = BoxDecoration(
      color: palette.card,
      border: palette.edge,
      borderRadius: BorderRadius.circular(999),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.10),
          blurRadius: 20,
          offset: const Offset(0, 6),
        ),
      ],
    );

    if (r.isTablet) {
      return SizedBox(
        width: Responsive.navRailWidth,
        // **Scrollable, because the screen is not always screen-height.**
        //
        // Eight destinations at 56px need 448, which a tablet has and a tablet
        // with the keyboard open does not — and the rail is beside the body,
        // so it keeps the full height of a box the Scaffold has already halved.
        // Centred while it fits, scrolled when it does not.
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  padding: const EdgeInsets.all(4),
                  decoration: pill,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: buttons,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // As wide as its entries, centred: a pill, not a bar across the screen.
    // More than a phone's width of them scrolls sideways.
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: pill,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
          ),
        ),
      ),
    );
  }
}

/// One rail entry: its icon over its label, as the console's own pill
/// navigation draws them (MobileNav: 10px labels under the icons). The
/// current one sits in an inset pill (the inset layer, as a hover or a
/// selected row does on the site) with its icon in teal; the rest are muted.
/// Not a filled-teal lozenge: eight of those down a rail is the accent as
/// wallpaper.
class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.destination,
    required this.selected,
    required this.vertical,
    required this.onTap,
  });

  final ShellDestination destination;
  final bool selected;
  final bool vertical;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Semantics(
      label: destination.label,
      selected: selected,
      button: true,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 64,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: selected ? palette.bg2 : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                destination.icon,
                size: 22,
                color: selected ? AppColors.primary : palette.text2,
              ),
              const SizedBox(height: 2),
              Text(
                destination.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10,
                  height: 1.2,
                  fontWeight: FontWeight.w500,
                  color: selected ? palette.text : palette.text2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
