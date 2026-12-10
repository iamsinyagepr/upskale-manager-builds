import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/providers.dart';
import '../../core/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/order.dart';
import '../../models/roles.dart';
import '../../widgets/app_button.dart';
import '../../widgets/live_pill.dart';
import '../../widgets/states.dart';
import '../orders/orders_controller.dart';

/// The tickets, for the people cooking them.
///
/// **Everything a manager's queue shows that a cook cannot act on is absent.**
/// No customer name, no phone number, no total, no driver, no payment. A
/// hotplate is the wrong place to read out a card number, and a ticket that
/// carries one invites exactly that. What is left is the order number, how long
/// it has waited, the items, what was chosen on them, and the note.
///
/// **Built on the store's existing order controller**, not a second feed. That
/// one already streams, already climbs a backoff ladder when the network drops,
/// and already dedupes against the REST list. A parallel feed for the kitchen
/// would be a second thing to keep in step, and the first time they disagreed
/// the kitchen would be the screen that was wrong.
class KitchenScreen extends ConsumerStatefulWidget {
  const KitchenScreen({super.key});

  @override
  ConsumerState<KitchenScreen> createState() => _KitchenScreenState();
}

class _KitchenScreenState extends ConsumerState<KitchenScreen> {
  /// Which ticket has a write in flight, so a second tap cannot race the first.
  String? _busyId;

  String? _problem;

  /// Redraws the ages.
  ///
  /// Nothing else changes on this screen between orders, but "4 min" quietly
  /// becoming wrong is the one number a kitchen is actually judging by.
  Timer? _tick;

  /// Tells the till this screen is open and staffed — see
  /// Backend.kitchenHeartbeat. Its own timer, separate from [_tick], so a
  /// heartbeat network failure can never affect the ticket-age redraw.
  Timer? _heartbeat;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 20), (_) => setState(() {}));
    _heartbeat = Timer.periodic(
      const Duration(seconds: 20),
      (_) => _sendHeartbeat(),
    );
    _sendHeartbeat(); // don't make the till wait 20s to find out someone's here
  }

  void _sendHeartbeat() {
    final kitchens = ref.read(rolesProvider).valueOrNull?.kitchens;
    if (kitchens == null || kitchens.isEmpty) {
      // EmptyState is showing instead of the board; nobody to report present.
      return;
    }
    unawaited(ref.read(backendProvider).kitchenHeartbeat(kitchens.first.storeId));
  }

  @override
  void dispose() {
    _tick?.cancel();
    _heartbeat?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final roles = ref.watch(rolesProvider).valueOrNull;
    final kitchens = roles?.kitchens ?? const <StaffMembership>[];

    if (kitchens.isEmpty) {
      return const EmptyState(
        title: 'No kitchen assigned',
        detail: 'An administrator adds you to the shop you cook for.',
      );
    }

    // One room, one shop. Somebody cooking at two at once is not a thing, and
    // merging two kitchens' tickets onto one board would put food from another
    // building in front of whoever is standing here.
    final store = kitchens.first;
    final state = ref.watch(ordersControllerProvider(store.storeId));

    if (state.loading && state.orders.isEmpty) return const Loading();

    final tickets = _cooking(state.orders);

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      store.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.title.copyWith(
                        color: AppPalette.of(context).text,
                      ),
                    ),
                  ),
                  Text(
                    '${tickets.length} on',
                    style: AppText.bodyStrong.copyWith(
                      color: AppPalette.of(context).text2,
                    ),
                  ),
                ],
              ),
            ),

            if (_problem != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  _problem!,
                  style: AppText.label.copyWith(color: AppColors.error),
                ),
              ),

            Expanded(
              child: tickets.isEmpty
                  ? const EmptyState(
                      title: 'Nothing to cook',
                      detail:
                          'A ticket appears here once the counter accepts '
                          'an order.',
                    )
                  : RefreshIndicator(
                      color: AppColors.primary,
                      onRefresh: ref
                          .read(
                            ordersControllerProvider(store.storeId).notifier,
                          )
                          .load,
                      child: _Lanes(
                        tickets: tickets,
                        busyId: _busyId,
                        onAdvance: (order) => _advance(store.storeId, order),
                      ),
                    ),
            ),
          ],
        ),
        LivePill(live: state.live),
      ],
    );
  }

  /// The tickets on the board, oldest first.
  ///
  /// **Oldest first within each lane.** A kitchen works a queue and the order
  /// that has waited longest is the one somebody is asking about. The lane says
  /// what stage it is at; the order within it says what to pick up next.
  ///
  /// A ticket arrives when the counter accepts the order, not when it lands:
  /// see [_wanted].
  ///
  /// **Counter sales included.** They used to be filtered out wholesale, on
  /// the grounds that a walk-in is rung up and handed over and never concerns a
  /// kitchen. That is true of a cold drink and false of a burger, and the till
  /// now says which it was: "Send to kitchen" leaves the sale at `confirmed`
  /// and it appears here, "Complete transaction" makes it `delivered` and it
  /// never does. The status carries it, so no channel check is needed.
  List<Order> _cooking(List<Order> orders) {
    final out = [
      for (final o in orders)
        if (columnFor(o.status) != null) o,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return out;
  }

  Future<void> _advance(String storeId, Order order) async {
    final next = advanceTo(order.status, delivery: sendsWithDriver(order));
    if (next == null) return;

    setState(() {
      _busyId = order.id;
      _problem = null;
    });
    try {
      await ref
          .read(ordersControllerProvider(storeId).notifier)
          .setStatus(order.id, next);
      if (mounted) setState(() => _busyId = null);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busyId = null;
        // A 409 means somebody at the counter moved it first, which is normal
        // rather than broken - two people working one order is the point of a
        // shop.
        _problem = e.isConflict
            ? 'Somebody moved that one first.'
            : e.displayMessage;
      });
    }
  }
}

