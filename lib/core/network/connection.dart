import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/pos/checkout_controller.dart';
import '../providers.dart';

/// Whether the till can reach the server.
///
/// **Reachability, not radio state.** The obvious implementation watches
/// connectivity_plus and reports whether wifi is associated - which a shop's
/// router happily says while the line to the exchange is down, and which says
/// nothing at all about the backend being up. This asks the only question the
/// till cares about: does `/health` answer. A captive portal, an expired DNS
/// entry and a sleeping server are all offline by that measure, correctly.
///
/// The cost is a request every [_interval]. It is one unauthenticated GET
/// against a route that touches no database, and the till is a device on mains
/// power - the trade that would be wrong on a phone is fine here.
enum Connection {
  /// Not yet asked. Distinct from offline: an indicator that flashes "offline"
  /// for a second on every launch teaches people to ignore it.
  unknown,
  online,
  offline;

  bool get isOffline => this == Connection.offline;
}

class ConnectionWatcher extends StateNotifier<Connection>
    with WidgetsBindingObserver {
  ConnectionWatcher(this._ref) : super(Connection.unknown) {
    check();
    _timer = Timer.periodic(_interval, (_) => check());
    WidgetsBinding.instance.addObserver(this);
  }

  final Ref _ref;
  Timer? _timer;

  /// Often enough that a cashier watching the badge sees it change within a
  /// sale, rarely enough to be free.
  static const _interval = Duration(seconds: 20);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  // Named `lifecycle` rather than the `state` the override declares, because
  // StateNotifier.state is what this class's own field is called.
  @override
  // ignore: avoid_renaming_method_parameters
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    // A tablet that was asleep in a drawer has a stale answer, and coming back
    // to it is exactly when somebody is about to ring up a sale.
    if (lifecycle == AppLifecycleState.resumed) check();
  }

  Future<void> check() async {
    bool reachable;
    try {
      reachable = await _ref.read(backendProvider).health();
    } catch (_) {
      // health() is documented to answer rather than throw, but a DNS failure
      // deep in the client can still surface here. Anything that is not a
      // clear yes is a no.
      reachable = false;
    }
    if (!mounted) return;

    final was = state;
    state = reachable ? Connection.online : Connection.offline;

    // **The reconnect that nothing was doing.** CheckoutController.retry has
    // said "on reconnect, or when somebody presses the badge" since it was
    // written, and only the second half existed - so a till that lost the
    // network held its sales until a cashier noticed a red badge and thought
    // to tap it. Sales sat on a device overnight that way.
    //
    // Only on the EDGE into online: draining on every successful check would
    // fire a request at an empty queue every twenty seconds.
    if (state == Connection.online && was != Connection.online) {
      await _ref.read(checkoutControllerProvider).retry();
    }
  }
}

final connectionProvider = StateNotifierProvider<ConnectionWatcher, Connection>(
  ConnectionWatcher.new,
);
