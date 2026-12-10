import 'cart.dart';
import 'order.dart';

/// The body of `POST /orders` for a till sale.
///
/// **It carries no prices.** The server reads every price from the catalogue
/// inside the transaction that writes the order; a client-supplied total would
/// be a client-supplied discount. The consequence is that a total computed here
/// against a stale catalogue **can come back different**, and the checkout has
/// to show that rather than quietly overwrite a receipt it already printed.
class PosOrderRequest {
  const PosOrderRequest({
    required this.storeId,
    required this.clientOrderId,
    required this.fulfilmentType,
    required this.lines,
    required this.placedOfflineAt,
    this.services = const [],
    this.customerName,
    this.customerPhone,
    this.notes,
    this.paymentMethod,
    this.deliveryAddressLine1,
    this.deliveryAddressLine2,
    this.deliveryCity,
    this.deliveryLatitude,
    this.deliveryLongitude,
    this.deliveryInstructions,
    this.handedOver = false,
    this.customChargeIds = const [],
  }) : _raw = null;

  /// Rebuilds a request from the JSON a queued sale was stored as.
  ///
  /// The sync queue keeps the wire body rather than a serialised object,
  /// deliberately: a sale queued by an older build still replays after an
  /// update, because the server's contract is far more stable than this app's
  /// model classes. That only works if the stored body is sent back untouched,
  /// which is what this constructor is for.
  const PosOrderRequest.raw({
    required this.clientOrderId,
    required Map<String, dynamic> json,
  }) : _raw = json,
       storeId = '',
       fulfilmentType = '',
       lines = const [],
       placedOfflineAt = null,
       services = const [],
       customerName = null,
       customerPhone = null,
       notes = null,
       paymentMethod = null,
       deliveryAddressLine1 = null,
       deliveryAddressLine2 = null,
       deliveryCity = null,
       deliveryLatitude = null,
       deliveryLongitude = null,
       deliveryInstructions = null,
       handedOver = false,
       customChargeIds = const [];

  final Map<String, dynamic>? _raw;

  final String storeId;

  /// Counter services in the basket — cash back, a Flash voucher, airtime —
  /// alone or beside [lines], all in this one order.
  ///
  /// **The one amount this app sends.** Everything else here carries no price
  /// on purpose, because the server prices from the catalogue — but there is no
  /// catalogue row for "R200 of cash", and no price to look up. What the shop
  /// CHARGES for the service is still never sent: the server reads that from
  /// the store's own settings.
  final List<ServiceLine> services;

  /// **Generated on the till, before the first attempt.** The server dedupes on
  /// it, which is the only thing that makes retrying a timed-out POST safe: a
  /// till that loses its network mid-request cannot tell "never arrived" from
  /// "arrived, reply lost", and without this the choice is between risking a
  /// double sale and risking losing one.
  ///
  /// It must survive a retry unchanged. Minting a fresh id on the second
  /// attempt defeats the entire mechanism.
  final String clientOrderId;

  /// `pickup` for a take-away, `dine_in` for a sit-in, `delivery` for the rare
  /// counter order somebody wants driven.
  final String fulfilmentType;

  final List<CartLine> lines;

  /// **When the till recorded the sale, which is not when the server heard
  /// about it.** A day's takings must be bucketed by this, not by `created_at`,
  /// or a queue that drained at 09:00 puts last night's trade on today.
  ///
  /// Null only on a [PosOrderRequest.raw], where the stored body already
  /// carries it.
  final DateTime? placedOfflineAt;

  final String? customerName;
  final String? customerPhone;
  final String? notes;
  final String? paymentMethod;

  final String? deliveryAddressLine1;
  final String? deliveryAddressLine2;
  final String? deliveryCity;
  final double? deliveryLatitude;
  final double? deliveryLongitude;
  final String? deliveryInstructions;

  /// Whether the customer walked away with this rather than waiting for it.
  ///
  /// **A till rings up two different kinds of order.** Food the kitchen still
  /// has to make, and a cold drink out of the fridge that is in somebody's hand
  /// before the drawer shuts. The server starts the first at `confirmed` so a
  /// kitchen picks it up, and the second at `delivered`, because there was
  /// never a moment when it was waiting for anything.
  ///
  /// Carried in the request rather than applied afterwards: a sale rung up
  /// offline is replayed from its stored body, and a follow-up status call
  /// would have nothing to attach to until the queue drained.
  final bool handedOver;

  /// store_custom_charges ids to add to this sale beyond whatever a
  /// matching trigger already applies on its own — a cashier adding a
  /// no-trigger charge, or a triggered one that does not currently match.
  /// Sibling to [lines], not [services]: a charge sits alongside real items,
  /// and the server refuses it on a sale of services alone. There is no
  /// matching "exclude" list: a matching trigger
  /// cannot be waived from this client — see TillBasket.selectedCustomChargeIds.
  final List<String> customChargeIds;

