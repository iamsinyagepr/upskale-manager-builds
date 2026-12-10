// Catalogue models. Field names map to snake_case JSON.
//
// Ported from the customer app (`frontend/lib/models/catalogue.dart`), which
// already parses this exact wire format. Kept deliberately close to it: the two
// apps read the same endpoints, and a divergence here would show up as one of
// them mispricing an item.
//
// The API uses `omitempty`, so an unset optional field is ABSENT from the
// object rather than present as null. Every `fromJson` below treats a missing
// key and an explicit null identically.

int _int(Object? v, [int fallback = 0]) =>
    v is int ? v : (v is num ? v.toInt() : fallback);

int? _intOrNull(Object? v) => v is int ? v : (v is num ? v.toInt() : null);

double _double(Object? v, [double fallback = 0]) =>
    v is num ? v.toDouble() : fallback;

double? _doubleOrNull(Object? v) => v is num ? v.toDouble() : null;

bool _bool(Object? v, [bool fallback = false]) => v is bool ? v : fallback;

String _str(Object? v, [String fallback = '']) => v is String ? v : fallback;

String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;

class Store {
  const Store({
    required this.id,
    required this.name,
    required this.slug,
    this.description,
    this.phone,
    this.email,
    this.logoUrl,
    this.bannerUrl,
    this.themePrimaryColor,
    this.themePrimaryInkColor,
    this.themeFontFamily,
    this.displayImageUrl,
    this.addressLine1,
    this.city,
    this.region,
    this.country,
    this.postalCode,
    this.latitude,
    this.longitude,
    required this.currency,
    required this.status,
    required this.isOpen,
    this.opensAt,
    this.closesAt,
    required this.deliveryFeeCents,
    required this.minOrderCents,
    this.deliveryBaseFeeCents = 0,
    this.deliveryPerKmCents = 0,
    this.deliveryMinFeeCents = 0,
    this.deliveryMaxFeeCents,
    this.deliveryRadiusKm,
    this.deliveryMode = 'distance',
    required this.prepTimeMinutes,
    required this.rating,
    required this.ratingCount,
    required this.markupRate,
    required this.markupType,
    this.brandId,
    this.autoSyncPrice = true,
    this.acceptsOnline = false,
    this.acceptsCard = true,
    this.acceptsCash = true,
    this.acceptsTransfer = true,
    this.acceptsDelivery = true,
    this.acceptsCollect = true,
    this.cuisines = const [],
  });

  final String id;
  final String name;
  final String slug;
  final String? description;
  final String? phone;
  final String? email;
  final String? logoUrl;
  final String? bannerUrl;

  /// Runtime-configurable theme — see migration 0053 on live-upskale-labs.
  /// Read live by storefront-template on every load; null means that
  /// repo's own tokens.css fallback applies.
  final String? themePrimaryColor;
  final String? themePrimaryInkColor;
  final String? themeFontFamily;

  final String? addressLine1;
  final String? city;
  final String? region;
  final String? country;
  final String? postalCode;

  /// Null on 4 of the 26 live stores. Without coordinates there is no distance
  /// to price a delivery on, and [deliveryFeeCents] stands in.
  final double? latitude;
  final double? longitude;

  /// Drives all money formatting. Never hardcode the symbol.
  final String currency;
  final String status; // active | inactive | suspended
  final bool isOpen;
  final String? opensAt; // 'HH:MM' - not a timestamp
  final String? closesAt;

  /// The FALLBACK fee, charged only when there is no distance to price on.
  final int deliveryFeeCents;
  final int minOrderCents;

  /// Distance pricing, applied by `deliveryFeeFor` in core/pricing.dart and
  /// re-derived server-side at order time.
  final int deliveryBaseFeeCents;
  final int deliveryPerKmCents;
  final int deliveryMinFeeCents;

  /// Null means uncapped.
  final int? deliveryMaxFeeCents;

  /// How far this store delivers. Null means no limit.
  final double? deliveryRadiusKm;

  /// Which of the above (`distance`) or this store's own named-place list
  /// (`preset`, see `StoreDeliveryPreset`) actually prices a delivery. Both
  /// sets of columns exist regardless of which is active, so switching back
  /// loses nothing. Not yet read when a real order is priced.
  final String deliveryMode;

  /// 0 on every live store, because the seeder never filled it. A manager app
  /// that lets a store set it truthfully is the fix.
  final int prepTimeMinutes;
  final double rating; // 0 when ratingCount == 0
  final int ratingCount;