/// Where a ticket goes when the button is pressed, or null if it leaves.
///
/// Public so a test can hold it against `allowedNext` - the agreement between
/// the two is the whole safety of this screen, and it is not observable from
/// the widget without a live order feed.
///
/// **Read off the same machine the rest of the app obeys.** Hard-coding the
/// chain here would let a kitchen offer a move the server refuses, which
/// surfaces as a button that produces an error and nothing else. Anything
/// `allowedNext` does not permit is not offered.
///
/// **[delivery] decides where a ready ticket goes.** The pass is where food
/// leaves the kitchen: a delivery is handed to its driver (`out_for_delivery`,
/// and the driver marks it delivered), anything else is handed to the customer
/// (`delivered`). Either way it leaves the board, so the Ready lane holds only
/// what is still waiting to go.
OrderStatus? advanceTo(OrderStatus status, {bool delivery = false}) {
  final next = status == OrderStatus.ready
      ? (delivery ? OrderStatus.outForDelivery : OrderStatus.delivered)
      : _wanted[status];
  if (next == null || !status.allowedNext.contains(next)) return null;
  return next;
}

/// Whether a ticket leaves the pass with a driver: a delivery that isn't a
/// counter sale.
bool sendsWithDriver(Order order) => order.isDelivery && !order.isPos;

/// The three lanes a ticket passes through.
///
/// **Named for what a cook is doing, not for the status underneath.** "Waiting"
/// is an order accepted and not started; the wire calls that `confirmed`, which
/// on a hotplate means nothing.
enum KitchenLane {
  waiting('Waiting'),
  preparing('Preparing'),
  ready('Ready');

  const KitchenLane(this.label);

  final String label;
}

/// Which lane a ticket sits in, or null when it is not the kitchen's.
///
/// Public for the same reason [advanceTo] is: the board's membership and the
/// board's actions have to agree, and neither is observable from the widget
/// without a live order feed.
KitchenLane? columnFor(OrderStatus status) => switch (status) {
  OrderStatus.confirmed => KitchenLane.waiting,
  OrderStatus.preparing => KitchenLane.preparing,
  OrderStatus.ready => KitchenLane.ready,
  _ => null,
};

/// The one move a kitchen makes from each status.
///
/// **`pending` is absent, and that is what keeps the board honest.** An order
/// nobody has accepted yet may still be refused — the shop is out of something,
/// it is past closing, the customer is unreachable — and a kitchen that starts
/// on it has already spent the food. Accepting is the counter's call, so a
/// ticket appears once somebody has made it.
///
/// `ready` is not here because where it goes depends on the order, not just
/// its status: see [advanceTo].
const _wanted = <OrderStatus, OrderStatus>{
  OrderStatus.confirmed: OrderStatus.preparing,
  OrderStatus.preparing: OrderStatus.ready,
};

