import 'order.dart';

int _int(Object? v, [int fallback = 0]) =>
    v is int ? v : (v is num ? v.toInt() : fallback);

String _str(Object? v, [String fallback = '']) => v is String ? v : fallback;

/// What the admin dashboard draws — `GET /admin/orders/stats`.
///
/// **Aggregated server-side, over everything the filter selects.** The
/// alternative is summing whatever page of orders happens to be loaded, which
/// produces a figure that changes when somebody scrolls — a number nobody can
/// act on, presented as if they could.
class OrderStats {
  const OrderStats({
    required this.orders,
    required this.revenueCents,
    required this.markupCents,
    required this.deliveryFeeCents,
    required this.tipCents,
    required this.customers,
    required this.averageOrderCents,
    required this.byStatus,
    required this.byFulfilment,
    required this.byPayment,
    required this.byChannel,
    required this.byStore,
    required this.byDay,
  });

  final int orders;

  /// The sum of order totals — what customers paid.
  final int revenueCents;

  /// The platform's share, **already inside** the subtotals that make up
  /// [revenueCents]. Stores are owed the difference; adding the two together
  /// counts the fee twice.
  final int markupCents;

  final int deliveryFeeCents;
  final int tipCents;

  /// Distinct customers. Till sales have none, so this is "how many people
  /// ordered through the app", not "how many were served".
  final int customers;

  final int averageOrderCents;

  final List<StatBucket> byStatus;
  final List<StatBucket> byFulfilment;
  final List<StatBucket> byPayment;
  final List<StatBucket> byChannel;
  final List<StatBucket> byStore;

  /// Newest-first is wrong for a trend, so this is re-sorted by key on parse.
  final List<StatBucket> byDay;

  /// What the stores between them earned: the takings less the platform's cut.
  int get storeEarningsCents => revenueCents - markupCents;

  bool get isEmpty => orders == 0;

  factory OrderStats.fromJson(Map<String, dynamic> j) {
    List<StatBucket> buckets(String key) => ((j[key] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .map(StatBucket.fromJson)
        .toList();

    final days = buckets('by_day')..sort((a, b) => a.key.compareTo(b.key));

    return OrderStats(
      orders: _int(j['orders']),
      revenueCents: _int(j['revenue_cents']),
      markupCents: _int(j['markup_cents']),
      deliveryFeeCents: _int(j['delivery_fee_cents']),
      tipCents: _int(j['tip_cents']),
      customers: _int(j['customers']),
      averageOrderCents: _int(j['average_order_cents']),
      byStatus: buckets('by_status'),
      byFulfilment: buckets('by_fulfilment_type'),
      byPayment: buckets('by_payment_method'),
      byChannel: buckets('by_channel'),
      byStore: buckets('by_store'),
      byDay: days,
    );
  }

  static const empty = OrderStats(
    orders: 0,
    revenueCents: 0,
    markupCents: 0,
    deliveryFeeCents: 0,
    tipCents: 0,
    customers: 0,
    averageOrderCents: 0,
    byStatus: [],
    byFulfilment: [],
    byPayment: [],
    byChannel: [],
    byStore: [],
    byDay: [],
  );
}

/// One row of a breakdown.
class StatBucket {
  const StatBucket({
    required this.key,
    required this.label,
    required this.orders,
    required this.revenueCents,
  });

  /// The value to filter by when this row is tapped — a status, a store id, a
  /// payment method. Separate from [label] because the by-store breakdown
  /// labels a UUID with a shop's name.
  final String key;

  final String label;
  final int orders;
  final int revenueCents;

  factory StatBucket.fromJson(Map<String, dynamic> j) => StatBucket(
    key: _str(j['key']),
    label: _str(j['label']),
    orders: _int(j['orders']),
    revenueCents: _int(j['revenue_cents']),
  );
}

/// What the dashboard is looking at.
///
/// The same filter drives the figures and the list under them, so tapping a
/// number and seeing the orders behind it cannot disagree with it.
class OrderQuery {
  const OrderQuery({
    this.storeId,
    this.status,
    this.fulfilmentType,
    this.paymentMethod,
    this.paymentStatus,
    this.channel,
    this.customer,
    this.from,
    this.to,
  });

  final String? storeId;
  final OrderStatus? status;
  final String? fulfilmentType;
  final String? paymentMethod;
  final String? paymentStatus;
  final String? channel;

  /// A phone number, an email or a name — whatever an operator has in front of
  /// them when somebody rings up about an order. Matched as a substring, and
  /// digits against digits, because a number is written 0821234567 as often as
  /// +27 82 123 4567 and nobody remembers which the shop stored.
  final String? customer;

  /// Inclusive.
  final DateTime? from;

  /// Exclusive, so "today" and "yesterday" tile without the midnight order
  /// landing in both.
  final DateTime? to;

  bool get isFiltered =>
      storeId != null ||
      status != null ||
      fulfilmentType != null ||
      paymentMethod != null ||
      paymentStatus != null ||
      channel != null ||
      customer != null ||
      from != null;

  Map<String, dynamic> toQuery() => {
    'store_id': ?storeId,
    if (status != null) 'status': status!.wire,
    'fulfilment_type': ?fulfilmentType,
    'payment_method': ?paymentMethod,
    'payment_status': ?paymentStatus,
    'channel': ?channel,
    'customer': ?customer,
    if (from != null) 'from': from!.toUtc().toIso8601String(),
    if (to != null) 'to': to!.toUtc().toIso8601String(),
  };

  OrderQuery copyWith({
    String? storeId,
    bool clearStore = false,
    OrderStatus? status,
    bool clearStatus = false,
    String? fulfilmentType,
    bool clearFulfilment = false,
    String? paymentMethod,
    bool clearPayment = false,
    String? paymentStatus,
    bool clearPaymentStatus = false,
    String? channel,
    bool clearChannel = false,
    String? customer,
    bool clearCustomer = false,
    DateTime? from,
    DateTime? to,
    bool clearRange = false,
  }) => OrderQuery(
    storeId: clearStore ? null : (storeId ?? this.storeId),
    status: clearStatus ? null : (status ?? this.status),
    fulfilmentType: clearFulfilment
        ? null
        : (fulfilmentType ?? this.fulfilmentType),
    paymentMethod: clearPayment ? null : (paymentMethod ?? this.paymentMethod),
    paymentStatus: clearPaymentStatus
        ? null
        : (paymentStatus ?? this.paymentStatus),
    channel: clearChannel ? null : (channel ?? this.channel),
    customer: clearCustomer ? null : (customer ?? this.customer),
    from: clearRange ? null : (from ?? this.from),
    to: clearRange ? null : (to ?? this.to),
  );
}

/// The ranges the dashboard offers.
///
/// Named rather than a date picker, because every one of these is a question
/// somebody actually asks — "how did today go", "how was last week" — and a
/// picker makes them answer it twice.
enum StatsRange {
  today,
  sevenDays,
  thirtyDays,
  all;

  String get label => switch (this) {
    today => 'Today',
    sevenDays => '7 days',
    thirtyDays => '30 days',
    all => 'All time',
  };

  /// Local midnight, so a day's trade is the day the shop had.
  (DateTime?, DateTime?) bounds(DateTime now) {
    final midnight = DateTime(now.year, now.month, now.day);
    return switch (this) {
      today => (midnight, midnight.add(const Duration(days: 1))),
      sevenDays => (midnight.subtract(const Duration(days: 6)), null),
      thirtyDays => (midnight.subtract(const Duration(days: 29)), null),
      all => (null, null),
    };
  }
}