  /// TipTap's share, 8-13.5%. Already applied to every
  /// [Product.displayPriceCents] server-side — applying it again double-charges.
  ///
  /// **Zero-rated on POS orders.** A counter sale was brokered by nobody, so
  /// `channel = 'pos'` prices at [Product.priceCents]. See `core/pricing.dart`.
  final double markupRate;
  final String markupType;

  /// The franchise whose menu this shop sells, or null where it keeps its own.
  final String? brandId;

  bool get hasBrand => brandId != null; // 'percentage' | 'fixed'

  /// Whether this store accepts an automatic brand price push going
  /// forward. A price it has already set its own way is untouched
  /// regardless — this only gates the items that have always matched the
  /// brand's. Meaningless without [hasBrand].
  final bool autoSyncPrice;

  /// Which payment methods this store accepts. Config only for now — nothing
  /// in the till's payment picker or order pricing reads these yet.
  /// [acceptsOnline] is a placeholder ahead of any online provider actually
  /// being wired up.
  final bool acceptsOnline;
  final bool acceptsCard;
  final bool acceptsCash;
  final bool acceptsTransfer;

  /// Whether this store takes each fulfilment type at all. Unlike the
  /// payment flags above, these ARE enforced when an order is placed — see
  /// loadStoreForOrder on live-upskale-labs.
  final bool acceptsDelivery;
  final bool acceptsCollect;

  /// Card art: a photo of the food, falling back to the logo.
  final String? displayImageUrl;

  /// Not editable through PATCH today — a backend change if the app needs it.
  final List<String> cuisines;

  bool get acceptsOrders => isOpen && status == 'active';
  bool get hasRating => ratingCount > 0;
  bool get hasCoordinates => latitude != null && longitude != null;

  factory Store.fromJson(Map<String, dynamic> j) => Store(
    id: _str(j['id']),
    name: _str(j['name']),
    slug: _str(j['slug']),
    description: _strOrNull(j['description']),
    phone: _strOrNull(j['phone']),
    email: _strOrNull(j['email']),
    logoUrl: _strOrNull(j['logo_url']),
    bannerUrl: _strOrNull(j['banner_url']),
    themePrimaryColor: _strOrNull(j['theme_primary_color']),
    themePrimaryInkColor: _strOrNull(j['theme_primary_ink_color']),
    themeFontFamily: _strOrNull(j['theme_font_family']),
    displayImageUrl: _strOrNull(j['display_image_url']),
    addressLine1: _strOrNull(j['address_line1']),
    city: _strOrNull(j['city']),
    region: _strOrNull(j['region']),
    country: _strOrNull(j['country']),
    postalCode: _strOrNull(j['postal_code']),
    latitude: _doubleOrNull(j['latitude']),
    longitude: _doubleOrNull(j['longitude']),
    currency: _str(j['currency'], 'ZAR'),
    status: _str(j['status'], 'active'),
    isOpen: _bool(j['is_open']),
    opensAt: _strOrNull(j['opens_at']),
    closesAt: _strOrNull(j['closes_at']),
    deliveryFeeCents: _int(j['delivery_fee_cents']),
    minOrderCents: _int(j['min_order_cents']),
    deliveryBaseFeeCents: _int(j['delivery_base_fee_cents']),
    deliveryPerKmCents: _int(j['delivery_per_km_cents']),
    deliveryMinFeeCents: _int(j['delivery_min_fee_cents']),
    deliveryMaxFeeCents: _intOrNull(j['delivery_max_fee_cents']),
    deliveryRadiusKm: _doubleOrNull(j['delivery_radius_km']),
    deliveryMode: _str(j['delivery_mode'], 'distance'),
    prepTimeMinutes: _int(j['prep_time_minutes']),
    rating: _double(j['rating']),
    ratingCount: _int(j['rating_count']),
    markupRate: _double(j['markup_rate']),
    markupType: _str(j['markup_type'], 'percentage'),
    brandId: _strOrNull(j['brand_id']),
    autoSyncPrice: _bool(j['auto_sync_price'], true),
    acceptsOnline: _bool(j['accepts_online'], false),
    acceptsCard: _bool(j['accepts_card'], true),
    acceptsCash: _bool(j['accepts_cash'], true),
    acceptsTransfer: _bool(j['accepts_transfer'], true),
    acceptsDelivery: _bool(j['accepts_delivery'], true),
    acceptsCollect: _bool(j['accepts_collect'], true),
    cuisines: (j['cuisines'] as List? ?? const [])
        .map((e) => e.toString())
        .toList(growable: false),
  );
}

