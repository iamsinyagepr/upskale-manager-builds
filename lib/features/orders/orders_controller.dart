import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/backend/backend.dart';
import '../../core/providers.dart';
import '../../models/cart.dart';
import '../../models/order.dart';
import 'incoming_order.dart';
import 'order_alert.dart';

/// The queue, as it stands.
class OrdersState {
  const OrdersState({
    this.orders = const [],
    this.loading = true,
    this.error,
    this.filter,
    this.search = '',
    this.live = false,
    this.nextCursor,
  });

  final List<Order> orders;
  final bool loading;
  final Object? error;

  /// Null means "everything still working" — the default kitchen view.
  final OrderStatus? filter;

  final String search;

  /// Whether the event stream is connected. Worth showing: a queue that is not
  /// live looks identical to a quiet one, and the difference is whether the
  /// next order will appear on its own.
  final bool live;

  final String? nextCursor;

  /// Orders at [status], or everything still being worked when it is null.
  ///
  /// **Split out of [visible] because the coordinator screen filters by its
  /// own choice of status, not by each shop's.** It watches several of these
  /// controllers at once and cannot set `filter` on them - that field belongs
  /// to the shop's own screen, and writing to it would move the chips under
  /// somebody standing at that counter. A second copy of "no filter means hide
  /// the finished ones" is how the two screens would come to disagree about
  /// what a queue contains.
  List<Order> matching(OrderStatus? status) => orders
      .where((o) => status == null ? !o.status.isTerminal : o.status == status)
      .toList(growable: false);

  /// What the list renders, after the filter chip and the search box.
  List<Order> get visible {
    final needle = search.trim().toLowerCase();
    if (needle.isEmpty) return matching(filter);
    return matching(filter)
        .where(
          (o) =>
              o.customerName.toLowerCase().contains(needle) ||
              o.orderNumber.toLowerCase().contains(needle) ||
              (o.customerPhone ?? '').contains(needle),
        )
        .toList(growable: false);
  }

  /// How many orders sit at each status, for the counts beside the filters.
  Map<OrderStatus, int> get counts {
    final out = <OrderStatus, int>{};
    for (final o in orders) {
      out[o.status] = (out[o.status] ?? 0) + 1;
    }
    return out;
  }

  OrdersState copyWith({
    List<Order>? orders,
    bool? loading,
    Object? error,
    bool clearError = false,
    OrderStatus? filter,
    bool clearFilter = false,
    String? search,
    bool? live,
    String? nextCursor,
  }) => OrdersState(
    orders: orders ?? this.orders,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
    filter: clearFilter ? null : (filter ?? this.filter),
    search: search ?? this.search,
    live: live ?? this.live,
    nextCursor: nextCursor ?? this.nextCursor,
  );
}

/// Loads a store's queue and keeps it live.
///
/// **The feed is a stream, never a poll.** One SSE connection per store carries
/// every order's status changes; a display refreshing on a timer would do more
/// work, arrive later, and still miss the moment an order lands.
class OrdersController extends StateNotifier<OrdersState> {
  OrdersController(this._backend, this._alert, this._announce, this._storeId)
    : super(const OrdersState()) {
    load();
    _connect();
  }

  final Backend _backend;
  final OrderAlert _alert;

  /// Puts an arriving order on screen wherever the app is.
  final IncomingOrders _announce;

  final String _storeId;

  /// When this queue opened.
  ///
  /// The stream sends the current state of everything live on connect, so the
  /// first thing a fresh subscription sees is a backlog — and ringing eight
  /// times for eight orders that arrived before anyone opened the screen would
  /// teach the staff to ignore the sound within a day. Anything created before
  /// this instant is history; anything after it is news.
  final DateTime _openedAt = DateTime.now();

  StreamSubscription<OrderStatusEvent>? _feed;
  Timer? _reconnect;
  int _attempt = 0;

