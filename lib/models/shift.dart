int _int(Object? v, [int fallback = 0]) =>
    v is int ? v : (v is num ? v.toInt() : fallback);

int? _intOrNull(Object? v) => v is num ? v.toInt() : null;

String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;

DateTime? _dateOrNull(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// One person's stretch on one till.
///
/// A shop runs in shifts: somebody opens the drawer with a float they counted,
/// sells, and hands over or counts out and goes home. Until this existed the
/// till was signed in as whoever last touched it, indefinitely, and an order
/// recorded who the customer was but never who served them — so a drawer that
/// came up short at the end of a week had nothing behind it to look at.
class Shift {
  const Shift({
    required this.id,
    required this.storeId,
    required this.userId,
    required this.openedAt,
    this.closedAt,
    this.openingFloatCents = 0,
    this.countedCashCents,
    this.notes,
    this.cashierName,
    this.takings,
  });

  final String id;
  final String storeId;
  final String userId;

  final DateTime openedAt;
  final DateTime? closedAt;

  /// What was counted into the drawer to start with. **Not takings**, and it
  /// must never be added to them.
  final int openingFloatCents;

  /// What was counted out at the end. Null until somebody has cashed out.
  final int? countedCashCents;

  final String? notes;

  /// Filled in on the history, where the person matters more than the id.
  final String? cashierName;

  /// Filled in on the routes that report. Null elsewhere, because it costs an
  /// aggregate over the shift's orders.
  final ShiftTakings? takings;

  bool get isOpen => closedAt == null;

  Duration get length => (closedAt ?? DateTime.now()).difference(openedAt);

  factory Shift.fromJson(Map<String, dynamic> j) => Shift(
    id: j['id'] as String? ?? '',
    storeId: j['store_id'] as String? ?? '',
    userId: j['user_id'] as String? ?? '',
    openedAt: _dateOrNull(j['opened_at']) ?? DateTime.now(),
    closedAt: _dateOrNull(j['closed_at']),
    openingFloatCents: _int(j['opening_float_cents']),
    countedCashCents: _intOrNull(j['counted_cash_cents']),
    notes: _strOrNull(j['notes']),
    cashierName: _strOrNull(j['cashier_name']),
    takings: j['takings'] is Map<String, dynamic>
        ? ShiftTakings.fromJson(j['takings'] as Map<String, dynamic>)
        : null,
  );
}

/// What one shift sold, split by how it was paid for.
///
/// The split matters more than the total: only the cash half should be in the
/// drawer, and measuring a physical count against anything else produces a
/// discrepancy that was never real.
class ShiftTakings {
  const ShiftTakings({
    this.orders = 0,
    this.totalCents = 0,
    this.cashCents = 0,
    this.cardCents = 0,
    this.mobileMoneyCents = 0,
    this.otherCents = 0,
  });

  final int orders;
  final int totalCents;
  final int cashCents;
  final int cardCents;

  /// A till's Transfer tender — payment_method 'mobile_money', broken out
  /// from [otherCents] rather than folded into it: a till only ever rings
  /// up cash, card or transfer (see Tender.dominantMethod), so before this
  /// split "other" silently WAS transfer on every real shift, with no
  /// receipt line to show for it.
  final int mobileMoneyCents;

  /// Genuinely unclassified sales now: no payment method recorded, or one
  /// that is neither cash, card, nor mobile_money.
  final int otherCents;

  factory ShiftTakings.fromJson(Map<String, dynamic> j) => ShiftTakings(
    orders: _int(j['orders']),
    totalCents: _int(j['total_cents']),
    cashCents: _int(j['cash_cents']),
    cardCents: _int(j['card_cents']),
    mobileMoneyCents: _int(j['mobile_money_cents']),
    otherCents: _int(j['other_cents']),
  );
}

/// One ingredient's movement over a session, by reason.
///
/// Split by reason rather than netted: "12 chickens left the building" and
/// "9 sold, 3 dropped" are different conversations, and one number tells the
/// second story as the first.
class ShiftStockLine {
  const ShiftStockLine({
    required this.ingredientId,
    required this.name,
    required this.unit,
    required this.reason,
    required this.delta,
  });

  final String ingredientId;
  final String name;
  final String unit;

  /// received | sale | void | wastage | count | adjustment
  final String reason;

  /// Signed, and a string because the server's column is a decimal — parsing
  /// it as a double here would be the same rounding risk one layer later.
  /// Negative for stock that left.
  final String delta;

  factory ShiftStockLine.fromJson(Map<String, dynamic> j) => ShiftStockLine(
    ingredientId: j['ingredient_id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    unit: j['unit'] as String? ?? '',
    reason: j['reason'] as String? ?? '',
    delta: j['delta']?.toString() ?? '0',
  );
}

/// One product's or counter service's total during a session.
///
/// The other half of [ShiftTakings]: that answers "how much", grouped by
/// payment method; this answers "of what", grouped by item. [productId] is
/// null for a counter service (Cashback, Flash, an airtime voucher) and for
/// a product since deleted — [name] is always set, snapshotted onto the
/// order line when it was rung up.
class ShiftItemLine {
  const ShiftItemLine({
    this.productId,
    required this.name,
    required this.quantity,
    required this.totalCents,
  });

  final String? productId;
  final String name;
  final int quantity;
  final int totalCents;

  factory ShiftItemLine.fromJson(Map<String, dynamic> j) => ShiftItemLine(
    productId: _strOrNull(j['product_id']),
    name: j['name'] as String? ?? '',
    quantity: _int(j['quantity']),
    totalCents: _int(j['total_cents']),
  );
}

/// A shift with its takings worked out — what a cashier sees when cashing out.
class ShiftSummary {
  const ShiftSummary({
    required this.shift,
    required this.takings,
    required this.expectedCashCents,
    this.stock = const [],
    this.items = const [],
    this.varianceCents,
  });

  final Shift shift;
  final ShiftTakings takings;

  /// What moved on the shelves during this session. Empty where nothing did,
  /// or where a shop does not track stock at all.
  final List<ShiftStockLine> stock;

  /// What was actually rung up, one row per product or counter service.
  final List<ShiftItemLine> items;

  /// The float plus the cash taken. What should be in the drawer.
  final int expectedCashCents;

  /// Counted minus expected: negative is short, positive is over. **Null until
  /// the drawer has been counted** — "balanced" and "nobody counted" are
  /// different facts and must not render the same.
  final int? varianceCents;

  bool get balanced => varianceCents == 0;

  factory ShiftSummary.fromJson(Map<String, dynamic> j) => ShiftSummary(
    shift: Shift.fromJson(
      (j['shift'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    takings: ShiftTakings.fromJson(
      (j['takings'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    stock: (j['stock'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(ShiftStockLine.fromJson)
        .toList(),
    items: (j['items'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(ShiftItemLine.fromJson)
        .toList(),
    expectedCashCents: _int(j['expected_cash_cents']),
    varianceCents: _intOrNull(j['variance_cents']),
  );
}

/// Who is on the till right now, as the waiting screen asks it.
///
/// Deliberately thin: a name and a time, no id and no takings. The route is
/// unauthenticated because the device is at a counter whose last cashier has
/// gone home, so it must not answer with anything a stranger should not have.
class CurrentShift {
  const CurrentShift({
    required this.id,
    required this.openedAt,
    required this.cashierName,
  });

  final String id;
  final DateTime openedAt;
  final String cashierName;

  static CurrentShift? fromJson(Map<String, dynamic> j) {
    final shift = j['shift'];
    if (shift is! Map) return null;
    final map = shift.cast<String, dynamic>();
    final id = map['id'];
    if (id is! String) return null;
    return CurrentShift(
      id: id,
      openedAt: _dateOrNull(map['opened_at']) ?? DateTime.now(),
      cashierName: _strOrNull(map['cashier_name']) ?? 'Somebody',
    );
  }
}

/// The answer to opening a shift: the shift, and the session that makes this
/// device that cashier.
/// Somebody signed in with an access code, without taking a drawer.
///
/// **A kitchen needs identity, not a till.** A ticket moved to "ready" is
/// somebody saying so, and the board records who - but a kitchen has no float
/// to count and no cash to hand over, and opening a shift for it would take the
/// counter's slot: one shop has one open shift, deliberately, because that is
/// what makes a handover mean anything.
class StaffSession {
  const StaffSession({
    required this.token,
    required this.expiresAt,
    required this.userId,
    required this.name,
  });

  final String token;
  final DateTime expiresAt;
  final String userId;
  final String name;

  factory StaffSession.fromJson(Map<String, dynamic> j) => StaffSession(
    token: (j['token'] ?? '').toString(),
    expiresAt:
        DateTime.tryParse((j['expires_at'] ?? '').toString()) ?? DateTime.now(),
    userId: (j['user_id'] ?? '').toString(),
    name: (j['name'] ?? '').toString(),
  );
}

class OpenedShift {
  const OpenedShift({
    required this.shift,
    required this.token,
    required this.expiresAt,
  });

  final Shift shift;
  final String token;
  final DateTime expiresAt;

  factory OpenedShift.fromJson(Map<String, dynamic> j) => OpenedShift(
    shift: Shift.fromJson(
      (j['shift'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    token: j['token'] as String? ?? '',
    expiresAt:
        _dateOrNull(j['expires_at']) ??
        DateTime.now().add(const Duration(hours: 12)),
  );
}