/// One named place a store delivers to at a fixed fee — the `preset` half
/// of [Store.deliveryMode]. No distance, no formula: the fee is simply what
/// is written here.
class StoreDeliveryPreset {
  const StoreDeliveryPreset({
    required this.id,
    required this.storeId,
    required this.placeName,
    required this.feeCents,
  });

  final String id;
  final String storeId;
  final String placeName;
  final int feeCents;

  factory StoreDeliveryPreset.fromJson(Map<String, dynamic> j) =>
      StoreDeliveryPreset(
        id: _str(j['id']),
        storeId: _str(j['store_id']),
        placeName: _str(j['place_name']),
        feeCents: _int(j['fee_cents']),
      );
}

/// One of a store's own named, flat charges — not limited to the four
/// built-in service charges (cashback, flash, airtime, transfer). Same
/// shape as [StoreDeliveryPreset]: a named amount per store, plus a toggle
/// so one can be turned off without deleting it.
class CustomCharge {
  const CustomCharge({
    required this.id,
    required this.storeId,
    required this.name,
    required this.amountCents,
    required this.enabled,
    this.perCents,
    this.minFeeCents,
    this.maxFeeCents,
    this.percentBp,
    this.tiers = const [],
    this.paymentMethods = const [],
    this.fulfilmentTypes = const [],
    this.serviceKinds = const [],
    this.belowCents,
    this.aboveCents,
    this.productMode,
    this.productIds = const [],
  });

  final String id;
  final String storeId;
  final String name;
  final int amountCents;
  final bool enabled;

  /// Null means [amountCents] is a flat fee — the original, and still the
  /// common, shape. Set, [amountCents] becomes "fee for every perCents"
  /// instead — see [feeFor] — the successor to the old ServiceCharge rate
  /// this app's cashback/flash/airtime fees always used, now available to
  /// any charge. Always paired with [minFeeCents]; [maxFeeCents] on top of
  /// them is optional.
  final int? perCents;
  final int? minFeeCents;
  final int? maxFeeCents;

  /// A true percentage of the amount, in basis points (250 = 2.50%) — a
  /// different calculation from [perCents]' rate, never both set at once.
  /// [minFeeCents]/[maxFeeCents] still apply as optional caps.
  final int? percentBp;

  /// Non-empty replaces [amountCents]/[perCents]/[percentBp] entirely: the
  /// fee is whichever tier's band the amount falls in — see [feeFor].
  final List<CustomChargeTier> tiers;

  // --- Conditions (the server's migration 0080) -----------------------
  //
  // What makes a charge apply itself: every condition it sets must match
  // ("Delivery and Card"), and a list matches on any of its values ("Card
  // or Wallet"). None set is a manual charge: a cashier chooses whether to
  // add it. An empty list is a condition the charge doesn't test.

  /// `cash`, `card`, `mobile_money` (a till's Transfer tender — see
  /// Tender.dominantMethod in pos_order.dart), `wallet`, or `online` (not
  /// yet producible by any order, see PaymentMethodOnline on the server).
  final List<String> paymentMethods;

  /// `delivery`, `pickup`, `dine_in` — see FulfilmentType.
  final List<String> fulfilmentTypes;

  /// `cashback`, `flash`, `airtime`: a counter sale, which has no basket —
  /// never beside a fulfilment type, a bound or a product set. See
  /// cash_service.dart's serviceChargeProvider.
  final List<String> serviceKinds;

  /// The items alone come to less than [belowCents]; to [aboveCents] or
  /// more. Both: a band.
  final int? belowCents;
  final int? aboveCents;

  /// `only_listed` applies when every basket product is in [productIds];
  /// `contains_unlisted` when at least one is outside it.
  final String? productMode;
  final List<String> productIds;

  /// No conditions: a cashier chooses.
  bool get isManual =>
      paymentMethods.isEmpty &&
      fulfilmentTypes.isEmpty &&
      serviceKinds.isEmpty &&
      belowCents == null &&
      aboveCents == null &&
      productMode == null;

  /// Tests how it's paid: worked on everything paid that way, services
  /// sold beside the items included (the server's applyCustomCharges).
  bool get testsPayment => paymentMethods.isNotEmpty;