/// What the button says at each step.
String advanceLabel(OrderStatus status, {bool delivery = false}) =>
    switch (status) {
      OrderStatus.confirmed => 'Start cooking',
      OrderStatus.preparing => 'Ready',
      OrderStatus.ready => delivery ? 'Hand to driver' : 'Handed over',
      _ => 'Next',
    };

/// The board: waiting, preparing, ready.
///
/// **The same three lanes on both shapes, turned ninety degrees.** A cook
/// reads a board by stage — what has not been started, what is on, what is up —
/// and pressing a ticket's button moves it into the next lane, so the screen
/// shows the food travelling the way the food actually travels.
///
/// On a tablet the lanes are columns, side by side, all three in view at once,
/// which is what a pass looks like. A phone has no width for three columns of
/// legible tickets, so it stacks them as three rows and scrolls each sideways:
/// the trade is that a long lane is no longer visible at a glance, but a ticket
/// that cannot be read is worth nothing at all.
class _Lanes extends StatelessWidget {
  const _Lanes({
    required this.tickets,
    required this.busyId,
    required this.onAdvance,
  });

  final List<Order> tickets;
  final String? busyId;
  final ValueChanged<Order> onAdvance;

  List<Order> _lane(KitchenLane lane) => [
    for (final o in tickets)
      if (columnFor(o.status) == lane) o,
  ];

  @override
  Widget build(BuildContext context) {
    final inset = LivePill.scrollInset(context);

    if (Responsive.of(context).isTablet) {
      return Padding(
        padding: EdgeInsets.fromLTRB(12, 4, 12, 12 + inset),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final lane in KitchenLane.values) ...[
              Expanded(
                child: _Lane(
                  lane: lane,
                  orders: _lane(lane),
                  busyId: busyId,
                  onAdvance: onAdvance,
                ),
              ),
              if (lane != KitchenLane.values.last) const SizedBox(width: 12),
            ],
          ],
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.only(top: 4, bottom: 12 + inset),
      children: [
        for (final lane in KitchenLane.values)
          _LaneRow(
            lane: lane,
            orders: _lane(lane),
            busyId: busyId,
            onAdvance: onAdvance,
          ),
      ],
    );
  }
}

/// One lane's heading — the name and how many are in it.
///
/// The count is what a cook checks from across the room, so it is on every
/// lane rather than only where something is happening.
class _LaneHeading extends StatelessWidget {
  const _LaneHeading({required this.lane, required this.count});

  final KitchenLane lane;
  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              lane.label,
              style: AppText.bodyStrong.copyWith(color: palette.text),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: palette.bg2,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '$count',
              style: AppText.label.copyWith(color: palette.text2),
            ),
          ),
        ],
      ),
    );
  }
}

/// A tablet column: heading, then the tickets down it.
class _Lane extends StatelessWidget {
  const _Lane({
    required this.lane,
    required this.orders,
    required this.busyId,
    required this.onAdvance,
  });

  final KitchenLane lane;
  final List<Order> orders;
  final String? busyId;
  final ValueChanged<Order> onAdvance;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LaneHeading(lane: lane, count: orders.length),
        Expanded(
          child: orders.isEmpty
              ? const _LaneEmpty()
              : ListView.separated(
                  itemCount: orders.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, i) => _Ticket(
                    order: orders[i],
                    busy: busyId == orders[i].id,
                    onAdvance: () => onAdvance(orders[i]),
                  ),
                ),
        ),
      ],
    );
  }
}

/// A phone row: heading, then the tickets across it.
class _LaneRow extends StatelessWidget {
  const _LaneRow({
    required this.lane,
    required this.orders,
    required this.busyId,
    required this.onAdvance,
  });

  final KitchenLane lane;
  final List<Order> orders;
  final String? busyId;
  final ValueChanged<Order> onAdvance;

  /// Tall enough for a ticket's items without scrolling inside it, which is
  /// the one thing a ticket must never do — an item nobody scrolled to is an
  /// item that does not get made.
  static const _height = 260.0;

