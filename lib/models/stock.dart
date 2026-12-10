/// What a shop keeps in the back, and what each thing on the menu eats of it.
///
/// **Quantities are decimal strings, not numbers.** Money is `int` cents in
/// this codebase because money has a smallest unit; flour does not. Stock is
/// `NUMERIC(14,3)` on the server, and parsing it into a `double` to render it
/// is how a count becomes 0.30000000000000004 kg. It is carried as the string
/// the server sent, added and subtracted through [Quantity], and only ever
/// turned into a number at the point of display.
library;

String _str(Object? v, [String fallback = '']) =>
    v is String ? v : (v == null ? fallback : '$v');

String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;

bool _bool(Object? v, [bool fallback = false]) => v is bool ? v : fallback;

DateTime? _dateOrNull(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// A decimal quantity, kept exact.
///
/// Fixed-point over three decimals, which is what the column stores. Enough for
/// grams in a kilogram and millilitres in a litre, and no floating point
/// anywhere between the wire and the screen.
extension type const Quantity(int thousandths) implements Object {
  static const _scale = 1000;

  /// Parses what the server sent. A malformed value is zero rather than an
  /// exception: a stock screen that will not render because one row is odd is
  /// worse than one row reading 0.
  factory Quantity.parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const Quantity(0);
    final text = raw.trim();
    final negative = text.startsWith('-');
    final body = negative ? text.substring(1) : text;
    final parts = body.split('.');

    final whole = int.tryParse(parts.first) ?? 0;
    var fraction = 0;
    if (parts.length > 1) {
      final digits = parts[1].padRight(3, '0').substring(0, 3);
      fraction = int.tryParse(digits) ?? 0;
    }
    final total = whole * _scale + fraction;
    return Quantity(negative ? -total : total);
  }

  bool get isZero => thousandths == 0;
  bool get isNegative => thousandths < 0;

  Quantity operator +(Quantity other) =>
      Quantity(thousandths + other.thousandths);
  Quantity operator -(Quantity other) =>
      Quantity(thousandths - other.thousandths);

  bool operator <(Quantity other) => thousandths < other.thousandths;
  bool operator <=(Quantity other) => thousandths <= other.thousandths;

  /// What goes back on the wire: the plain decimal the NUMERIC column takes.
  ///
  /// Trailing zeros are trimmed. `NUMERIC(14,3)` accepts `1.5` and `1.500`
  /// identically, and sending the padded form makes every value that came in as
  /// `1.5` go back out looking like a different number — which is exactly the
  /// kind of difference somebody chases for an afternoon.
  String get wire {
    final sign = thousandths < 0 ? '-' : '';
    final abs = thousandths.abs();
    final whole = abs ~/ _scale;
    final fraction = abs % _scale;
    if (fraction == 0) return '$sign$whole';

    final digits = fraction
        .toString()
        .padLeft(3, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '$sign$whole.$digits';
  }

  /// What a person reads.
  ///
  /// The same string as [wire] today. Kept separate because they are answers to
  /// different questions — one is a contract with the server, the other with a
  /// reader — and the day this grows a thousands separator is the day the two
  /// stop coinciding.
  String get display => wire;

  /// With the unit after it, which is the only form worth showing on its own.
  String labelled(String unit) => '$display $unit';
}

/// Something the store buys and counts.
class Ingredient {
  const Ingredient({
    required this.id,
    required this.storeId,
    required this.name,
    required this.unit,
    required this.stock,
    this.lowStockThreshold,
    required this.isTracked,
    required this.usedBy,
  });

  final String id;
  final String storeId;
  final String name;

  /// 'g', 'ml', 'each', 'loaf'. Free text on the server too — it is displayed
  /// beside a number and never interpreted.
  final String unit;

  final Quantity stock;

  /// null means nobody has set one, which is not the same as zero ("warn me
  /// only when it is gone").
  final Quantity? lowStockThreshold;

  /// Whether a sale deducts from it. Off for the things nobody counts.
  final bool isTracked;

  /// Which menu items use this, from the list endpoint.
  final List<RecipeUse> usedBy;

  /// The same ingredient, carrying recipe links it was returned without.
  ///
  /// **Every endpoint except the list returns an ingredient with no [usedBy]**
  /// - the list runs a second query to fill it, and the others do not. Writing
  /// one of those replies straight into a list built by the list endpoint
  /// therefore empties the links, which is what made an ingredient appear to
  /// unlink itself from its recipes the moment somebody counted it.
  ///
  /// Recording stock cannot change what uses an ingredient, so the links
  /// already in hand are still correct and are simply carried across.
  Ingredient keeping(List<RecipeUse> uses) => Ingredient(
    id: id,
    storeId: storeId,
    name: name,
    unit: unit,
    stock: stock,
    lowStockThreshold: lowStockThreshold,
    isTracked: isTracked,
    usedBy: uses,
  );

  bool get isOut => stock.isZero || stock.isNegative;

  bool get isLow {
    final threshold = lowStockThreshold;
    if (threshold == null) return false;
    return stock <= threshold;
  }

  factory Ingredient.fromJson(Map<String, dynamic> j) => Ingredient(
    id: _str(j['id']),
    storeId: _str(j['store_id']),
    name: _str(j['name']),
    unit: _str(j['unit'], 'each'),
    stock: Quantity.parse(_strOrNull(j['stock_quantity'])),
    lowStockThreshold: j['low_stock_threshold'] == null
        ? null
        : Quantity.parse(_strOrNull(j['low_stock_threshold'])),
    isTracked: _bool(j['is_tracked'], true),
    usedBy: ((j['used_by'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .map(RecipeUse.fromJson)
        .toList(growable: false),
  );
}

/// One item that consumes an ingredient, from the ingredient's side.
class RecipeUse {
  const RecipeUse({
    required this.recipeItemId,
    required this.quantity,
    required this.name,
    this.productId,
    this.addonId,
    this.serviceKind,
    this.serviceVariant,
  });

  final String recipeItemId;
  final Quantity quantity;

  /// The item's name, resolved by the server so a list of "what uses this"
  /// does not need the whole catalogue to render. For a service kind this
  /// is its receipt label ("Airtime voucher"), not the bare wire value —
  /// does not fold in [serviceVariant]; see that field's own comment.
  final String name;

  /// Exactly one of these three is set.
  final String? productId;
  final String? addonId;

  /// 'cashback', 'flash', or 'airtime' — a counter sale linked the same way
  /// a product or addon is, for a shop that buys and sells it down like any
  /// other stock (airtime, say).
  final String? serviceKind;

  /// Set only alongside a [serviceKind] that has more than one sellable
  /// variant (airtime: a network and a face value) — see migration 0061.
  /// Opaque on the wire; this screen is the one that built the key in the
  /// first place (see AirtimeNetwork.variantKey), so it reformats it for
  /// display itself rather than trusting a server-side label.
  final String? serviceVariant;

  bool get isAddon => addonId != null;
  bool get isServiceKind => serviceKind != null;

  factory RecipeUse.fromJson(Map<String, dynamic> j) => RecipeUse(
    recipeItemId: _str(j['recipe_item_id']),
    quantity: Quantity.parse(_strOrNull(j['quantity'])),
    name: _str(j['name']),
    productId: _strOrNull(j['product_id']),
    addonId: _strOrNull(j['addon_id']),
    serviceKind: _strOrNull(j['service_kind']),
    serviceVariant: _strOrNull(j['service_variant']),
  );
}

/// One line of a recipe, from the item's side.
class RecipeItem {
  const RecipeItem({
    required this.id,
    required this.ingredientId,
    required this.quantity,
    required this.ingredientName,
    required this.ingredientUnit,
    this.productId,
    this.addonId,
    this.serviceKind,
    this.serviceVariant,
  });

  final String id;
  final String ingredientId;
  final Quantity quantity;
  final String ingredientName;
  final String ingredientUnit;
  final String? productId;
  final String? addonId;
  final String? serviceKind;
  final String? serviceVariant;

  /// "200 g Chicken breast" — the whole line, in the order somebody reads it.
  String get label => '${quantity.labelled(ingredientUnit)} $ingredientName';

  factory RecipeItem.fromJson(Map<String, dynamic> j) => RecipeItem(
    id: _str(j['id']),
    ingredientId: _str(j['ingredient_id']),
    quantity: Quantity.parse(_strOrNull(j['quantity'])),
    ingredientName: _str(j['ingredient_name']),
    ingredientUnit: _str(j['ingredient_unit'], 'each'),
    productId: _strOrNull(j['product_id']),
    addonId: _strOrNull(j['addon_id']),
    serviceKind: _strOrNull(j['service_kind']),
    serviceVariant: _strOrNull(j['service_variant']),
  );
}

/// Why a count changed.
///
/// `sale` is written by the server when an order is cooked and is never sent by
/// a client — a till claiming a sale consumed stock would be a till writing its
/// own inventory history.
enum StockReason {
  received,
  sale,
  wastage,
  count,
  adjustment;

  static StockReason parse(String? raw) => switch (raw) {
    'received' => received,
    'sale' => sale,
    'wastage' => wastage,
    'count' => count,
    _ => adjustment,
  };

  String get wire => name;

  String get label => switch (this) {
    received => 'Received',
    sale => 'Sold',
    wastage => 'Wastage',
    count => 'Stock take',
    adjustment => 'Adjusted',
  };

  /// What an operator may choose. `sale` is absent for the reason above.
  static const settable = [received, wastage, adjustment];
}

/// One change to a count, and why.
class StockMovement {
  const StockMovement({
    required this.id,
    required this.ingredientId,
    required this.delta,
    required this.reason,
    required this.at,
    this.note,
    this.orderNumber,
  });

  final String id;
  final String ingredientId;

  /// Signed: receiving is positive, selling and wastage negative.
  final Quantity delta;

  final StockReason reason;
  final DateTime at;
  final String? note;

  /// Set on a `sale`, so a movement traces back to the order that caused it.
  final String? orderNumber;

  factory StockMovement.fromJson(Map<String, dynamic> j) => StockMovement(
    id: _str(j['id']),
    ingredientId: _str(j['ingredient_id']),
    delta: Quantity.parse(_strOrNull(j['delta'])),
    reason: StockReason.parse(_strOrNull(j['reason'])),
    at: _dateOrNull(j['created_at']) ?? DateTime.now(),
    note: _strOrNull(j['note']),
    orderNumber: _strOrNull(j['order_number']),
  );
}

/// One ingredient's count, the moment it changed.
///
/// Carries the number rather than a nudge to re-read - see backend migration
/// 0028. A stock screen open during a service would otherwise fire a request
/// per sale per watcher.
class StockLevelEvent {
  const StockLevelEvent({
    required this.ingredientId,
    required this.name,
    required this.unit,
    required this.stock,
    required this.isTracked,
  });

  final String ingredientId;
  final String name;
  final String unit;
  final Quantity stock;
  final bool isTracked;

  factory StockLevelEvent.fromJson(Map<String, dynamic> j) => StockLevelEvent(
    ingredientId: (j['ingredient_id'] ?? '').toString(),
    name: (j['name'] ?? '').toString(),
    unit: (j['unit'] ?? '').toString(),
    // A string on the wire, because the column is NUMERIC(14,3) and a JSON
    // float would round it.
    stock: Quantity.parse((j['quantity'] ?? '0').toString()),
    isTracked: j['is_tracked'] as bool? ?? true,
  );
}

/// A brand's own stock template — see backend migration 0033.
///
/// **No [Ingredient.stock].** A brand does not trade, so there is nothing to
/// count; this is the definition a location's own ingredient is created from
/// the moment the brand is applied there, starting at zero and counted
/// independently from then on.
class BrandIngredient {
  const BrandIngredient({
    required this.id,
    required this.brandId,
    required this.name,
    required this.unit,
    this.lowStockThreshold,
    required this.isTracked,
  });

  final String id;
  final String brandId;
  final String name;
  final String unit;
  final Quantity? lowStockThreshold;
  final bool isTracked;

  factory BrandIngredient.fromJson(Map<String, dynamic> j) => BrandIngredient(
    id: _str(j['id']),
    brandId: _str(j['brand_id']),
    name: _str(j['name']),
    unit: _str(j['unit'], 'each'),
    lowStockThreshold: j['low_stock_threshold'] == null
        ? null
        : Quantity.parse(_strOrNull(j['low_stock_threshold'])),
    isTracked: _bool(j['is_tracked'], true),
  );
}

/// One line of a brand item's recipe — the same shape as [RecipeItem], scoped
/// to a brand's own products and addons rather than a store's.
class BrandRecipeItem {
  const BrandRecipeItem({
    required this.id,
    required this.brandIngredientId,
    required this.quantity,
    required this.ingredientName,
    required this.ingredientUnit,
    this.brandProductId,
    this.brandAddonId,
  });

  final String id;
  final String brandIngredientId;
  final Quantity quantity;
  final String ingredientName;
  final String ingredientUnit;
  final String? brandProductId;
  final String? brandAddonId;

  /// "200 g Chicken breast" — the whole line, in the order somebody reads it.
  String get label => '${quantity.labelled(ingredientUnit)} $ingredientName';

  factory BrandRecipeItem.fromJson(Map<String, dynamic> j) => BrandRecipeItem(
    id: _str(j['id']),
    brandIngredientId: _str(j['brand_ingredient_id']),
    quantity: Quantity.parse(_strOrNull(j['quantity'])),
    ingredientName: _str(j['ingredient_name']),
    ingredientUnit: _str(j['ingredient_unit'], 'each'),
    brandProductId: _strOrNull(j['brand_product_id']),
    brandAddonId: _strOrNull(j['brand_addon_id']),
  );
}