  /// Tests how it's paid and nothing else: priced once across a sale of
  /// services alone (the server's priceServices).
  bool get paymentOnly =>
      paymentMethods.isNotEmpty &&
      fulfilmentTypes.isEmpty &&
      serviceKinds.isEmpty &&
      belowCents == null &&
      aboveCents == null &&
      productMode == null;

  /// Mirrors the backend's ChargeConditions.Matches — for the checkout
  /// preview only. The server evaluates this itself, from the transaction
  /// that writes the order; this exists so the till can show a charge as
  /// already-checked before there is an order to ask about.
  ///
  /// [serviceKind] is null for a merchandise checkout and set for a counter
  /// sale, which has no total, fulfilment type or products: a condition on
  /// any of those never matches it.
  bool triggerMatches({
    required String? paymentMethod,
    required int itemsSubtotalCents,
    String? serviceKind,
    String? fulfilmentType,
    List<String> productIds = const [],
  }) {
    if (isManual) return false;
    final counterSale = serviceKind != null;
    if (productMode != null) {
      if (counterSale || productIds.isEmpty || this.productIds.isEmpty) {
        return false;
      }
      final configured = this.productIds.toSet();
      final hasUnlisted = productIds.any((id) => !configured.contains(id));
      final ok = switch (productMode) {
        'only_listed' => !hasUnlisted,
        'contains_unlisted' => hasUnlisted,
        _ => false,
      };
      if (!ok) return false;
    }
    if (paymentMethods.isNotEmpty &&
        (paymentMethod == null || !paymentMethods.contains(paymentMethod))) {
      return false;
    }
    if (belowCents != null &&
        (counterSale || itemsSubtotalCents >= belowCents!)) {
      return false;
    }
    if (aboveCents != null &&
        (counterSale || itemsSubtotalCents < aboveCents!)) {
      return false;
    }
    if (serviceKinds.isNotEmpty &&
        (!counterSale || !serviceKinds.contains(serviceKind))) {
      return false;
    }
    if (fulfilmentTypes.isNotEmpty &&
        (counterSale ||
            fulfilmentType == null ||
            !fulfilmentTypes.contains(fulfilmentType))) {
      return false;
    }
    return true;
  }

  /// What this charge actually comes to against amount: whichever tier's
  /// band amount falls in when [tiers] is set, a percentage when
  /// [percentBp] is set, [amountCents] flat when neither is set and
  /// [perCents] is null, or a rate-based fee otherwise — "R1 for every R10"
  /// ceiling-divided, floored at [minFeeCents], capped at [maxFeeCents] when
  /// set. The rate and flat branches are ported from the old
  /// ServiceCharge.feeFor — see the server's identically-shaped
  /// CustomCharge.FeeFor, which this must never quietly disagree with: this
  /// is only ever a preview of what the server will actually charge.
  ///
  /// Does not check [enabled] — the same separation the server keeps: a
  /// caller filters to enabled charges before ever asking one for its fee.
  int feeFor(int amount) {
    if (tiers.isNotEmpty) return _feeForTier(amount);
    if (percentBp != null) return _feeForPercent(amount);
    if (perCents == null) return amountCents;
    // A rate against nothing is nothing, minimum included — the minimum
    // corrects a rate that undercharges a small but real sale, not a
    // reason to invent a charge where there was no sale at all.
    if (amount <= 0) return 0;

    var fee = 0;
    if (amountCents > 0 && perCents! > 0) {
      final slices = (amount + perCents! - 1) ~/ perCents!;
      fee = slices * amountCents;
    }
    final min = minFeeCents ?? 0;
    if (fee < min) fee = min;
    final cap = maxFeeCents;
    if (cap != null && fee > cap) fee = cap;
    return fee;
  }

  int _feeForPercent(int amount) {
    if (amount <= 0 || percentBp == null) return 0;
    var fee = (amount * percentBp!) ~/ 10000;
    final min = minFeeCents ?? 0;
    if (fee < min) fee = min;
    final cap = maxFeeCents;
    if (cap != null && fee > cap) fee = cap;
    return fee;
  }

  int _feeForTier(int amount) {
    for (final t in tiers) {
      if (t.upperBoundCents == null || amount <= t.upperBoundCents!) {
        return t.feeCents;
      }
    }
    return 0;
  }