  Map<String, dynamic> toJson() {
    // A replayed sale is sent back byte for byte as it was stored, so an
    // update to this class cannot change what a queued order means.
    final stored = _raw;
    if (stored != null) return stored;

    return {
      'store_id': storeId,
      'channel': OrderChannel.pos.wire,
      'client_order_id': clientOrderId,
      'placed_offline_at': (placedOfflineAt ?? DateTime.now())
          .toUtc()
          .toIso8601String(),
      'fulfilment_type': fulfilmentType,
      if (handedOver) 'handed_over': true,
      // A walk-in has no account. The column is nullable and the create path
      // accepts a null customer for `channel = 'pos'`.
      'customer_name': customerName ?? 'Counter',
      if (customerPhone != null && customerPhone!.isNotEmpty)
        'customer_phone': customerPhone,
      if (notes != null && notes!.isNotEmpty) 'notes': notes,
      if (paymentMethod != null) 'payment_method': paymentMethod,
      if (deliveryAddressLine1 != null)
        'delivery_address_line1': deliveryAddressLine1,
      if (deliveryAddressLine2 != null)
        'delivery_address_line2': deliveryAddressLine2,
      if (deliveryCity != null) 'delivery_city': deliveryCity,
      if (deliveryLatitude != null) 'delivery_latitude': deliveryLatitude,
      if (deliveryLongitude != null) 'delivery_longitude': deliveryLongitude,
      if (deliveryInstructions != null)
        'delivery_instructions': deliveryInstructions,
      // Items and services side by side: the server prices each service's
      // own fee on it, and a payment-method fee once on the whole sale.
      if (services.isNotEmpty)
        'services': [for (final s in services) s.toJson()],
      if (lines.isNotEmpty || services.isEmpty)
        'items': [for (final l in lines) l.toOrderItemJson()],
      // A cashier's charges apply to the items; the server refuses them on
      // a sale of services alone.
      if (lines.isNotEmpty && customChargeIds.isNotEmpty)
        'custom_charge_ids': customChargeIds,
    };
  }
}

/// Where a counter delivery is going.
///
/// Text only, and deliberately: a cashier taking an address over a counter has
/// a street and a suburb, not a pair of coordinates, and demanding a map pin
/// before a sale can be rung up would stop the sale. Dispatch copes -- an order
/// whose address has no coordinates is measured from the STORE instead, which
/// is where the pickup is and near enough for a shop that delivers locally.
class DeliveryAddress {
  const DeliveryAddress({required this.line1, this.city, this.instructions});

  final String line1;
  final String? city;
  final String? instructions;

  bool get isEmpty => line1.trim().isEmpty;
}

/// A counter service and the amount somebody typed at the keypad.
class ServiceLine {
  const ServiceLine({
    required this.kind,
    required this.amountCents,
    this.quantity = 1,
    this.variant,
  });

  /// `cashback`, `flash`, or `airtime`. The server rejects anything else,
  /// including the `service_fee` it adds itself.
  final String kind;

  /// The PER-UNIT amount. For Cashback/Flash, quantity is always 1, so this
  /// is simply the amount typed — unchanged from before this field existed.
  final int amountCents;

  /// How many units were sold at [amountCents] each. Airtime can ring up
  /// several vouchers of the same network and face value in one sale;
  /// everything else is exactly one.
  final int quantity;

  /// Set only for a kind with more than one sellable variant — see
  /// AirtimeNetwork.variantKey. Ties this sale to the same stock an admin
  /// links an ingredient to on the Stock tab.
  final String? variant;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'amount_cents': amountCents,
    'quantity': quantity,
    'variant': variant,
  };
}

/// The body of `POST /orders/{id}/payment`.
///
/// Idempotent on [clientPaymentId] for the same reason [PosOrderRequest] is on
/// its client id: a drawer that opened and a payment that was not recorded is
/// the worst outcome available.
class PaymentRequest {
  const PaymentRequest({
    required this.clientPaymentId,
    required this.paymentStatus,
    required this.paymentMethod,
  });

  final String clientPaymentId;
  final String paymentStatus; // paid | refunded | failed
  final String paymentMethod; // cash | card | mobile_money | wallet

  Map<String, dynamic> toJson() => {
    'client_payment_id': clientPaymentId,
    'payment_status': paymentStatus,
    'payment_method': paymentMethod,
  };
}

/// How a sale was settled, in the till's own terms.
///
/// The server records one `payment_method` per order. A split — part cash, part
/// card — has no representation in the schema, so the order is recorded against
/// whichever method took the most and the breakdown is kept in the local
/// session for the cashout to reconcile against. That is a real limitation
/// rather than an oversight: reporting on splits needs a payments table, not a
/// column.
class Tender {
  const Tender({
    this.cashCents = 0,
    this.cardCents = 0,
    this.transferCents = 0,
  });

  final int cashCents;
  final int cardCents;
  final int transferCents;

  int get totalCents => cashCents + cardCents + transferCents;

  bool get isSplit =>
      [cashCents, cardCents, transferCents].where((c) => c > 0).length > 1;

  /// What to record on the order: the method that carried the largest share.
  String get dominantMethod {
    if (cashCents >= cardCents && cashCents >= transferCents) return 'cash';
    if (cardCents >= transferCents) return 'card';
    return 'mobile_money';
  }

  /// Whether this covers [total] exactly. Over-tendering is change, and is
  /// handled by the drawer rather than by the order.
  bool covers(int total) => totalCents == total;

  Map<String, dynamic> toJson() => {
    'cash_cents': cashCents,
    'card_cents': cardCents,
    'transfer_cents': transferCents,
  };

  factory Tender.fromJson(Map<String, dynamic> j) => Tender(
    cashCents: (j['cash_cents'] as num?)?.toInt() ?? 0,
    cardCents: (j['card_cents'] as num?)?.toInt() ?? 0,
    transferCents: (j['transfer_cents'] as num?)?.toInt() ?? 0,
  );

  Tender copyWith({int? cashCents, int? cardCents, int? transferCents}) =>
      Tender(
        cashCents: cashCents ?? this.cashCents,
        cardCents: cardCents ?? this.cardCents,
        transferCents: transferCents ?? this.transferCents,
      );
}
