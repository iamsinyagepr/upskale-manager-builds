import 'ride.dart' show RideStatus;

int _int(Object? v, [int fallback = 0]) =>
    v is int ? v : (v is num ? v.toInt() : fallback);

String _str(Object? v, [String fallback = '']) => v is String ? v : fallback;

String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;

double? _doubleOrNull(Object? v) => v is num ? v.toDouble() : null;

DateTime? _dateOrNull(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// The status vocabulary, and the machine the server will accept moves within.
enum OrderStatus {
  /// An online order its customer hasn't paid for yet (migration 0070). The
  /// server keeps these out of every list this app reads; it's here so one
  /// that slips through is never read as [pending] - a new order to cook.
  awaitingPayment,
  pending,
  confirmed,
  preparing,
  ready,
  outForDelivery,
  delivered,
  cancelled,
  failed;

  static OrderStatus parse(String raw) => switch (raw) {
    'awaiting_payment' => awaitingPayment,
    'pending' => pending,
    'confirmed' => confirmed,
    'preparing' => preparing,
    'ready' => ready,
    'out_for_delivery' => outForDelivery,
    'delivered' => delivered,
    'cancelled' => cancelled,
    'failed' => failed,
    _ => pending,
  };

  String get wire => switch (this) {
    awaitingPayment => 'awaiting_payment',
    outForDelivery => 'out_for_delivery',
    _ => name,
  };

  /// **The Dart twin of `orderTransitions` in
  /// `backend/internal/models/order.go`.** Kept as data for the same reason it
  /// is there: the whole machine is readable at once, and a test can assert
  /// every terminal status is a dead end.
  ///
  /// The point of holding a copy at all is that the app can grey out an
  /// impossible move rather than discovering it as a 409. The server stays the
  /// authority — this only decides what a button looks like.
  ///
  /// Two entries worth reading twice:
  ///  - `ready -> delivered` is legal without `out_for_delivery`. That is a
  ///    pickup being collected, and also a vendor who forgot to mark dispatch.
  ///  - `out_for_delivery -> cancelled` is NOT. Calling off a dispatched order
  ///    is a refund conversation, not a status change.
  static const _transitions = <OrderStatus, List<OrderStatus>>{
    // Only called off: paying is what makes it pending, never a button.
    awaitingPayment: [cancelled, failed],
    pending: [confirmed, cancelled, failed],
    confirmed: [preparing, cancelled, failed],
    preparing: [ready, cancelled, failed],
    ready: [outForDelivery, delivered, cancelled, failed],
    outForDelivery: [delivered, failed],
    delivered: [],
    cancelled: [],
    failed: [],
  };

  List<OrderStatus> get allowedNext => _transitions[this] ?? const [];

  bool canTransitionTo(OrderStatus next) => allowedNext.contains(next);

  bool get isTerminal =>
      this == delivered || this == cancelled || this == failed;

  /// A cancelled or failed order needs its own treatment, not a greyed-out step.
  bool get isFailure => this == cancelled || this == failed;

  /// Whether moving here needs a reason. The server records one on both.
  bool get needsReason => this == cancelled || this == failed;

  /// What the kitchen queue calls it. The customer app says "Order placed" and
  /// "On the way"; a vendor is looking at work to do, not at their own parcel.
  String get label => switch (this) {
    awaitingPayment => 'Waiting for payment',
    pending => 'New',
    confirmed => 'Accepted',
    preparing => 'Preparing',
    ready => 'Ready',
    outForDelivery => 'Out for delivery',
    delivered => 'Delivered',
    cancelled => 'Cancelled',
    failed => 'Failed',
  };

  /// The order the status rail lists them in — live work first, then the
  /// endings, matching the React app's row of filters.
  static const filterOrder = [
    pending,
    confirmed,
    preparing,
    ready,
    outForDelivery,
    delivered,
    cancelled,
    failed,
  ];

  /// What `active_only=true` leaves in: everything not yet finished.
  static const active = [pending, confirmed, preparing, ready, outForDelivery];
}

/// How the order reached the system. New in migration 0014.
enum OrderChannel {
  /// Placed by a customer in the ordering app.
  app,

  /// Rung up at a till. Carries no platform markup, skips the store-open and
  /// minimum-order checks, and has nothing to dispatch.
  pos;

  static OrderChannel parse(String? raw) => raw == 'pos' ? pos : app;

  String get wire => name;
}

/// `delivery | pickup | dine_in`.
///
/// `dine_in` is new in migration 0014 and only ever appears on a POS order.
/// A POS take-away is `pickup` with `channel = pos`, which is what separates it
/// from a customer collecting an order they placed in the app.
abstract final class FulfilmentType {
  static const delivery = 'delivery';
  static const pickup = 'pickup';
  static const dineIn = 'dine_in';

  static String label(String wire) => switch (wire) {
    delivery => 'Delivery',
    pickup => 'Take away',
    dineIn => 'Sit-in',
    _ => wire,
  };

  /// Only a delivery needs an address, and only a delivery can be dispatched.
  static bool needsAddress(String wire) => wire == delivery;
}

/// `unpaid | paid | refunded | failed`.
abstract final class PaymentStatus {
  static const unpaid = 'unpaid';
  static const paid = 'paid';
  static const refunded = 'refunded';
  static const failed = 'failed';
}

class OrderItemOption {
  const OrderItemOption({
    required this.groupName,
    required this.name,
    required this.priceDeltaCents,
    required this.quantity,
    required this.children,
  });

  final String? groupName;
  final String name;
  final int priceDeltaCents;
  final int quantity;

  /// Nested exactly as chosen — `order_item_addons` carries a `parent_id`.
  final List<OrderItemOption> children;

  factory OrderItemOption.fromJson(Map<String, dynamic> j) => OrderItemOption(
    groupName: _strOrNull(j['addon_group_name']),
    name: _str(j['addon_name'], _str(j['name'])),
    priceDeltaCents: _int(j['price_delta_cents']),
    quantity: _int(j['quantity'], 1),
    children: (j['children'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(OrderItemOption.fromJson)
        .toList(growable: false),
  );
}

class OrderItem {
  const OrderItem({
    required this.id,
    this.productId,
    required this.productName,
    required this.quantity,
    required this.unitPriceCents,
    required this.addonsTotalCents,
    required this.lineTotalCents,
    required this.markupCents,
    this.notes,
    required this.options,
    this.service,
    this.customChargeId,
    this.customChargeReason,
  });

  final String id;

  /// Null once the product has been deleted from the catalogue.
  final String? productId;

  /// **A snapshot.** Renaming the product later does not rewrite this receipt,
  /// and the app must not "helpfully" re-resolve it against the current menu.
  final String productName;
  final int quantity;
  final int unitPriceCents;
  final int addonsTotalCents;
  final int lineTotalCents;

  /// The platform's share of this line, already inside [lineTotalCents].
  /// Zero on a POS sale.
  final int markupCents;

  final String? notes;
  final List<OrderItemOption> options;

  /// Null on an ordinary menu-item line — set on a counter service
  /// (cashback/flash/airtime/service_fee) or a custom charge, in place of
  /// [productId]. See the backend's OrderItem.Service; this app never sent
  /// any value here before now, since nothing needed to tell the two kinds
  /// of line apart on screen.
  final String? service;

  /// Which store_custom_charges row this line is, when [service] is
  /// `custom_charge`. May still be null even then, if the charge itself has
  /// since been deleted — the line stays what it was regardless.
  final String? customChargeId;

  /// Why a custom-charge line is on this order: `manual`, or one of the
  /// trigger kinds (`payment_method`, `order_total_below`).
  final String? customChargeReason;

  bool get isCustomCharge => service == 'custom_charge';

  /// Whether a cashier chose this charge, or it applied itself.
  bool get isAutoAppliedCharge =>
      customChargeReason != null && customChargeReason != 'manual';

  /// What the merchant is owed for this line.
  int get netCents => lineTotalCents - markupCents;

  String get optionsSummary {
    String render(OrderItemOption o) {
      final self = o.quantity > 1 ? '${o.quantity}x ${o.name}' : o.name;
      if (o.children.isEmpty) return self;
      return '$self (${o.children.map(render).join(', ')})';
    }

    return options.map(render).join(', ');
  }

  factory OrderItem.fromJson(Map<String, dynamic> j) => OrderItem(
    id: _str(j['id']),
    productId: _strOrNull(j['product_id']),
    productName: _str(j['product_name']),
    quantity: _int(j['quantity'], 1),
    unitPriceCents: _int(j['unit_price_cents']),
    addonsTotalCents: _int(j['addons_total_cents']),
    lineTotalCents: _int(j['line_total_cents']),
    markupCents: _int(j['markup_cents']),
    notes: _strOrNull(j['notes']),
    options: ((j['addons'] ?? j['options']) as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(OrderItemOption.fromJson)
        .toList(growable: false),
    service: _strOrNull(j['service']),
    customChargeId: _strOrNull(j['custom_charge_id']),
    customChargeReason: _strOrNull(j['custom_charge_reason']),
  );
}

class Order {
  const Order({
    required this.id,
    required this.orderNumber,
    required this.storeId,
    this.storeName,
    this.customerId,
    required this.customerName,
    this.customerPhone,
    this.customerEmail,
    required this.status,
    required this.paymentStatus,
    this.paymentMethod,
    required this.fulfilmentType,
    required this.channel,
    this.deliveryAddressLine1,
    this.deliveryAddressLine2,
    this.deliveryCity,
    this.deliveryRegion,
    this.deliveryPostalCode,
    this.deliveryLatitude,
    this.deliveryLongitude,
    this.deliveryInstructions,
    this.driverId,
    this.driverName,
    this.driverPhone,
    this.assignedAt,
    this.pickedUpAt,
    required this.currency,
    required this.subtotalCents,
    required this.deliveryFeeCents,
    required this.taxCents,
    required this.discountCents,
    required this.tipCents,
    required this.totalCents,
    required this.markupCents,
    this.notes,
    this.placedAt,
    this.confirmedAt,
    this.deliveredAt,
    this.cancelledAt,
    this.cancellationReason,
    this.editedAt,
    required this.items,
    required this.createdAt,
  });

  final String id;

  /// e.g. `TT260829-00071`. Sequential and therefore guessable, which is why an
  /// order you may not see returns 404 rather than 403.
  final String orderNumber;
  final String storeId;

  /// Joined on read, not stored.
  final String? storeName;

  /// Null on guest and POS orders.
  final String? customerId;

  /// Free text — may well be a recipient rather than the account holder.
  final String customerName;
  final String? customerPhone;
  final String? customerEmail;

  final OrderStatus status;
  final String paymentStatus;

  /// cash | card | mobile_money | wallet
  final String? paymentMethod;
  final String fulfilmentType;
  final OrderChannel channel;

  final String? deliveryAddressLine1;
  final String? deliveryAddressLine2;
  final String? deliveryCity;
  final String? deliveryRegion;
  final String? deliveryPostalCode;
  final double? deliveryLatitude;
  final double? deliveryLongitude;
  final String? deliveryInstructions;

  /// Who is carrying it. Null until a driver accepts an offer. Name and number
  /// are joined server-side rather than stored.
  final String? driverId;
  final String? driverName;
  final String? driverPhone;
  final DateTime? assignedAt;
  final DateTime? pickedUpAt;

  final String currency;

  /// **Includes [markupCents].** A takings screen showing this as the store's
  /// earnings overstates them — see [netCents].
  final int subtotalCents;
  final int deliveryFeeCents;
  final int taxCents;
  final int discountCents;
  final int tipCents;
  final int totalCents;

  /// The platform's share, already inside [subtotalCents]. Zero on POS orders,
  /// which are not brokered by anyone.
  final int markupCents;

  final String? notes;
  final DateTime? placedAt;
  final DateTime? confirmedAt;
  final DateTime? deliveredAt;
  final DateTime? cancelledAt;
  final String? cancellationReason;

  /// Set once an admin approves a one-time item edit — see
  /// Backend.editOrderItems. Null until then; a second edit is refused
  /// server-side once this is set.
  final DateTime? editedAt;

  /// **Only on single-order reads.** A list response carries none, deliberately,
  /// so a 50-row kitchen feed is not 50 orders' worth of line items.
  final List<OrderItem> items;

  final DateTime createdAt;

  bool get isDelivery => fulfilmentType == FulfilmentType.delivery;
  bool get isPos => channel == OrderChannel.pos;
  bool get isPaid => paymentStatus == PaymentStatus.paid;

  /// What the merchant is actually owed on this order.
  int get netCents => subtotalCents - markupCents;

  /// Whether this order can be handed to a driver: a delivery, not a counter
  /// sale, not already carried, and not finished.
  bool get isDispatchable =>
      isDelivery && !isPos && driverId == null && !status.isTerminal;

  String get deliverySummary => [
    deliveryAddressLine1,
    deliveryAddressLine2,
    deliveryCity,
  ].whereType<String>().join(', ');

  /// The moves the queue should offer. Everything else is greyed out rather
  /// than offered and refused.
  List<OrderStatus> get allowedTransitions => status.allowedNext;

  factory Order.fromJson(Map<String, dynamic> j) => Order(
    id: _str(j['id']),
    orderNumber: _str(j['order_number']),
    storeId: _str(j['store_id']),
    storeName:
        _strOrNull(j['store_name']) ??
        (j['store'] is Map ? _strOrNull(j['store']['name']) : null),
    customerId: _strOrNull(j['customer_id']),
    customerName: _str(j['customer_name']),
    customerPhone: _strOrNull(j['customer_phone']),
    customerEmail: _strOrNull(j['customer_email']),
    status: OrderStatus.parse(_str(j['status'], 'pending')),
    paymentStatus: _str(j['payment_status'], PaymentStatus.unpaid),
    paymentMethod: _strOrNull(j['payment_method']),
    fulfilmentType: _str(j['fulfilment_type'], FulfilmentType.delivery),
    channel: OrderChannel.parse(_strOrNull(j['channel'])),
    deliveryAddressLine1: _strOrNull(j['delivery_address_line1']),
    deliveryAddressLine2: _strOrNull(j['delivery_address_line2']),
    deliveryCity: _strOrNull(j['delivery_city']),
    deliveryRegion: _strOrNull(j['delivery_region']),
    deliveryPostalCode: _strOrNull(j['delivery_postal_code']),
    deliveryLatitude: _doubleOrNull(j['delivery_latitude']),
    deliveryLongitude: _doubleOrNull(j['delivery_longitude']),
    deliveryInstructions: _strOrNull(j['delivery_instructions']),
    driverId: _strOrNull(j['driver_id']),
    driverName: _strOrNull(j['driver_name']),
    driverPhone: _strOrNull(j['driver_phone']),
    assignedAt: _dateOrNull(j['assigned_at']),
    pickedUpAt: _dateOrNull(j['picked_up_at']),
    currency: _str(j['currency'], 'ZAR'),
    subtotalCents: _int(j['subtotal_cents']),
    deliveryFeeCents: _int(j['delivery_fee_cents']),
    taxCents: _int(j['tax_cents']),
    discountCents: _int(j['discount_cents']),
    tipCents: _int(j['tip_cents']),
    totalCents: _int(j['total_cents']),
    markupCents: _int(j['markup_cents']),
    notes: _strOrNull(j['notes']),
    placedAt: _dateOrNull(j['placed_at']),
    confirmedAt: _dateOrNull(j['confirmed_at']),
    deliveredAt: _dateOrNull(j['delivered_at']),
    cancelledAt: _dateOrNull(j['cancelled_at']),
    cancellationReason: _strOrNull(j['cancellation_reason']),
    editedAt: _dateOrNull(j['edited_at']),
    items: (j['items'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(OrderItem.fromJson)
        .toList(growable: false),
    createdAt: _dateOrNull(j['created_at']) ?? DateTime.now(),
  );
}

/// One frame from an SSE stream, or one row from `/orders/{id}/history`.
///
/// Frames are deliberately thin: on each one, re-read `GET /orders/{id}` if you
/// need more than the status. A store feed carrying whole orders would push a
/// kitchen display's worth of JSON on every tap of a status button.
/// Anything a live event stream can deliver.
///
/// Two frames arrive on the order stream and they answer different questions -
/// "what is happening to this order" and "where is it". Sealed so a consumer
/// that switches on the kind is told at compile time when a third appears.
///
/// The store-wide and admin streams only ever carry [OrderStatusEvent]; they
/// narrow to it at the edge rather than making every till screen handle a
/// position it has no map to draw.
sealed class OrderEvent {
  const OrderEvent();
}

class OrderStatusEvent extends OrderEvent {
  const OrderStatusEvent({
    required this.orderId,
    required this.orderNumber,
    required this.status,
    required this.at,
  });

  final String orderId;
  final String orderNumber;
  final OrderStatus status;
  final DateTime at;

  factory OrderStatusEvent.fromJson(Map<String, dynamic> j) => OrderStatusEvent(
    orderId: _str(j['order_id']),
    orderNumber: _str(j['order_number']),
    status: OrderStatus.parse(_str(j['status'], 'pending')),
    at: _dateOrNull(j['at']) ?? DateTime.now(),
  );
}

/// Work being offered to this driver, taken by somebody else, or lapsed.
///
/// A nudge, not the offer: the app re-reads `GET /drivers/me/offers` on every
/// frame, where authorisation applies afresh and the order behind the offer
/// comes with it. Raised by the trigger in backend migration 0026.
///
/// [isOffer] separates the two cases that look identical on the wire and could
/// not be less alike on a phone - work appearing, which should make a noise,
/// and work going away, which should not.
class DriverOfferEvent extends OrderEvent {
  const DriverOfferEvent({
    required this.orderId,
    required this.status,
    required this.at,
  });

  final String orderId;

  /// The assignment's status - offered, accepted, declined or expired.
  ///
  /// **Not an [OrderStatus].** They overlap by coincidence and diverge where it
  /// matters: an assignment can be `expired`, which no order ever is.
  final String status;

  final DateTime at;

  bool get isOffer => status == 'offered';

  factory DriverOfferEvent.fromJson(Map<String, dynamic> j) => DriverOfferEvent(
    orderId: _str(j['order_id']),
    status: _str(j['status']),
    at: _dateOrNull(j['at']) ?? DateTime.now(),
  );
}

/// [DriverOfferEvent]'s ride half.
///
/// A driver's one `/drivers/me/events` connection carries both offer kinds —
/// see the backend's handleDriverEvents — named `ride_offer` on the wire so a
/// client's parser can never mistake one for the other. Declared here rather
/// than in a ride-specific file only because [OrderEvent] is `sealed`, and
/// Dart requires every subtype of a sealed class to live in the same library
/// as the declaration.
class RideOfferEvent extends OrderEvent {
  const RideOfferEvent({
    required this.rideId,
    required this.status,
    required this.at,
  });

  final String rideId;

  /// The assignment's status - offered, accepted, declined, expired or
  /// cancelled. Not a [RideStatus]: an assignment can be `expired`, which no
  /// ride ever is.
  final String status;

  final DateTime at;

  bool get isOffer => status == 'offered';

  factory RideOfferEvent.fromJson(Map<String, dynamic> j) => RideOfferEvent(
    rideId: _str(j['ride_id']),
    status: _str(j['status']),
    at: _dateOrNull(j['at']) ?? DateTime.now(),
  );
}

/// The ride a driver is CARRYING changing status — a customer's cancel,
/// chiefly. Named `ride_status` on the wire, distinct from [RideOfferEvent]'s
/// `ride_offer`: this is not a nudge about the offer queue, it is the one
/// ride already accepted moving under the driver without them touching it.
///
/// Unlike [RideOfferEvent.status] this genuinely is a [RideStatus] — the
/// backend only raises this frame from the ride row's own status column, so
/// there is no `expired`/`declined` assignment vocabulary to fall outside it.
class RideStatusEvent extends OrderEvent {
  const RideStatusEvent({
    required this.rideId,
    required this.status,
    required this.at,
  });

  final String rideId;
  final RideStatus status;
  final DateTime at;

  factory RideStatusEvent.fromJson(Map<String, dynamic> j) => RideStatusEvent(
    rideId: _str(j['ride_id']),
    status: RideStatus.parse(_str(j['status'])),
    at: _dateOrNull(j['at']) ?? DateTime.now(),
  );
}

/// Where the driver carrying this order has got to.
///
/// Carries the position itself rather than a nudge to re-read: a position is
/// stale by the time a round trip has fetched it, and one driver moving would
/// otherwise set off a GET from every watcher at once. Raised by the trigger in
/// backend migration 0024.
class DriverLocationEvent extends OrderEvent {
  const DriverLocationEvent({
    required this.orderId,
    required this.driverId,
    required this.latitude,
    required this.longitude,
    required this.at,
  });

  final String orderId;
  final String driverId;
  final double latitude;
  final double longitude;

  /// When the driver's phone recorded it, not when it arrived here.
  final DateTime at;

  factory DriverLocationEvent.fromJson(Map<String, dynamic> j) =>
      DriverLocationEvent(
        orderId: _str(j['order_id']),
        driverId: _str(j['driver_id']),
        latitude: _doubleOrNull(j['latitude']) ?? 0,
        longitude: _doubleOrNull(j['longitude']) ?? 0,
        at: _dateOrNull(j['at']) ?? DateTime.now(),
      );
}