  factory CustomCharge.fromJson(Map<String, dynamic> j) => CustomCharge(
    id: _str(j['id']),
    storeId: _str(j['store_id']),
    name: _str(j['name']),
    amountCents: _int(j['amount_cents']),
    enabled: _bool(j['enabled'], true),
    perCents: j['per_cents'] == null ? null : _int(j['per_cents']),
    minFeeCents: j['min_fee_cents'] == null ? null : _int(j['min_fee_cents']),
    maxFeeCents: j['max_fee_cents'] == null ? null : _int(j['max_fee_cents']),
    percentBp: j['percent_bp'] == null ? null : _int(j['percent_bp']),
    tiers: (j['tiers'] as List<dynamic>? ?? const [])
        .map((t) => CustomChargeTier.fromJson(t as Map<String, dynamic>))
        .toList(growable: false),
    paymentMethods: _conditionList(
      j,
      'trigger_payment_methods',
      legacy: 'payment_method',
      legacyField: 'trigger_payment_method',
    ),
    fulfilmentTypes: _conditionList(
      j,
      'trigger_fulfilment_types',
      legacy: 'fulfilment_type',
      legacyField: 'trigger_fulfilment_type',
    ),
    serviceKinds: _conditionList(
      j,
      'trigger_service_kinds',
      legacy: 'service_kind',
      legacyField: 'trigger_service_kind',
    ),
    belowCents: j['trigger_below_cents'] != null
        ? _int(j['trigger_below_cents'])
        : _legacyThreshold(j, 'order_total_below'),
    aboveCents: j['trigger_above_cents'] != null
        ? _int(j['trigger_above_cents'])
        : _legacyThreshold(j, 'order_total_above'),
    productMode: _strOrNull(j['trigger_product_mode']),
    productIds: (j['trigger_product_ids'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList(growable: false),
  );
}

/// Whether [j] carries the conditions (0080) rather than only an older
/// server's one trigger.
bool _sentConditions(Map<String, dynamic> j) =>
    j['trigger_payment_methods'] != null ||
    j['trigger_fulfilment_types'] != null ||
    j['trigger_service_kinds'] != null ||
    j['trigger_below_cents'] != null ||
    j['trigger_above_cents'] != null;

/// A list condition: the 0080 field, or, from an older server, its one
/// trigger's value when that trigger is [legacy].
List<String> _conditionList(
  Map<String, dynamic> j,
  String field, {
  required String legacy,
  required String legacyField,
}) {
  final list = j[field];
  if (list is List) return list.whereType<String>().toList(growable: false);
  if (_sentConditions(j) || j['trigger_type'] != legacy) return const [];
  final one = _strOrNull(j[legacyField]);
  return one == null ? const [] : [one];
}

/// A bound from an older server's order-total trigger.
int? _legacyThreshold(Map<String, dynamic> j, String legacy) {
  if (_sentConditions(j) || j['trigger_type'] != legacy) return null;
  return j['trigger_threshold_cents'] == null
      ? null
      : _int(j['trigger_threshold_cents']);
}

/// One band of a range-priced [CustomCharge] — see [CustomCharge.tiers].
class CustomChargeTier {
  const CustomChargeTier({
    required this.upperBoundCents,
    required this.feeCents,
  });

  /// Null only on the last tier: "and everything above".
  final int? upperBoundCents;
  final int feeCents;

  factory CustomChargeTier.fromJson(Map<String, dynamic> j) => CustomChargeTier(
    upperBoundCents: j['upper_bound_cents'] == null
        ? null
        : _int(j['upper_bound_cents']),
    feeCents: _int(j['fee_cents']),
  );
}

/// One entry of `GET /cuisines`: a food type and how many stores sell it.
class Cuisine {
  const Cuisine({required this.name, required this.storeCount});

  final String name;
  final int storeCount;

  factory Cuisine.fromJson(Map<String, dynamic> j) =>
      Cuisine(name: _str(j['name']), storeCount: _int(j['store_count']));
}

class Category {
  const Category({
    required this.id,
    required this.storeId,
    required this.name,
    this.description,
    this.imageUrl,
    required this.sortOrder,
    required this.isActive,
  });

  final String id;
  final String storeId;
  final String name;
  final String? description;
  final String? imageUrl;
  final int sortOrder;
  final bool isActive;

  factory Category.fromJson(Map<String, dynamic> j) => Category(
    id: _str(j['id']),
    storeId: _str(j['store_id']),
    name: _str(j['name']),
    description: _strOrNull(j['description']),
    imageUrl: _strOrNull(j['image_url']),
    sortOrder: _int(j['sort_order']),
    isActive: _bool(j['is_active'], true),
  );
}

class Product {
  const Product({
    required this.id,
    required this.storeId,
    this.categoryId,
    required this.name,
    this.description,
    this.imageUrl,
    required this.priceCents,
    required this.displayPriceCents,
    required this.noMarkup,
    this.compareAtPriceCents,
    this.sku,
    required this.isAvailable,
    this.isAvailableOnline = true,
    required this.isFeatured,
    this.prepTimeMinutes,
    this.calories,
    required this.tags,
    required this.sortOrder,
    required this.addonGroups,
    this.brandProductId,
    this.brandPriceCents,
    this.priceOverridden = false,
  });

  /// The brand item this row came from, or null on a shop's own local item.
  ///
  /// **This is what decides who may edit it.** A linked row's name,
  /// description, picture and options belong to the franchise and are shared by
  /// every shop selling it; this shop owns its price and whether it is
  /// available today. An unlinked row is the shop's own, and nothing will
  /// overwrite it.
  final String? brandProductId;

  /// What the franchise charges, so the difference can be shown as an
  /// adjustment rather than a second price with nothing to compare it to.
  final int? brandPriceCents;

  /// Generated in Postgres from comparing the two prices, so it cannot
  /// disagree with them.
  final bool priceOverridden;

  bool get fromBrand => brandProductId != null;

  /// How far this shop's price sits from the franchise's, in cents. Positive is
  /// dearer. Zero on a local item, which has no franchise price to differ from.
  int get priceAdjustmentCents =>
      brandPriceCents == null ? 0 : priceCents - brandPriceCents!;

  final String id;
  final String storeId;
  final String? categoryId; // null = uncategorised
  final String name;
  final String? description;
  final String? imageUrl;

  /// **What the merchant charges.** This is the number the catalogue editor
  /// edits, and the one a POS sale is priced at.
  final int priceCents;

  /// What a customer ordering through the app pays — [priceCents] plus the
  /// store's markup. This is what the app renders and sums.
  ///
  /// Showing a merchant this figure as "your price" is wrong: the difference
  /// is the platform's, not theirs.
  final int displayPriceCents;

  final bool noMarkup;

  /// An optional "was" price for strikethrough display. Never charged.
  final int? compareAtPriceCents;
  final String? sku;
  final bool isAvailable;

  /// Whether the CUSTOMER APP may sell it — migration 0015.
  ///
  /// A different question from [isAvailable], asked at a different rhythm.
  /// [isAvailable] is "have we run out", flipped twenty times a service. This
  /// is "do we want strangers ordering this for delivery", set once and left: a
  /// staff meal, a cash-only special, something that does not travel.
  ///
  /// **The till ignores it.** An item off the customer menu is still on the
  /// counter, which is the whole point — the manager asks for the menu with
  /// `include_unlisted=true` and gets both kinds back.
  final bool isAvailableOnline;
  final bool isFeatured;
  final int? prepTimeMinutes; // absent when unset
  final int? calories; // absent when unset
  final List<String> tags;
  final int sortOrder;

  /// Present in the menu payload; empty elsewhere.
  final List<AddonGroup> addonGroups;

  bool get hasDiscount =>
      compareAtPriceCents != null && compareAtPriceCents! > displayPriceCents;

  int get savingCents =>
      hasDiscount ? compareAtPriceCents! - displayPriceCents : 0;

  /// What the platform takes on one of these, sold through the customer app.
  /// Zero on a POS sale.
  int get markupCents => displayPriceCents - priceCents;

  /// Whether choosing this item is a decision rather than a tap — a required
  /// group means the sheet has a question to ask before it can go in a cart.
  bool get hasRequiredOptions => addonGroups.any((g) => g.isRequired);

  factory Product.fromJson(Map<String, dynamic> j) => Product(
    id: _str(j['id']),
    storeId: _str(j['store_id']),
    categoryId: _strOrNull(j['category_id']),
    name: _str(j['name']),
    description: _strOrNull(j['description']),
    imageUrl: _strOrNull(j['image_url']),
    priceCents: _int(j['price_cents']),
    displayPriceCents:
        _intOrNull(j['display_price_cents']) ?? _int(j['price_cents']),
    noMarkup: _bool(j['no_markup']),
    compareAtPriceCents: _intOrNull(j['compare_at_price_cents']),
    sku: _strOrNull(j['sku']),
    isAvailable: _bool(j['is_available'], true),
    isAvailableOnline: _bool(j['is_available_online'], true),
    isFeatured: _bool(j['is_featured']),
    prepTimeMinutes: _intOrNull(j['prep_time_minutes']),
    calories: _intOrNull(j['calories']),
    tags: (j['tags'] as List? ?? const [])
        .map((e) => e.toString())
        .toList(growable: false),
    sortOrder: _int(j['sort_order']),
    addonGroups: (j['addon_groups'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(AddonGroup.fromJson)
        .toList(growable: false),
    brandProductId: _strOrNull(j['brand_product_id']),
    brandPriceCents: _intOrNull(j['brand_price_cents']),
    priceOverridden: _bool(j['price_overridden']),
  );

  /// A local copy with availability flipped, so a sold-out toggle can repaint
  /// before the PATCH comes back.
  Product withAvailability(bool available) => Product(
    id: id,
    storeId: storeId,
    categoryId: categoryId,
    name: name,
    description: description,
    imageUrl: imageUrl,
    priceCents: priceCents,
    displayPriceCents: displayPriceCents,
    noMarkup: noMarkup,
    compareAtPriceCents: compareAtPriceCents,
    sku: sku,
    isAvailable: available,
    isAvailableOnline: isAvailableOnline,
    isFeatured: isFeatured,
    prepTimeMinutes: prepTimeMinutes,
    calories: calories,
    tags: tags,
    sortOrder: sortOrder,
    addonGroups: addonGroups,
    // Carried through, or flipping a sold-out toggle would make a
    // franchise item look local until the next refresh - and the editor
    // would offer to rename it.
    brandProductId: brandProductId,
    brandPriceCents: brandPriceCents,
    priceOverridden: priceOverridden,
  );
}

class AddonGroup {
  const AddonGroup({
    required this.id,
    required this.storeId,
    required this.name,
    this.description,
    required this.minSelect,
    required this.maxSelect,
    required this.isRequired,
    required this.sortOrder,
    required this.isActive,
    required this.options,
  });

  final String id;
  final String storeId;
  final String name;
  final String? description;

  /// Minimum choices. 0 means the group is skippable.
  final int minSelect;

  /// Maximum choices.
  final int maxSelect;

  /// Server-computed as `minSelect > 0`. Trust it.
  final bool isRequired;
  final int sortOrder;
  final bool isActive;

  /// Already sorted by the server. Preserve array order.
  final List<Addon> options;

  /// The control type is derived from the rule, not from a separate field.
  bool get isSingleSelect => maxSelect == 1;
  bool get isExclusiveRequired => minSelect == 1 && maxSelect == 1;

  factory AddonGroup.fromJson(Map<String, dynamic> j) {
    final minSelect = _int(j['min_select']);
    return AddonGroup(
      id: _str(j['id']),
      storeId: _str(j['store_id']),
      name: _str(j['name']),
      description: _strOrNull(j['description']),
      minSelect: minSelect,
      maxSelect: _int(j['max_select'], 1),
      isRequired: _bool(j['is_required'], minSelect > 0),
      sortOrder: _int(j['sort_order']),
      isActive: _bool(j['is_active'], true),
      options: ((j['options'] ?? j['addons']) as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(Addon.fromJson)
          .toList(growable: false),
    );
  }
}

class Addon {
  const Addon({
    required this.id,
    required this.addonGroupId,
    required this.name,
    required this.priceDeltaCents,
    required this.isDefault,
    required this.isAvailable,
    required this.maxQuantity,
    required this.sortOrder,
    this.childGroupId,
    this.childGroup,
  });

  final String id;
  final String addonGroupId;
  final String name;

  /// MAY BE NEGATIVE - "No pepper, -50" is a real record. Do not clamp.
  final int priceDeltaCents;

  /// Pre-select this option when the sheet opens.
  ///
  /// A required group with no default is left UNANSWERED and gates the cart.
  /// Never auto-select a first option to get past that — options carry price
  /// deltas, so it quietly changes what is charged.
  final bool isDefault;

  /// false -> render disabled/struck through, not hidden.
  final bool isAvailable;

  /// Above 1 -> show a stepper, not a checkbox.
  final int maxQuantity;
  final int sortOrder;

  /// A follow-up question. Most options carry neither key at all -
  /// check for presence, not for null.
  final String? childGroupId;

  /// null past the menu's nesting depth (MaxAddonNesting = 3 server-side),
  /// even when [childGroupId] is set.
  final AddonGroup? childGroup;

  bool get isRepeatable => maxQuantity > 1;

  /// A follow-up exists but the menu payload did not resolve it - the sheet
  /// must fetch `/addon-groups/{childGroupId}/addons` on demand.
  bool get hasUnresolvedChild => childGroupId != null && childGroup == null;

  factory Addon.fromJson(Map<String, dynamic> j) => Addon(
    id: _str(j['id']),
    addonGroupId: _str(j['addon_group_id']),
    name: _str(j['name']),
    priceDeltaCents: _int(j['price_delta_cents']),
    isDefault: _bool(j['is_default']),
    isAvailable: _bool(j['is_available'], true),
    maxQuantity: _int(j['max_quantity'], 1),
    sortOrder: _int(j['sort_order']),
    childGroupId: _strOrNull(j['child_group_id']),
    childGroup: j['child_group'] is Map<String, dynamic>
        ? AddonGroup.fromJson(j['child_group'] as Map<String, dynamic>)
        : null,
  );

  Addon withChildGroup(AddonGroup group) => Addon(
    id: id,
    addonGroupId: addonGroupId,
    name: name,
    priceDeltaCents: priceDeltaCents,
    isDefault: isDefault,
    isAvailable: isAvailable,
    maxQuantity: maxQuantity,
    sortOrder: sortOrder,
    childGroupId: childGroupId,
    childGroup: group,
  );
}

/// A category and its products. The JSON is FLATTENED - the category's own
/// fields sit alongside `products` in one object, not under a `category` key.
class MenuCategory {
  const MenuCategory({required this.category, required this.products});

  final Category category;
  final List<Product> products;

  factory MenuCategory.fromJson(Map<String, dynamic> j) => MenuCategory(
    category: Category.fromJson(j),
    products: (j['products'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(Product.fromJson)
        .toList(growable: false),
  );
}

class Menu {
  const Menu({
    required this.store,
    required this.categories,
    required this.uncategorised,
    this.fetchedAt,
  });

  final Store store;
  final List<MenuCategory> categories;

  /// Available products with no category. ABSENT from the JSON when empty -
  /// **walk both or these items are invisible.**
  final List<Product> uncategorised;

  /// When this payload was taken off the wire. Set by the cache, null on a
  /// response straight from the API. A till running on a stale catalogue has
  /// to be able to say how stale.
  final DateTime? fetchedAt;

  /// Categories worth drawing. A category can come back with an empty
  /// `products` array, and rendering it leaves a bare heading.
  List<MenuCategory> get visibleCategories =>
      categories.where((c) => c.products.isNotEmpty).toList(growable: false);

  List<Product> get allProducts => [
    for (final c in visibleCategories) ...c.products,
    ...uncategorised,
  ];

  bool get isEmpty => visibleCategories.isEmpty && uncategorised.isEmpty;

  Product? productById(String id) {
    for (final p in allProducts) {
      if (p.id == id) return p;
    }
    return null;
  }

  Menu withFetchedAt(DateTime at) => Menu(
    store: store,
    categories: categories,
    uncategorised: uncategorised,
    fetchedAt: at,
  );

  factory Menu.fromJson(Map<String, dynamic> j) => Menu(
    store: Store.fromJson(j['store'] as Map<String, dynamic>),
    categories: (j['categories'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(MenuCategory.fromJson)
        .toList(growable: false),
    uncategorised: (j['uncategorised'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(Product.fromJson)
        .toList(growable: false),
  );
}

/// A nudge that a store's menu is not what it was.
///
/// **Carries nothing beyond when.** A price edit, a deleted category and a
/// brand's menu applied wholesale look nothing alike, so unlike
/// [StockLevelEvent] this names no field that changed — see
/// `Backend.menuEvents`. Receiving one means exactly one thing: re-fetch the
/// menu, the same way a reconnect already does.
class MenuChangedEvent {
  const MenuChangedEvent({required this.at});

  final DateTime at;

  factory MenuChangedEvent.fromJson(Map<String, dynamic> j) => MenuChangedEvent(
    at: DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.now(),
  );
}