  /// Narrow enough that the next ticket's edge shows, which is what tells
  /// somebody the row scrolls at all.
  static const _width = 250.0;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _LaneHeading(lane: lane, count: orders.length),
          SizedBox(
            height: orders.isEmpty ? 60 : _height,
            child: orders.isEmpty
                ? const _LaneEmpty()
                : ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: orders.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (context, i) => SizedBox(
                      width: _width,
                      // The row is a fixed height, so a very long order
                      // scrolls inside its own card here — the one place that
                      // is allowed. A phone cannot give three lanes of
                      // variable-height cards without becoming a wall of
                      // ragged edges, and a clipped ticket is worse than a
                      // scrolling one.
                      child: SingleChildScrollView(
                        child: _Ticket(
                          order: orders[i],
                          busy: busyId == orders[i].id,
                          onAdvance: () => onAdvance(orders[i]),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// What an empty lane says.
///
/// Kept quiet on purpose: three lanes each shouting "nothing here" would be
/// most of the screen on a slow morning.
class _LaneEmpty extends StatelessWidget {
  const _LaneEmpty();

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      alignment: Alignment.topCenter,
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Text(
        'Nothing here',
        style: AppText.micro.copyWith(color: palette.text2),
      ),
    );
  }
}

class _Ticket extends StatelessWidget {
  const _Ticket({
    required this.order,
    required this.busy,
    required this.onAdvance,
  });

  final Order order;
  final bool busy;
  final VoidCallback onAdvance;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final minutes = DateTime.now().difference(order.createdAt).inMinutes;
    final colour = _ageColour(minutes);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(14),
        // **Age is the colour, not status.** A kitchen judges by how long
        // something has waited; "preparing" says nothing about whether it is
        // late. Three bands, because a cook glancing across a room can tell
        // three colours apart and not seven.
        border: Border.all(color: colour, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        // **The ticket is as tall as its order.** It used to be a grid cell
        // with a fixed aspect ratio and its items in a scroll view, which put
        // the last line of a long order somewhere nobody was going to look.
        // In a lane the LANE scrolls, so the card can simply be the size of
        // the food.
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  order.orderNumber,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title.copyWith(color: palette.text),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: colour,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  minutes < 1 ? 'now' : '${minutes}m',
                  style: AppText.micro.copyWith(color: Colors.black),
                ),
              ),
            ],
          ),
          Text(
            FulfilmentType.label(order.fulfilmentType),
            style: AppText.micro.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 10),

          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in order.items) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The count first and big: it is the difference between
                    // making one and making four, and it is the thing most
                    // often got wrong from a printed ticket.
                    SizedBox(
                      width: 34,
                      child: Text(
                        '${item.quantity}x',
                        style: AppText.bodyStrong.copyWith(
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.productName,
                            style: AppText.bodyStrong.copyWith(
                              color: palette.text,
                            ),
                          ),
                          if (item.options.isNotEmpty)
                            Text(
                              item.optionsSummary,
                              style: AppText.label.copyWith(
                                color: palette.text2,
                              ),
                            ),
                          if ((item.notes ?? '').isNotEmpty)
                            Text(
                              item.notes!,
                              style: AppText.label.copyWith(
                                color: AppColors.error,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],

              // The order-level note, which is where "no onion" usually
              // ends up. Red, because it is the line that makes a correct
              // plate wrong if it is missed.
              if ((order.notes ?? '').isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.error.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    order.notes!,
                    style: AppText.label.copyWith(color: AppColors.error),
                  ),
                ),
            ],
          ),

          // On the pass (Ready), the button sends it off: to its driver or to
          // the customer, and off the board. Secondary there, so "Ready" and
          // "send it" don't look like the same step from across a kitchen.
          if (advanceTo(order.status, delivery: sendsWithDriver(order)) != null) ...[
            const SizedBox(height: 8),
            AppButton(
              label: advanceLabel(order.status, delivery: sendsWithDriver(order)),
              color: order.status == OrderStatus.ready ? AppColors.secondary : null,
              loading: busy,
              expand: true,
              padding: const EdgeInsets.symmetric(vertical: 14),
              onPressed: busy ? null : onAdvance,
            ),
          ],
        ],
      ),
    );
  }

  /// Green, amber, red — under five minutes, under ten, over.
  ///
  /// Amber rather than a second green: the middle band is the one where
  /// somebody should start worrying, and it has to be distinguishable at a
  /// glance from across a kitchen.
  Color _ageColour(int minutes) {
    if (minutes < 5) return AppColors.primary;
    if (minutes < 10) return const Color(0xFFFFB300);
    return AppColors.error;
  }
}