  Future<void> load() async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      // Everything, not just what is active: the status rail lets someone look
      // at today's delivered and cancelled orders too, and a second request
      // per chip would make the counts disagree with the list.
      final page = await _backend.storeOrders(
        _storeId,
        activeOnly: false,
        limit: 50,
      );
      state = state.copyWith(
        orders: page.data,
        loading: false,
        nextCursor: page.nextCursor,
      );
      _announce.retractSettled(page.data);
    } catch (error) {
      state = state.copyWith(loading: false, error: error);
    }
  }

  Future<void> loadMore() async {
    final cursor = state.nextCursor;
    if (cursor == null) return;
    try {
      final page = await _backend.storeOrders(
        _storeId,
        activeOnly: false,
        cursor: cursor,
        limit: 50,
      );
      state = state.copyWith(
        orders: [...state.orders, ...page.data],
        nextCursor: page.nextCursor,
      );
    } on ApiException {
      // A failed page-two is not worth blanking a queue that is already on
      // screen; the operator can pull to refresh.
    }
  }

  void setFilter(OrderStatus? status) {
    state = status == null
        ? state.copyWith(clearFilter: true)
        : state.copyWith(filter: status);
  }

  void setSearch(String value) => state = state.copyWith(search: value);

  void _connect() {
    _feed?.cancel();
    _feed = _backend
        .storeEvents(_storeId)
        .listen(
          _onEvent,
          onError: (Object _) => _scheduleReconnect(),
          onDone: _scheduleReconnect,
          cancelOnError: true,
        );
    state = state.copyWith(live: true);
  }

  /// Backs off up to 30 seconds.
  ///
  /// A kitchen tablet on hotel wifi drops its connection several times a
  /// service; reconnecting instantly and forever turns that into a request
  /// storm against a backend that is probably already unhappy.
  void _scheduleReconnect() {
    state = state.copyWith(live: false);
    _attempt = (_attempt + 1).clamp(1, 6);
    final delay = Duration(seconds: [1, 2, 4, 8, 16, 30][_attempt - 1]);
    _reconnect?.cancel();
    _reconnect = Timer(delay, () {
      if (mounted) _connect();
    });
  }

  Future<void> _onEvent(OrderStatusEvent event) async {
    _attempt = 0;
    if (!state.live) state = state.copyWith(live: true);

    final index = state.orders.indexWhere((o) => o.id == event.orderId);

    if (index == -1) {
      // An order this queue has never seen: almost always a brand new one
      // arriving, which is the single event that matters most on this screen.
      // The frame is thin by design, so read the order for the rest of it.
      try {
        final order = await _backend.order(event.orderId);
        if (!mounted || order.storeId != _storeId) return;
        if (state.orders.any((o) => o.id == order.id)) return;
        state = state.copyWith(orders: [order, ...state.orders]);

        // Ring, but only for an order that genuinely just arrived from a
        // customer.
        //
        // Not for the backlog the stream replays on connect, and not for a
        // till sale — the person who would hear it is the person who just rang
        // it up, and a shop that beeps at itself on every counter sale gets
        // the sound switched off by lunchtime.
        //
        // And not for one that has already been answered. The event says the
        // status changed; between it being sent and this read coming back,
        // another till can have accepted the order — in which case what
        // arrives here is a decision, not a question, and putting a card up
        // asks the cashier to make it a second time.
        if (order.createdAt.isAfter(_openedAt) &&
            !order.isPos &&
            order.status == OrderStatus.pending) {
          // Announce it wherever the app happens to be, then ring.
          _announce.announce(order);
          await _alert.ring();
        }
      } on ApiException {
        // Not ours, or gone. Nothing to show and nothing to say.
      }
      return;
    }

    if (state.orders[index].status == event.status) return;

    // A status the queue already holds: patch it in place rather than
    // re-reading, so the row does not blink on every transition.
    final updated = [...state.orders];
    updated[index] = _withStatus(updated[index], event.status);
    state = state.copyWith(orders: updated);
    _announce.retractSettled(updated);
  }

  /// Moves an order, and puts the answer back in the list.
  ///
  /// Throws [ApiException] so the caller can show a 409 or a 422 the way each
  /// deserves — this does not swallow them into a state field, because the
  /// operator pressed a button and is owed an answer about that press.
  Future<Order> setStatus(
    String orderId,
    OrderStatus status, {
    String? reason,
  }) async {
    final updated = await _backend.setOrderStatus(
      orderId,
      status,
      reason: reason,
    );
    replace(updated);
    return updated;
  }

  /// Force-moves an order to any status, bypassing the normal forward-only
  /// walk — see Backend.forceOrderStatus for the authorization code.
  Future<Order> forceStatus(
    String orderId,
    OrderStatus status, {
    String? reason,
    required String authorizationCode,
  }) async {
    final updated = await _backend.forceOrderStatus(
      orderId,
      status,
      reason: reason,
      authorizationCode: authorizationCode,
    );
    replace(updated);
    return updated;
  }

  /// The one-time, admin-approved full item re-edit — see
  /// Backend.editOrderItems.
  Future<Order> editItems(
    String orderId,
    List<CartLine> lines, {
    required String authorizationCode,
  }) async {
    final updated = await _backend.editOrderItems(
      orderId,
      lines,
      authorizationCode: authorizationCode,
    );
    replace(updated);
    return updated;
  }

  /// Puts a freshly-read order back into the list, keeping its position.
  void replace(Order order) {
    final index = state.orders.indexWhere((o) => o.id == order.id);
    if (index == -1) {
      state = state.copyWith(orders: [order, ...state.orders]);
      return;
    }
    final updated = [...state.orders];
    // A single-order read carries line items; a list read does not. Keeping
    // the richer copy means opening an order once makes its items available
    // to anything else that looks, the receipt printer included.
    updated[index] = order;
    state = state.copyWith(orders: updated);
    _announce.retractSettled([order]);
  }

  static Order _withStatus(Order o, OrderStatus status) => Order(
    id: o.id,
    orderNumber: o.orderNumber,
    storeId: o.storeId,
    storeName: o.storeName,
    customerId: o.customerId,
    customerName: o.customerName,
    customerPhone: o.customerPhone,
    customerEmail: o.customerEmail,
    status: status,
    paymentStatus: o.paymentStatus,
    paymentMethod: o.paymentMethod,
    fulfilmentType: o.fulfilmentType,
    channel: o.channel,
    deliveryAddressLine1: o.deliveryAddressLine1,
    deliveryAddressLine2: o.deliveryAddressLine2,
    deliveryCity: o.deliveryCity,
    deliveryRegion: o.deliveryRegion,
    deliveryPostalCode: o.deliveryPostalCode,
    deliveryLatitude: o.deliveryLatitude,
    deliveryLongitude: o.deliveryLongitude,
    deliveryInstructions: o.deliveryInstructions,
    driverId: o.driverId,
    driverName: o.driverName,
    driverPhone: o.driverPhone,
    assignedAt: o.assignedAt,
    pickedUpAt: o.pickedUpAt,
    currency: o.currency,
    subtotalCents: o.subtotalCents,
    deliveryFeeCents: o.deliveryFeeCents,
    taxCents: o.taxCents,
    discountCents: o.discountCents,
    tipCents: o.tipCents,
    totalCents: o.totalCents,
    markupCents: o.markupCents,
    notes: o.notes,
    placedAt: o.placedAt,
    confirmedAt: o.confirmedAt,
    deliveredAt: o.deliveredAt,
    cancelledAt: o.cancelledAt,
    cancellationReason: o.cancellationReason,
    items: o.items,
    createdAt: o.createdAt,
  );

  @override
  void dispose() {
    _feed?.cancel();
    _reconnect?.cancel();
    super.dispose();
  }
}

/// One controller per store, disposed when nothing is watching it.
final ordersControllerProvider =
    StateNotifierProvider.family<OrdersController, OrdersState, String>(
      (ref, storeId) => OrdersController(
        ref.watch(backendProvider),
        ref.watch(orderAlertProvider),
        ref.watch(incomingOrdersProvider.notifier),
        storeId,
      ),
    );

/// The full order — line items included — for the detail drawer.
///
/// A list response carries no items, deliberately, so opening one is a second
/// read rather than a bigger feed.
///
/// **autoDispose, because an order does not hold still.** Without it the read
/// was kept for the life of the app: open an order, close it, let the kitchen
/// mark it ready, open it again — and the drawer showed the status from the
/// first read, because nothing had asked the server since. A cached order is
/// only safe while nobody else can move it, and the whole point of this app is
/// that several people can.
///
/// This handles reopening. A drawer that is ALREADY open follows the store's
/// live queue instead — see OrderDetailDrawer.
final orderDetailProvider = FutureProvider.autoDispose.family<Order, String>((
  ref,
  orderId,
) async {
  final order = await ref.watch(backendProvider).order(orderId);
  return order;
});
