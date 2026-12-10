import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart' show rootBundle;

import '../../../models/cart.dart';
import '../../../models/catalogue.dart';
import '../../../models/dispatch.dart';
import '../../../models/driver.dart';
import '../../../models/order.dart';
import '../../../models/order_stats.dart';
import '../../../models/pos_order.dart';
import '../../../models/ride.dart';
import '../../../models/roles.dart';
import '../../../models/route.dart';
import '../../../models/shift.dart';
import '../../../models/stock.dart';
import '../../../models/terminal.dart';
import '../api_exception.dart';
import '../backend.dart';
import '../page.dart';
import '../../../models/brand.dart';

/// A flat-degree distance estimate, in metres — good enough for a fake demo
/// route and nothing that ships to a real driver. The real haversine lives
/// server-side (see repository.DistanceKm on the backend); duplicating it
/// here for demo-only fixture data is not worth keeping in sync with that.
double _straightLineMeters(double lat1, double lng1, double lat2, double lng2) {
  const metresPerDegree = 111320.0;
  final dLat = (lat2 - lat1) * metresPerDegree;
  final dLng = (lng2 - lng1) * metresPerDegree * cos(lat1 * pi / 180);
  return sqrt(dLat * dLat + dLng * dLng);
}

/// The fixture-backed backend: every screen, no server.
///
/// It exists for two reasons, and only the first is the obvious one.
///
/// Working offline, yes. But mainly: **half the endpoints this app needs do not
/// exist on the deployed backend yet** — role resolution, the store event
/// stream, the admin surface, POS orders, payments. Without this, none of those
/// screens could be built or looked at until the Go work landed, and they would
/// all arrive at once, untested, at the end.
///
/// It is a stand-in, not a simulator: writes mutate an in-memory copy and are
/// lost on restart, and the live feed replays a scripted sequence rather than
/// modelling a kitchen. Where it differs from the real thing it errs toward
/// being *less* convenient, so nothing gets built against a helpfulness the
/// server does not have.
class DemoBackend implements Backend {
  DemoBackend({Random? random}) : _random = random ?? Random(20260830);

  final Random _random;

  Map<String, dynamic>? _catalogue;
  Map<String, dynamic>? _manager;

  final _stores = <String, Store>{};
  final _menus = <String, Menu>{};
  final _orders = <String, Order>{};
  final _drivers = <String, Driver>{};

  /// Shifts, and which one is open per store. The demo runs the whole handover
  /// so the screens can be driven without a server.
  final _shifts = <Shift>[];
  final _openShifts = <String, Shift>{};
  int _shiftSeq = 1;

  /// The one code the demo accepts.
  static const _demoAccessCode = '4813';
  final _assignments = <String, OrderAssignment>{};
  final _staff = <String, List<StoreStaff>>{};

  final _feed = StreamController<OrderStatusEvent>.broadcast();

  /// The demo's twin of the driver_offer channel.
  ///
  /// Separate from [_feed] for the same reason the server keeps a separate
  /// Postgres channel: an offer is not an order status change. Offering one
  /// order to three drivers moves nothing on the order at all, so a demo that
  /// raised these on the order feed would be modelling something the real
  /// backend does not do - and the driver screen would then work here and not
  /// in production.
  final _offerFeed = StreamController<OrderEvent>.broadcast();

  Timer? _ticker;

  Future<void> _ensureLoaded() async {
    if (_catalogue != null) return;

    _catalogue = jsonDecode(
      await rootBundle.loadString('assets/fixtures/catalogue.json'),
    ) as Map<String, dynamic>;
    _manager = jsonDecode(
      await rootBundle.loadString('assets/fixtures/manager.json'),
    ) as Map<String, dynamic>;

    for (final raw
        in (_catalogue!['stores'] as List).cast<Map<String, dynamic>>()) {
      final store = Store.fromJson(raw);
      _stores[store.id] = store;
    }

    final menus = _catalogue!['menus'] as Map<String, dynamic>;
    for (final entry in menus.entries) {
      final body = entry.value as Map<String, dynamic>;
      final store = _storeBySlug(entry.key);
      if (store == null) continue;
      _menus[store.id] = Menu(
        store: store,
        categories: (body['categories'] as List? ?? const [])
            .cast<Map<String, dynamic>>()
            .map(MenuCategory.fromJson)
            .toList(growable: false),
        uncategorised: (body['uncategorised'] as List? ?? const [])
            .cast<Map<String, dynamic>>()
            .map(Product.fromJson)
            .toList(growable: false),
        fetchedAt: DateTime.now(),
      );
    }

    for (final raw
        in (_manager!['orders'] as List).cast<Map<String, dynamic>>()) {
      final order = Order.fromJson(_resolveTimes(raw));
      _orders[order.id] = order;
    }
    for (final raw
        in (_manager!['drivers'] as List).cast<Map<String, dynamic>>()) {
      final driver = Driver.fromJson(raw);
      _drivers[driver.id] = driver;
    }
    for (final raw
        in (_manager!['assignments'] as List).cast<Map<String, dynamic>>()) {
      final assignment = OrderAssignment.fromJson(_resolveTimes(raw));
      _assignments[assignment.id] = assignment;
    }
  }

  Store? _storeBySlug(String slug) {
    for (final s in _stores.values) {
      if (s.slug == slug) return s;
    }
    return null;
  }

  Store _resolveStore(String idOrSlug) {
    final byId = _stores[idOrSlug];
    if (byId != null) return byId;
    final bySlug = _storeBySlug(idOrSlug);
    if (bySlug != null) return bySlug;
    throw ApiException(404, 'not_found', 'No such store.', const {});
  }

  /// Turns `-4m`, `+30s`, `-3h` into instants relative to now.
  ///
  /// The fixture stores offsets rather than dates so a demo opened months from
  /// now still shows a queue that looks like this morning's. A hardcoded
  /// timestamp would have every order in the kitchen apparently placed last
  /// year, which makes the one screen this fixture exists for unreadable.
  Map<String, dynamic> _resolveTimes(Map<String, dynamic> raw) {
    final out = Map<String, dynamic>.from(raw);
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is String && _offset.hasMatch(value)) {
        out[entry.key] = _applyOffset(value).toIso8601String();
      }
    }
    return out;
  }

  static final _offset = RegExp(r'^[+-]\d+[smhd]$');

  DateTime _applyOffset(String spec) {
    final sign = spec[0] == '-' ? -1 : 1;
    final amount = int.parse(spec.substring(1, spec.length - 1));
    final unit = spec[spec.length - 1];
    final duration = switch (unit) {
      's' => Duration(seconds: amount),
      'm' => Duration(minutes: amount),
      'h' => Duration(hours: amount),
      _ => Duration(days: amount),
    };
    return DateTime.now().add(duration * sign);
  }

  @override
  Future<bool> health() async => true;

  @override
  Future<Roles> roles() async {
    await _ensureLoaded();
    return Roles.fromJson(_manager!['roles'] as Map<String, dynamic>);
  }

  @override
  Future<void> deleteAccount() async {
    throw ApiException(
      400,
      'demo_mode',
      'Demo data has no account to delete.',
      const {},
    );
  }

  @override
  Future<Store> store(String storeIdOrSlug) async {
    await _ensureLoaded();
    return _resolveStore(storeIdOrSlug);
  }

  @override
  Future<Menu> menu(String storeIdOrSlug, {bool includeUnlisted = true}) async {
    await _ensureLoaded();
    final store = _resolveStore(storeIdOrSlug);
    final menu = _menus[store.id];
    if (menu == null) {
      throw ApiException(404, 'not_found', 'No menu for this store.', const {});
    }
    return menu;
  }

  @override
  Future<AddonGroup> addonGroup(String groupId) async {
    await _ensureLoaded();
    // The edited copy wins. Once a group has been through [_flatten] the map is
    // where its current options live, and a group created since is not in any
    // product's list at all.
    final edited = _groups[groupId];
    if (edited != null) return edited;
    for (final menu in _menus.values) {
      for (final product in menu.allProducts) {
        for (final group in product.addonGroups) {
          if (group.id == groupId) return group;
          for (final option in group.options) {
            final child = option.childGroup;
            if (child != null && child.id == groupId) return child;
          }
        }
      }
    }
    throw ApiException(404, 'not_found', 'No such option group.', const {});
  }

  // --- Stock ----------------------------------------------------------------
  //
  // Held flat, keyed by id, because that is what it is: a store's ingredients
  // are a list and a recipe is a join. Nothing here needs the fixture's
  // nesting tricks.

  final Map<String, Ingredient> _ingredients = {};
  final Map<String, List<StockMovement>> _movements = {};
  final Map<String, RecipeItem> _recipes = {};
  bool _stockSeeded = false;

  /// A handful of plausible ingredients, wired to whatever the fixture sells.
  ///
  /// Seeded rather than left empty so the screen has something on it. An
  /// inventory feature demonstrated against zero rows shows a layout, not a
  /// behaviour, and the behaviour worth seeing is what a low count looks like.
  void _seedStock() {
    if (_stockSeeded) return;
    _stockSeeded = true;

    const seed = [
      ('Chicken breast', 'kg', '8.5', '2'),
      ('Burger buns', 'each', '48', '24'),
      ('Cheese slices', 'each', '12', '20'),
      ('Cooking oil', 'l', '20', '5'),
      ('Chips', 'kg', '15', '4'),
    ];

    for (final entry in _menus.entries) {
      final storeId = entry.key;
      final products = entry.value.allProducts.toList();
      if (products.isEmpty) continue;

      for (var i = 0; i < seed.length; i++) {
        final (name, unit, stock, low) = seed[i];
        final id = _id('ing');
        _ingredients[id] = Ingredient(
          id: id,
          storeId: storeId,
          name: name,
          unit: unit,
          stock: Quantity.parse(stock),
          lowStockThreshold: Quantity.parse(low),
          isTracked: true,
          usedBy: const [],
        );
        _movements[id] = [
          StockMovement(
            id: _id('mv'),
            ingredientId: id,
            delta: Quantity.parse(stock),
            reason: StockReason.received,
            at: DateTime.now().subtract(Duration(hours: 6 + i)),
            note: 'Opening stock',
          ),
        ];

        // Attached to a product, so "what uses this" is not empty either.
        final product = products[i % products.length];
        final recipeId = _id('rec');
        _recipes[recipeId] = RecipeItem(
          id: recipeId,
          ingredientId: id,
          quantity: Quantity.parse(i == 1 ? '2' : '1'),
          ingredientName: name,
          ingredientUnit: unit,
          productId: product.id,
        );
      }
    }
  }

  Ingredient _ingredient(String id) {
    final found = _ingredients[id];
    if (found == null) {
      throw ApiException(404, 'not_found', 'No such ingredient.', const {});
    }
    return found;
  }

  /// Rebuilds an ingredient's [Ingredient.usedBy] from the recipe map.
  Ingredient _withUses(Ingredient ing) {
    final uses = <RecipeUse>[];
    for (final r in _recipes.values) {
      if (r.ingredientId != ing.id) continue;
      uses.add(
        RecipeUse(
          recipeItemId: r.id,
          quantity: r.quantity,
          name: _itemName(r),
          productId: r.productId,
          addonId: r.addonId,
          serviceKind: r.serviceKind,
          serviceVariant: r.serviceVariant,
        ),
      );
    }
    return _copy(ing, usedBy: uses);
  }

  Ingredient _copy(
    Ingredient ing, {
    String? name,
    String? unit,
    Quantity? stock,
    Quantity? lowStockThreshold,
    bool clearThreshold = false,
    bool? isTracked,
    List<RecipeUse>? usedBy,
  }) => Ingredient(
    id: ing.id,
    storeId: ing.storeId,
    name: name ?? ing.name,
    unit: unit ?? ing.unit,
    stock: stock ?? ing.stock,
    lowStockThreshold: clearThreshold
        ? null
        : (lowStockThreshold ?? ing.lowStockThreshold),
    isTracked: isTracked ?? ing.isTracked,
    usedBy: usedBy ?? ing.usedBy,
  );

  String _itemName(RecipeItem r) {
    for (final menu in _menus.values) {
      for (final p in menu.allProducts) {
        if (p.id == r.productId) return p.name;
        for (final g in p.addonGroups) {
          for (final o in g.options) {
            if (o.id == r.addonId) return o.name;
          }
        }
      }
    }
    return 'Unknown item';
  }

  @override
  Future<List<Ingredient>> ingredients(String storeId) async {
    await _ensureLoaded();
    _seedStock();
    final store = _resolveStore(storeId);
    final out = [
      for (final i in _ingredients.values)
        if (i.storeId == store.id) _withUses(i),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  @override
  Future<Ingredient> createIngredient(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    await _ensureLoaded();
    _seedStock();
    final store = _resolveStore(storeId);
    final id = _id('ing');
    final ing = Ingredient(
      id: id,
      storeId: store.id,
      name: (body['name'] as String? ?? '').trim(),
      unit: (body['unit'] as String? ?? 'each').trim(),
      // A new ingredient starts at nothing. Stock arrives through a movement,
      // so the first delivery is a row that says where it came from.
      stock: const Quantity(0),
      lowStockThreshold: body['low_stock_threshold'] == null
          ? null
          : Quantity.parse(body['low_stock_threshold'] as String),
      isTracked: body['is_tracked'] as bool? ?? true,
      usedBy: const [],
    );
    _ingredients[id] = ing;
    _movements[id] = [];
    return ing;
  }

  @override
  Future<Ingredient> updateIngredient(
    String ingredientId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    _seedStock();
    final old = _ingredient(ingredientId);
    final updated = _copy(
      old,
      name: (changes['name'] as String?)?.trim(),
      unit: (changes['unit'] as String?)?.trim(),
      clearThreshold: changes['clear_low_stock_threshold'] == true,
      lowStockThreshold: changes['low_stock_threshold'] == null
          ? null
          : Quantity.parse(changes['low_stock_threshold'] as String),
      isTracked: changes['is_tracked'] as bool?,
    );
    _ingredients[ingredientId] = updated;
    return _withUses(updated);
  }

  @override
  Future<void> deleteIngredient(String ingredientId) async {
    await _ensureLoaded();
    _seedStock();
    _ingredient(ingredientId);
    _ingredients.remove(ingredientId);
    _movements.remove(ingredientId);
    _recipes.removeWhere((_, r) => r.ingredientId == ingredientId);
  }

  @override
  Future<Ingredient> recordStock(
    String ingredientId, {
    Quantity? delta,
    Quantity? counted,
    StockReason reason = StockReason.adjustment,
    String? note,
  }) async {
    await _ensureLoaded();
    _seedStock();
    final ing = _ingredient(ingredientId);

    final change = counted != null ? counted - ing.stock : delta!;
    final next = counted ?? (ing.stock + delta!);

    // A count that matches is not a movement. The server's CHECK refuses a zero
    // delta for the same reason: "nothing changed" is noise in the one table
    // that has to stay readable.
    if (!change.isZero) {
      _movements[ingredientId] = [
        StockMovement(
          id: _id('mv'),
          ingredientId: ingredientId,
          delta: change,
          reason: counted != null ? StockReason.count : reason,
          at: DateTime.now(),
          note: note,
        ),
        ...?_movements[ingredientId],
      ];
    }

    final updated = _copy(ing, stock: next);
    _ingredients[ingredientId] = updated;
    return _withUses(updated);
  }

  @override
  Future<List<StockMovement>> stockMovements(String ingredientId) async {
    await _ensureLoaded();
    _seedStock();
    _ingredient(ingredientId);
    return [...?_movements[ingredientId]];
  }

  @override
  Future<List<RecipeItem>> recipe({String? productId, String? addonId}) async {
    await _ensureLoaded();
    _seedStock();
    final out =
        [
          for (final r in _recipes.values)
            if ((productId != null && r.productId == productId) ||
                (addonId != null && r.addonId == addonId))
              r,
        ]..sort(
          (a, b) => a.ingredientName.toLowerCase().compareTo(
            b.ingredientName.toLowerCase(),
          ),
        );
    return out;
  }

  @override
  Future<RecipeItem> linkRecipe({
    required String ingredientId,
    String? productId,
    String? addonId,
    String? serviceKind,
    String? serviceVariant,
    required Quantity quantity,
  }) async {
    await _ensureLoaded();
    _seedStock();
    final ing = _ingredient(ingredientId);

    // Upsert, like the server: "link cheese" and "link cheese, 2 not 1" are the
    // same gesture from the screen that does it.
    for (final entry in _recipes.entries.toList()) {
      final r = entry.value;
      if (r.ingredientId != ingredientId) continue;
      if (r.productId != productId ||
          r.addonId != addonId ||
          r.serviceKind != serviceKind ||
          r.serviceVariant != serviceVariant) {
        continue;
      }
      final updated = RecipeItem(
        id: r.id,
        ingredientId: ingredientId,
        quantity: quantity,
        ingredientName: ing.name,
        ingredientUnit: ing.unit,
        productId: productId,
        addonId: addonId,
        serviceKind: serviceKind,
        serviceVariant: serviceVariant,
      );
      _recipes[entry.key] = updated;
      return updated;
    }

    final id = _id('rec');
    final item = RecipeItem(
      id: id,
      ingredientId: ingredientId,
      quantity: quantity,
      ingredientName: ing.name,
      ingredientUnit: ing.unit,
      productId: productId,
      addonId: addonId,
      serviceKind: serviceKind,
      serviceVariant: serviceVariant,
    );
    _recipes[id] = item;
    return item;
  }

  @override
  Future<void> unlinkRecipe(String recipeItemId) async {
    await _ensureLoaded();
    _seedStock();
    if (_recipes.remove(recipeItemId) == null) {
      throw ApiException(404, 'not_found', 'No such recipe line.', const {});
    }
  }

  // --- A brand's own stock template -----------------------------------------
  //
  // The same shape as the store-scoped maps above, minus everything that only
  // means something once something is trading: no stock quantity, no
  // movements. Nothing seeds these - an empty template is the honest starting
  // point for a brand, unlike a store's shelf.

  final Map<String, BrandIngredient> _brandIngredients = {};
  final Map<String, BrandRecipeItem> _brandRecipes = {};

  BrandIngredient _brandIngredient(String id) {
    final found = _brandIngredients[id];
    if (found == null) {
      throw ApiException(404, 'not_found', 'No such ingredient.', const {});
    }
    return found;
  }

  @override
  Future<List<BrandIngredient>> brandIngredients(String brandId) async {
    await _ensureLoaded();
    final out = [
      for (final i in _brandIngredients.values)
        if (i.brandId == brandId) i,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  @override
  Future<BrandIngredient> createBrandIngredient(
    String brandId,
    Map<String, dynamic> body,
  ) async {
    await _ensureLoaded();
    final id = _id('bing');
    final ing = BrandIngredient(
      id: id,
      brandId: brandId,
      name: (body['name'] as String? ?? '').trim(),
      unit: (body['unit'] as String? ?? 'each').trim(),
      lowStockThreshold: body['low_stock_threshold'] == null
          ? null
          : Quantity.parse(body['low_stock_threshold'] as String),
      isTracked: body['is_tracked'] as bool? ?? true,
    );
    _brandIngredients[id] = ing;
    return ing;
  }

  @override
  Future<BrandIngredient> updateBrandIngredient(
    String brandId,
    String ingredientId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    final old = _brandIngredient(ingredientId);
    final updated = BrandIngredient(
      id: old.id,
      brandId: old.brandId,
      name: (changes['name'] as String?)?.trim() ?? old.name,
      unit: (changes['unit'] as String?)?.trim() ?? old.unit,
      lowStockThreshold: changes.containsKey('low_stock_threshold')
          ? (changes['low_stock_threshold'] == null
                ? null
                : Quantity.parse(changes['low_stock_threshold'] as String))
          : old.lowStockThreshold,
      isTracked: changes['is_tracked'] as bool? ?? old.isTracked,
    );
    _brandIngredients[ingredientId] = updated;
    return updated;
  }

  @override
  Future<void> deleteBrandIngredient(
    String brandId,
    String ingredientId,
  ) async {
    await _ensureLoaded();
    _brandIngredient(ingredientId);
    _brandIngredients.remove(ingredientId);
    _brandRecipes.removeWhere((_, r) => r.brandIngredientId == ingredientId);
  }

  @override
  Future<List<BrandRecipeItem>> brandRecipe(
    String brandId, {
    String? productId,
    String? addonId,
  }) async {
    await _ensureLoaded();
    final out =
        [
          for (final r in _brandRecipes.values)
            if ((productId != null && r.brandProductId == productId) ||
                (addonId != null && r.brandAddonId == addonId))
              r,
        ]..sort(
          (a, b) => a.ingredientName.toLowerCase().compareTo(
            b.ingredientName.toLowerCase(),
          ),
        );
    return out;
  }

  @override
  Future<BrandRecipeItem> linkBrandRecipe(
    String brandId, {
    required String ingredientId,
    String? productId,
    String? addonId,
    required Quantity quantity,
  }) async {
    await _ensureLoaded();
    final ing = _brandIngredient(ingredientId);

    for (final entry in _brandRecipes.entries.toList()) {
      final r = entry.value;
      if (r.brandIngredientId != ingredientId) continue;
      if (r.brandProductId != productId || r.brandAddonId != addonId) continue;
      final updated = BrandRecipeItem(
        id: r.id,
        brandIngredientId: ingredientId,
        quantity: quantity,
        ingredientName: ing.name,
        ingredientUnit: ing.unit,
        brandProductId: productId,
        brandAddonId: addonId,
      );
      _brandRecipes[entry.key] = updated;
      return updated;
    }

    final id = _id('brec');
    final item = BrandRecipeItem(
      id: id,
      brandIngredientId: ingredientId,
      quantity: quantity,
      ingredientName: ing.name,
      ingredientUnit: ing.unit,
      brandProductId: productId,
      brandAddonId: addonId,
    );
    _brandRecipes[id] = item;
    return item;
  }

  @override
  Future<void> unlinkBrandRecipe(String brandId, String recipeItemId) async {
    await _ensureLoaded();
    if (_brandRecipes.remove(recipeItemId) == null) {
      throw ApiException(404, 'not_found', 'No such recipe line.', const {});
    }
  }

  // --- Option groups ------------------------------------------------------
  //
  // The fixture nests groups inside the products that ask them, which is the
  // READ shape. Editing needs the other one — a group is a store-level row that
  // several products point at — so the first write flattens them into [_groups]
  // and every product's list is rendered back out of that map afterwards. Edit
  // "Choose your size" once and all nine burgers change, which is the whole
  // point of the group being a row rather than a field.

  final Map<String, AddonGroup> _groups = {};
  bool _flattened = false;

  void _flatten() {
    if (_flattened) return;
    _flattened = true;
    for (final menu in _menus.values) {
      for (final product in menu.allProducts) {
        for (final group in product.addonGroups) {
          _groups[group.id] = group;
        }
      }
    }
  }

  /// Rewrites every product's groups from [_groups], keeping each product's own
  /// order and dropping any group that has since been deleted.
  void _republish() {
    List<Product> map(List<Product> products) => [
      for (final p in products)
        p._withGroups([
          for (final g in p.addonGroups)
            if (_groups[g.id] != null) _groups[g.id]!,
        ]),
    ];

    for (final storeId in _menus.keys.toList()) {
      final menu = _menus[storeId]!;
      _menus[storeId] = Menu(
        store: menu.store,
        categories: [
          for (final c in menu.categories)
            MenuCategory(category: c.category, products: map(c.products)),
        ],
        uncategorised: map(menu.uncategorised),
        fetchedAt: DateTime.now(),
      );
    }
  }

  AddonGroup _group(String groupId) {
    final group = _groups[groupId];
    if (group == null) {
      throw ApiException(404, 'not_found', 'No such option group.', const {});
    }
    return group;
  }

  @override
  Future<List<AddonGroup>> storeAddonGroups(String storeId) async {
    await _ensureLoaded();
    _flatten();
    final store = _resolveStore(storeId);
    final groups = [
      for (final g in _groups.values)
        if (g.storeId == store.id) g,
    ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return groups;
  }

  @override
  Future<AddonGroup> createAddonGroup(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    await _ensureLoaded();
    _flatten();
    final store = _resolveStore(storeId);
    final group = AddonGroup.fromJson({
      ...body,
      'id': _id('g'),
      'store_id': store.id,
      'options': const [],
    });
    _groups[group.id] = group;
    return group;
  }

  @override
  Future<AddonGroup> updateAddonGroup(
    String groupId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    _flatten();
    final group = _group(groupId);
    final updated = AddonGroup.fromJson({
      ..._groupJson(group),
      ...changes,
      'id': group.id,
      'store_id': group.storeId,
    });
    _groups[groupId] = updated;
    _republish();
    return updated;
  }

  @override
  Future<void> deleteAddonGroup(String groupId) async {
    await _ensureLoaded();
    _flatten();
    _group(groupId);
    _groups.remove(groupId);
    _republish();
  }

  @override
  Future<Addon> createAddon(String groupId, Map<String, dynamic> body) async {
    await _ensureLoaded();
    _flatten();
    final group = _group(groupId);
    final addon = Addon.fromJson({
      ...body,
      'id': _id('a'),
      'addon_group_id': group.id,
    });
    _groups[groupId] = AddonGroup.fromJson({
      ..._groupJson(group),
      'options': [
        for (final o in group.options) _addonJson(o),
        _addonJson(addon),
      ],
    });
    _republish();
    return addon;
  }

  @override
  Future<Addon> updateAddon(
    String addonId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    _flatten();
    for (final group in _groups.values.toList()) {
      Addon? existing;
      for (final o in group.options) {
        if (o.id == addonId) existing = o;
      }
      if (existing == null) continue;
      final updated = Addon.fromJson({
        ..._addonJson(existing),
        ...changes,
        'id': existing.id,
        'addon_group_id': existing.addonGroupId,
      });
      _groups[group.id] = AddonGroup.fromJson({
        ..._groupJson(group),
        'options': [
          for (final o in group.options)
            if (o.id == addonId) _addonJson(updated) else _addonJson(o),
        ],
      });
      _republish();
      return updated;
    }
    throw ApiException(404, 'not_found', 'No such option.', const {});
  }

  @override
  Future<void> deleteAddon(String addonId) async {
    await _ensureLoaded();
    _flatten();
    for (final group in _groups.values.toList()) {
      if (!group.options.any((o) => o.id == addonId)) continue;
      _groups[group.id] = AddonGroup.fromJson({
        ..._groupJson(group),
        'options': [
          for (final o in group.options)
            if (o.id != addonId) _addonJson(o),
        ],
      });
      _republish();
      return;
    }
    throw ApiException(404, 'not_found', 'No such option.', const {});
  }

  @override
  Future<void> setProductAddonGroups(
    String productId,
    List<String> groupIds,
  ) async {
    await _ensureLoaded();
    _flatten();
    final groups = [for (final id in groupIds) _group(id)];
    _replaceProduct(productId, (p) => p._withGroups(groups));
  }

  // --- Catalogue writes ---------------------------------------------------
  //
  // Products live inside their menu rather than in a flat map, so each of these
  // rebuilds the menu around the changed row. Verbose, and honest about the
  // fact that the real catalogue is a tree.

  @override
  Future<Product> setProductAvailability(
    String productId,
    bool isAvailable,
  ) async {
    await _ensureLoaded();
    final updated = _replaceProduct(
      productId,
      (p) => p.withAvailability(isAvailable),
    );
    return updated;
  }

  @override
  Future<Product> updateProduct(
    String productId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    return _replaceProduct(productId, (p) {
      final merged = <String, dynamic>{
        'id': p.id,
        'store_id': p.storeId,
        'category_id': p.categoryId,
        'name': p.name,
        'description': p.description,
        'image_url': p.imageUrl,
        'price_cents': p.priceCents,
        'display_price_cents': p.displayPriceCents,
        'no_markup': p.noMarkup,
        'compare_at_price_cents': p.compareAtPriceCents,
        'sku': p.sku,
        'is_available': p.isAvailable,
        'is_available_online': p.isAvailableOnline,
        'is_featured': p.isFeatured,
        'prep_time_minutes': p.prepTimeMinutes,
        'calories': p.calories,
        'tags': p.tags,
        'sort_order': p.sortOrder,
        ...changes,
      };
      // A price change moves the display price with it, the way the server's
      // markup recomputation does — otherwise editing a price in the demo
      // shows the old one everywhere the app sums.
      if (changes.containsKey('price_cents') &&
          !changes.containsKey('display_price_cents')) {
        final store = _stores[p.storeId];
        final rate = p.noMarkup ? 0.0 : (store?.markupRate ?? 0);
        final price = (changes['price_cents'] as num).toInt();
        merged['display_price_cents'] = (price * (1 + rate)).round();
      }
      return Product.fromJson({...merged, 'addon_groups': const []})
          ._withGroups(p.addonGroups);
    });
  }

  Product _replaceProduct(String productId, Product Function(Product) edit) {
    for (final storeId in _menus.keys) {
      final menu = _menus[storeId]!;
      Product? result;

      List<Product> mapProducts(List<Product> products) => [
        for (final p in products)
          if (p.id == productId) (result = edit(p)) else p,
      ];

      final categories = [
        for (final c in menu.categories)
          MenuCategory(category: c.category, products: mapProducts(c.products)),
      ];
      final uncategorised = mapProducts(menu.uncategorised);

      if (result != null) {
        _menus[storeId] = Menu(
          store: menu.store,
          categories: categories,
          uncategorised: uncategorised,
          fetchedAt: DateTime.now(),
        );
        return result!;
      }
    }
    throw ApiException(404, 'not_found', 'No such product.', const {});
  }

  @override
  Future<Product> createProduct(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    final menu = _menus[store.id]!;
    final price = (body['price_cents'] as num?)?.toInt() ?? 0;
    final product = Product.fromJson({
      ...body,
      'id': _id('p'),
      'store_id': store.id,
      'display_price_cents': (price * (1 + store.markupRate)).round(),
      'addon_groups': const [],
    });

    final categoryId = product.categoryId;
    _menus[store.id] = Menu(
      store: menu.store,
      categories: [
        for (final c in menu.categories)
          if (c.category.id == categoryId)
            MenuCategory(
              category: c.category,
              products: [...c.products, product],
            )
          else
            c,
      ],
      uncategorised: categoryId == null
          ? [...menu.uncategorised, product]
          : menu.uncategorised,
      fetchedAt: DateTime.now(),
    );
    return product;
  }

  @override
  Future<void> deleteProduct(String productId) async {
    await _ensureLoaded();
    for (final storeId in _menus.keys) {
      final menu = _menus[storeId]!;
      _menus[storeId] = Menu(
        store: menu.store,
        categories: [
          for (final c in menu.categories)
            MenuCategory(
              category: c.category,
              products: c.products.where((p) => p.id != productId).toList(),
            ),
        ],
        uncategorised: menu.uncategorised
            .where((p) => p.id != productId)
            .toList(),
        fetchedAt: DateTime.now(),
      );
    }
  }

  @override
  Future<Category> createCategory(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    final menu = _menus[store.id]!;
    final category = Category.fromJson({
      ...body,
      'id': _id('c'),
      'store_id': store.id,
      'sort_order': menu.categories.length,
    });
    _menus[store.id] = Menu(
      store: menu.store,
      categories: [
        ...menu.categories,
        MenuCategory(category: category, products: const []),
      ],
      uncategorised: menu.uncategorised,
      fetchedAt: DateTime.now(),
    );
    return category;
  }

  @override
  Future<Category> updateCategory(
    String categoryId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    for (final storeId in _menus.keys) {
      final menu = _menus[storeId]!;
      for (final c in menu.categories) {
        if (c.category.id != categoryId) continue;
        final updated = Category.fromJson({
          'id': c.category.id,
          'store_id': c.category.storeId,
          'name': c.category.name,
          'description': c.category.description,
          'image_url': c.category.imageUrl,
          'sort_order': c.category.sortOrder,
          'is_active': c.category.isActive,
          ...changes,
        });
        _menus[storeId] = Menu(
          store: menu.store,
          categories: [
            for (final each in menu.categories)
              if (each.category.id == categoryId)
                MenuCategory(category: updated, products: each.products)
              else
                each,
          ],
          uncategorised: menu.uncategorised,
          fetchedAt: DateTime.now(),
        );
        return updated;
      }
    }
    throw ApiException(404, 'not_found', 'No such category.', const {});
  }

  @override
  Future<void> deleteCategory(String categoryId) async {
    await _ensureLoaded();
    for (final storeId in _menus.keys) {
      final menu = _menus[storeId]!;
      _menus[storeId] = Menu(
        store: menu.store,
        categories: menu.categories
            .where((c) => c.category.id != categoryId)
            .toList(),
        uncategorised: menu.uncategorised,
        fetchedAt: DateTime.now(),
      );
    }
  }

  @override
  Future<void> reorderCategories(
    String storeId,
    List<String> categoryIds,
  ) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    final menu = _menus[store.id]!;
    final byId = {for (final c in menu.categories) c.category.id: c};
    _menus[store.id] = Menu(
      store: menu.store,
      categories: [
        for (final id in categoryIds)
          if (byId[id] != null) byId[id]!,
        for (final c in menu.categories)
          if (!categoryIds.contains(c.category.id)) c,
      ],
      uncategorised: menu.uncategorised,
      fetchedAt: DateTime.now(),
    );
  }

  @override
  Future<Store> updateStore(
    String storeId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    final current = _resolveStore(storeId);
    final updated = Store.fromJson({
      'id': current.id,
      'name': current.name,
      'slug': current.slug,
      'description': current.description,
      'phone': current.phone,
      'email': current.email,
      'logo_url': current.logoUrl,
      'banner_url': current.bannerUrl,
      'theme_primary_color': current.themePrimaryColor,
      'theme_primary_ink_color': current.themePrimaryInkColor,
      'theme_font_family': current.themeFontFamily,
      'currency': current.currency,
      'status': current.status,
      'is_open': current.isOpen,
      'opens_at': current.opensAt,
      'closes_at': current.closesAt,
      'city': current.city,
      'address_line1': current.addressLine1,
      'latitude': current.latitude,
      'longitude': current.longitude,
      'delivery_fee_cents': current.deliveryFeeCents,
      'min_order_cents': current.minOrderCents,
      'delivery_base_fee_cents': current.deliveryBaseFeeCents,
      'delivery_per_km_cents': current.deliveryPerKmCents,
      'delivery_min_fee_cents': current.deliveryMinFeeCents,
      'delivery_max_fee_cents': current.deliveryMaxFeeCents,
      'delivery_radius_km': current.deliveryRadiusKm,
      'delivery_mode': current.deliveryMode,
      'prep_time_minutes': current.prepTimeMinutes,
      'rating': current.rating,
      'rating_count': current.ratingCount,
      'markup_rate': current.markupRate,
      'markup_type': current.markupType,
      'brand_id': current.brandId,
      'auto_sync_price': current.autoSyncPrice,
      'accepts_online': current.acceptsOnline,
      'accepts_card': current.acceptsCard,
      'accepts_cash': current.acceptsCash,
      'accepts_transfer': current.acceptsTransfer,
      'accepts_delivery': current.acceptsDelivery,
      'accepts_collect': current.acceptsCollect,
      'cuisines': current.cuisines,
      ...changes,
    });
    _stores[current.id] = updated;
    final menu = _menus[current.id];
    if (menu != null) {
      _menus[current.id] = Menu(
        store: updated,
        categories: menu.categories,
        uncategorised: menu.uncategorised,
        fetchedAt: menu.fetchedAt,
      );
    }
    return updated;
  }

  @override
  Future<Store> setStoreOpen(String storeId, bool isOpen) =>
      updateStore(storeId, {'is_open': isOpen});

  @override
  Future<CurrentShift?> currentShift(String storeId) async {
    await _ensureLoaded();
    final shift = _openShifts[storeId];
    if (shift == null) return null;
    return CurrentShift(
      id: shift.id,
      openedAt: shift.openedAt,
      cashierName: shift.cashierName ?? 'Demo cashier',
    );
  }

  @override
  Future<OpenedShift> openShift(
    String storeId, {
    required String accessCode,
    required int openingFloatCents,
    String? clientOpenId,
  }) async {
    await _ensureLoaded();

    if (_openShifts.containsKey(storeId)) {
      throw ApiException(
        409,
        'shift_already_open',
        'somebody is already on this till',
        const {},
      );
    }
    // One code, so the demo can be driven without an operator having set one
    // up. The real backend checks an HMAC against the shop's staff.
    if (accessCode != _demoAccessCode) {
      throw ApiException(
        401,
        'invalid_access_code',
        'that code does not open this till',
        const {},
      );
    }

    final shift = Shift(
      id: 'shift-${_shiftSeq++}',
      storeId: storeId,
      userId: 'demo-user',
      openedAt: DateTime.now(),
      openingFloatCents: openingFloatCents,
      cashierName: 'Demo cashier',
    );
    _openShifts[storeId] = shift;
    _shifts.add(shift);

    return OpenedShift(
      shift: shift,
      token: 'demo-session',
      expiresAt: DateTime.now().add(const Duration(hours: 8)),
    );
  }

  @override
  Future<ShiftSummary> shiftSummary(String shiftId) async {
    await _ensureLoaded();
    return _summaryFor(_shiftById(shiftId));
  }

  @override
  Future<ShiftSummary> closeShift(
    String shiftId, {
    required int countedCashCents,
    String? notes,
    String? clientCloseId,
    String? authToken,
  }) async {
    await _ensureLoaded();

    final shift = _shiftById(shiftId);
    final closed = Shift(
      id: shift.id,
      storeId: shift.storeId,
      userId: shift.userId,
      openedAt: shift.openedAt,
      closedAt: DateTime.now(),
      openingFloatCents: shift.openingFloatCents,
      countedCashCents: countedCashCents,
      notes: notes,
      cashierName: shift.cashierName,
    );

    _openShifts.remove(shift.storeId);
    final index = _shifts.indexWhere((s) => s.id == shift.id);
    if (index != -1) _shifts[index] = closed;

    return _summaryFor(closed);
  }

  @override
  Future<Shift> forceCloseShift(String shiftId, {required String notes}) async {
    await _ensureLoaded();
    final shift = _shiftById(shiftId);
    if (!shift.isOpen) {
      throw ApiException(
        409,
        'shift_closed',
        'this shift has already been closed',
        const {},
      );
    }
    final why = notes.trim();
    final closed = Shift(
      id: shift.id,
      storeId: shift.storeId,
      userId: shift.userId,
      openedAt: shift.openedAt,
      closedAt: DateTime.now(),
      openingFloatCents: shift.openingFloatCents,
      // No count: a force close is a rescue, not a cash-up - as the server.
      notes: why.isEmpty ? 'Force-closed' : 'Force-closed: $why',
      cashierName: shift.cashierName,
    );
    _openShifts.remove(shift.storeId);
    final index = _shifts.indexWhere((s) => s.id == shift.id);
    if (index != -1) _shifts[index] = closed;
    return closed;
  }

  @override
  Future<List<Shift>> shifts(String storeId, {String? userId}) async {
    await _ensureLoaded();
    return [
      for (final s in _shifts.reversed)
        if (s.storeId == storeId && (userId == null || s.userId == userId))
          Shift(
            id: s.id,
            storeId: s.storeId,
            userId: s.userId,
            openedAt: s.openedAt,
            closedAt: s.closedAt,
            openingFloatCents: s.openingFloatCents,
            countedCashCents: s.countedCashCents,
            notes: s.notes,
            cashierName: s.cashierName,
            takings: _takingsFor(s),
          ),
    ];
  }

  @override
  Future<void> setAccessCode(String storeId, String userId, String code) async {
    await _ensureLoaded();
    // Nothing to store: the demo accepts one fixed code, and pretending to
    // save another would let somebody set one here and then fail to sign in
    // with it, which is worse than doing nothing visibly.
  }

  /// The takings of one demo shift: every till order placed while it was
  /// open, split by payment method exactly the way the server's own
  /// Shifts.Takings query does — cash, card and mobile_money (Transfer)
  /// each their own bucket, anything else (or unset) falling to "other".
  /// Getting this wrong is not cosmetic: [_summaryFor] derives expected
  /// cash from [ShiftTakings.cashCents] alone, so a transfer sale wrongly
  /// counted as cash would tell a cashier the drawer should hold money a
  /// transfer never put there.
  ShiftTakings _takingsFor(Shift shift) {
    var orders = 0;
    var total = 0;
    var cash = 0;
    var card = 0;
    var mobileMoney = 0;
    var other = 0;

    for (final order in _orders.values) {
      if (order.storeId != shift.storeId) continue;
      if (!order.isPos) continue;
      if (order.createdAt.isBefore(shift.openedAt)) continue;
      final closed = shift.closedAt;
      if (closed != null && order.createdAt.isAfter(closed)) continue;

      orders++;
      total += order.totalCents;
      switch (order.paymentMethod) {
        case 'cash':
          cash += order.totalCents;
        case 'card':
          card += order.totalCents;
        case 'mobile_money':
          mobileMoney += order.totalCents;
        default:
          other += order.totalCents;
      }
    }

    return ShiftTakings(
      orders: orders,
      totalCents: total,
      cashCents: cash,
      cardCents: card,
      mobileMoneyCents: mobileMoney,
      otherCents: other,
    );
  }

  ShiftSummary _summaryFor(Shift shift) {
    final takings = _takingsFor(shift);
    final expected = shift.openingFloatCents + takings.cashCents;
    final counted = shift.countedCashCents;
    return ShiftSummary(
      shift: shift,
      takings: takings,
      expectedCashCents: expected,
      varianceCents: counted == null ? null : counted - expected,
    );
  }

  Shift _shiftById(String id) {
    for (final s in _shifts) {
      if (s.id == id) return s;
    }
    throw ApiException(404, 'not_found', 'no such shift', const {});
  }

  @override
  Future<DispatchAvailability> dispatchAvailability(String storeId) async {
    await _ensureLoaded();
    // Counted off the same fleet the demo dispatches against, so the number on
    // the orders screen matches the drivers the demo will actually offer work
    // to rather than being a decorative constant.
    var available = 0;
    var busy = 0;
    for (final d in _drivers.values) {
      if (d.status == DriverStatus.available) available++;
      if (d.status == DriverStatus.busy) busy++;
    }
    return DispatchAvailability(
      available: available,
      busy: busy,
      radiusKm: 40,
      located: true,
    );
  }

  @override
  Future<DispatchAvailability> myDispatchAvailability() async {
    await _ensureLoaded();
    // The demo has one fleet and no geography worth averaging, so the answer is
    // the same count with the number of shops attached. Deliberately not a
    // second tally: two ways to count one fleet is how the two screens would
    // come to disagree.
    final all = await dispatchAvailability(_stores.values.first.id);
    return DispatchAvailability(
      available: all.available,
      busy: all.busy,
      radiusKm: all.radiusKm,
      located: all.located,
      stores: _stores.length,
    );
  }

  @override
  Stream<StockLevelEvent> stockEvents(String storeId) async* {
    await _ensureLoaded();
    // The demo deducts nothing, so nothing ever moves. An empty stream is the
    // honest answer - inventing counts here would make the stock screen look
    // alive in a mode where the numbers are fiction.
    yield* const Stream<StockLevelEvent>.empty();
  }

  @override
  Stream<MenuChangedEvent> menuEvents(String storeId) async* {
    await _ensureLoaded();
    // Nothing outside this session ever edits the demo catalogue, so there is
    // nothing to be nudged about - same reasoning as stockEvents above.
    yield* const Stream<MenuChangedEvent>.empty();
  }

  @override
  Future<Page<Store>> setupStores({String? query, int limit = 50}) async {
    await _ensureLoaded();
    final needle = (query ?? '').trim().toLowerCase();
    final all = [
      for (final s in _stores.values)
        if (needle.isEmpty || s.name.toLowerCase().contains(needle)) s,
    ];
    return Page(all.take(limit).toList(), null);
  }

  @override
  Future<void> reportStoreLocation(
    String storeId,
    double latitude,
    double longitude,
  ) => updateStore(storeId, {'latitude': latitude, 'longitude': longitude});

  @override
  Future<StaffSession> staffSession(
    String storeId, {
    required String accessCode,
  }) async {
    await _ensureLoaded();
    // Any code opens the demo, the same way its shift route does: there is no
    // real staff table to check against, and refusing would leave the kitchen
    // unreachable in the mode that exists to show every screen.
    return StaffSession(
      token: 'demo-staff-session',
      expiresAt: DateTime.now().add(const Duration(hours: 12)),
      userId: 'demo-user',
      name: 'Demo cashier',
    );
  }

  @override
  Future<void> kitchenHeartbeat(String storeId) async {}

  @override
  Future<bool> kitchenPresence(String storeId) async {
    // Always staffed here: demo mode exists to show the whole product
    // working, not to hide "Send to kitchen" by default.
    return true;
  }

  // --- Orders -------------------------------------------------------------

  @override
  Future<Page<Order>> storeOrders(
    String storeId, {
    OrderStatus? status,
    bool activeOnly = true,
    String? cursor,
    int limit = 20,
  }) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    final matches =
        _orders.values
            .where((o) => o.storeId == store.id)
            .where((o) => status == null || o.status == status)
            .where((o) => status != null || !activeOnly || !o.status.isTerminal)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    // Line items are stripped on a list, exactly as the server strips them, so
    // nothing gets built assuming a feed carries them.
    return Page([for (final o in matches.take(limit)) _withoutItems(o)], null);
  }

  @override
  Future<Order> order(String orderIdOrNumber) async {
    await _ensureLoaded();
    final byId = _orders[orderIdOrNumber];
    if (byId != null) return byId;
    for (final o in _orders.values) {
      if (o.orderNumber == orderIdOrNumber) return o;
    }
    throw ApiException(404, 'not_found', 'No such order.', const {});
  }

  @override
  Future<Order> setOrderStatus(
    String orderId,
    OrderStatus status, {
    String? reason,
  }) async {
    await _ensureLoaded();
    final current = await order(orderId);

    // The 409 the real server returns. Reproduced here so a screen that offers
    // an impossible move is caught in the demo rather than in a kitchen.
    if (!current.status.canTransitionTo(status)) {
      throw ApiException(
        409,
        'invalid_transition',
        'An order that is ${current.status.label.toLowerCase()} '
            'cannot become ${status.label.toLowerCase()}.',
        const {},
      );
    }

    final updated = _copyOrder(current, status: status, reason: reason);
    _orders[updated.id] = updated;
    _feed.add(
      OrderStatusEvent(
        orderId: updated.id,
        orderNumber: updated.orderNumber,
        status: status,
        at: DateTime.now(),
      ),
    );
    return updated;
  }

  /// The server's refusals for an override's code, reproduced offline - see
  /// verifyAuthorizationCode in live-upskale-labs.
  void _checkDemoAuthorizationCode(String code) {
    final trimmed = code.trim();
    if (trimmed.isEmpty) {
      throw ApiException(422, 'validation_error', 'validation failed', const {
        'authorization_code': 'is required',
      });
    }
    if (!RegExp(r'^\d{4,8}$').hasMatch(trimmed) || trimmed == '0000') {
      throw ApiException(
        403,
        'invalid_authorization_code',
        "That authorization code isn't right for this shop. Check it with "
            'whoever approves overrides here, then try again.',
        const {},
      );
    }
  }

  @override
  Future<Order> forceOrderStatus(
    String orderId,
    OrderStatus status, {
    String? reason,
    required String authorizationCode,
  }) async {
    await _ensureLoaded();
    final current = await order(orderId);

    // Demo mode has no authorizers to check a code against, so any code of
    // the server's shape is accepted - except 0000, which is refused exactly
    // as the server refuses a wrong code, so the error can be seen offline.
    _checkDemoAuthorizationCode(authorizationCode);

    final updated = _copyOrder(current, status: status, reason: reason);
    _orders[updated.id] = updated;
    _feed.add(
      OrderStatusEvent(
        orderId: updated.id,
        orderNumber: updated.orderNumber,
        status: status,
        at: DateTime.now(),
      ),
    );
    return updated;
  }

  @override
  Future<Order> editOrderItems(
    String orderId,
    List<CartLine> lines, {
    required String authorizationCode,
  }) async {
    await _ensureLoaded();
    final current = await order(orderId);

    _checkDemoAuthorizationCode(authorizationCode);
    // Reproduces the server's two refusals — see Orders.ReplaceItems.
    if (current.status != OrderStatus.pending) {
      throw ApiException(
        409,
        'conflict',
        'an order can only be edited while pending',
        const {},
      );
    }
    if (current.editedAt != null) {
      throw ApiException(
        409,
        'already_edited',
        'this order has already been edited once',
        const {},
      );
    }

    OrderItemOption toOption(SelectedOption s) => OrderItemOption(
      groupName: null,
      name: s.option.name,
      priceDeltaCents: s.option.priceDeltaCents,
      quantity: s.quantity,
      children: s.children.map(toOption).toList(growable: false),
    );

    var subtotal = 0;
    final items = <OrderItem>[];
    for (final line in lines) {
      final addonsTotal = line.selected
          .expand((s) => s.flattened)
          .fold<int>(
            0,
            (sum, s) => sum + s.option.priceDeltaCents * s.quantity,
          );
      final lineTotal = (line.product.priceCents + addonsTotal) * line.quantity;
      subtotal += lineTotal;

      items.add(
        OrderItem(
          id: _id('i'),
          productId: line.product.id,
          productName: line.product.name,
          quantity: line.quantity,
          unitPriceCents: line.product.priceCents,
          addonsTotalCents: addonsTotal,
          lineTotalCents: lineTotal,
          markupCents: 0,
          notes: line.note,
          options: line.selected.map(toOption).toList(growable: false),
        ),
      );
    }

    // Everything but the items is untouched — editing is items-only, not a
    // re-quote of the whole order — so the total is the new subtotal plus
    // whatever the order already carried for delivery/tax/tip/discount.
    final total =
        subtotal +
        current.deliveryFeeCents +
        current.taxCents +
        current.tipCents -
        current.discountCents;

    final updated = _copyOrder(
      current,
      items: items,
      subtotalCents: subtotal,
      totalCents: total,
      editedAt: DateTime.now(),
    );
    _orders[updated.id] = updated;
    return updated;
  }

  @override
  Stream<OrderStatusEvent> storeEvents(String storeId) async* {
    await _ensureLoaded();
    final store = _resolveStore(storeId);

    // The current state of everything live arrives on connect, so a queue
    // opened mid-service renders without waiting for something to change.
    for (final o in _orders.values) {
      if (o.storeId != store.id || o.status.isTerminal) continue;
      yield OrderStatusEvent(
        orderId: o.id,
        orderNumber: o.orderNumber,
        status: o.status,
        at: o.createdAt,
      );
    }

    _startTicker(store.id);

    yield* _feed.stream.where((e) {
      final o = _orders[e.orderId];
      return o != null && o.storeId == store.id;
    });
  }

  @override
  Future<List<StaffPerson>> allStaff() async {
    await _ensureLoaded();
    // Built from the per-store lists the demo already holds, so it shows the
    // same people the store screens do rather than a second invented set.
    final byUser = <String, StaffPerson>{};
    for (final entry in _staff.entries) {
      final store = _stores[entry.key];
      if (store == null) continue;
      for (final member in entry.value) {
        final existing = byUser[member.userId];
        final post = StaffPost(
          storeId: store.id,
          storeName: store.name,
          role: member.role,
        );
        byUser[member.userId] = StaffPerson(
          userId: member.userId,
          displayName: member.displayName,
          email: member.email,
          posts: [...?existing?.posts, post],
        );
      }
    }
    return byUser.values.toList();
  }

  // --- Brands -------------------------------------------------------------
  //
  // The demo carries one brand built from its own seeded store, so the pane has
  // something to show. Applying it copies nothing further: the demo has a
  // single store, and that store IS where the menu came from.

  final Map<String, Brand> _brands = {};
  int _brandSeq = 1;

  @override
  Future<List<Brand>> brands() async {
    await _ensureLoaded();
    return _brands.values.toList();
  }

  @override
  Future<Brand> createBrand({
    required String name,
    String? description,
    String? currency,
  }) async {
    await _ensureLoaded();
    final brand = Brand(
      id: 'brand-${_brandSeq++}',
      name: name,
      slug: name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-'),
      description: description,
      currency: currency ?? 'ZAR',
      status: 'active',
      locations: 0,
      items: 0,
    );
    _brands[brand.id] = brand;
    return brand;
  }

  @override
  Future<CopyReport> importBrandMenu(String brandId, String storeId) async {
    await _ensureLoaded();
    // Counts what IS there rather than inventing figures: an operator reading
    // "185 items" in the demo and 4 against the real server would learn the
    // wrong thing about what the button does.
    final menu = _menus[storeId];
    if (menu == null) {
      return const CopyReport(
        categories: 0,
        addonGroups: 0,
        addons: 0,
        products: 0,
      );
    }

    return CopyReport(
      categories: menu.categories.length,
      addonGroups: 0,
      addons: 0,
      products: menu.categories.fold(0, (n, c) => n + c.products.length),
    );
  }

  @override
  Future<CopyReport> applyBrand(String brandId, String storeId) async {
    await _ensureLoaded();
    // Nothing to copy: the demo's only store is the one the menu came from, so
    // every row is already linked. That is also what the live call returns on a
    // second press, which makes this the honest answer rather than a stub.
    return const CopyReport(
      categories: 0,
      addonGroups: 0,
      addons: 0,
      products: 0,
    );
  }

  // The demo keeps brand menus in memory, keyed by brand. Enough for the editor
  // to be exercised offline; nothing is copied anywhere, because the demo has
  // one store and it is already the source.
  final Map<String, List<BrandCategory>> _brandCategories = {};
  final Map<String, List<BrandProduct>> _brandProducts = {};
  int _brandMenuSeq = 1;

  @override
  Future<BrandMenu> brandMenu(String brandId) async {
    await _ensureLoaded();
    final brand = _brands[brandId];
    if (brand == null) throw StateError('no such brand');

    return BrandMenu(
      brand: brand,
      categories: List.of(_brandCategories[brandId] ?? const []),
      products: List.of(_brandProducts[brandId] ?? const []),
      groups: const [],
    );
  }

  @override
  Future<void> createBrandCategory(String brandId, String name) async {
    await _ensureLoaded();
    (_brandCategories[brandId] ??= []).add(
      BrandCategory(
        id: 'bc-${_brandMenuSeq++}',
        brandId: brandId,
        name: name,
        sortOrder: (_brandCategories[brandId] ?? const []).length,
        isActive: true,
      ),
    );
  }

  @override
  Future<void> renameBrandCategory(
    String brandId,
    String categoryId,
    String name,
  ) async {
    await _ensureLoaded();
    final list = _brandCategories[brandId] ?? [];
    final i = list.indexWhere((c) => c.id == categoryId);
    if (i < 0) return;
    final old = list[i];
    list[i] = BrandCategory(
      id: old.id,
      brandId: old.brandId,
      name: name,
      description: old.description,
      sortOrder: old.sortOrder,
      isActive: old.isActive,
    );
  }

  @override
  Future<void> deleteBrandCategory(String brandId, String categoryId) async {
    await _ensureLoaded();
    _brandCategories[brandId]?.removeWhere((c) => c.id == categoryId);
    // Items outlive their section, exactly as the tombstone on the server
    // leaves them: the section going does not take the food with it.
    final products = _brandProducts[brandId] ?? [];
    for (var i = 0; i < products.length; i++) {
      if (products[i].brandCategoryId != categoryId) continue;
      final old = products[i];
      products[i] = BrandProduct(
        id: old.id,
        brandId: old.brandId,
        name: old.name,
        description: old.description,
        priceCents: old.priceCents,
        isAvailable: old.isAvailable,
        sortOrder: old.sortOrder,
      );
    }
  }

  @override
  Future<void> createBrandProduct(
    String brandId, {
    required String name,
    required int priceCents,
    String? categoryId,
  }) async {
    await _ensureLoaded();
    (_brandProducts[brandId] ??= []).add(
      BrandProduct(
        id: 'bp-${_brandMenuSeq++}',
        brandId: brandId,
        brandCategoryId: categoryId,
        name: name,
        priceCents: priceCents,
        isAvailable: true,
        sortOrder: (_brandProducts[brandId] ?? const []).length,
      ),
    );
  }

  @override
  Future<void> updateBrandProduct(
    String brandId,
    String productId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    final list = _brandProducts[brandId] ?? [];
    final i = list.indexWhere((p) => p.id == productId);
    if (i < 0) return;
    final old = list[i];

    // Patch on presence, as the server does: a key that is absent leaves the
    // field alone, and a key that is present changes it - including to null.
    list[i] = BrandProduct(
      id: old.id,
      brandId: old.brandId,
      brandCategoryId: changes.containsKey('brand_category_id')
          ? changes['brand_category_id'] as String?
          : old.brandCategoryId,
      name: changes['name'] as String? ?? old.name,
      description: changes.containsKey('description')
          ? changes['description'] as String?
          : old.description,
      priceCents: (changes['price_cents'] as num?)?.toInt() ?? old.priceCents,
      isAvailable: changes['is_available'] as bool? ?? old.isAvailable,
      sortOrder: (changes['sort_order'] as num?)?.toInt() ?? old.sortOrder,
      addonGroupIds: old.addonGroupIds,
    );
  }

  @override
  Future<void> updateBrandCategory(
    String brandId,
    String categoryId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    final name = changes['name'] as String?;
    if (name != null) await renameBrandCategory(brandId, categoryId, name);
  }

  // --- Brand option groups --------------------------------------------------
  //
  // Held in memory per brand, like the rest of the demo. Enough for the menu
  // editor to be driven offline; the live path is the one that matters.

  final Map<String, List<AddonGroup>> _brandGroups = {};

  @override
  Future<List<AddonGroup>> brandAddonGroups(String brandId) async {
    await _ensureLoaded();
    return List.of(_brandGroups[brandId] ?? const []);
  }

  @override
  Future<AddonGroup> brandAddonGroup(String brandId, String groupId) async {
    final groups = await brandAddonGroups(brandId);
    return groups.firstWhere((g) => g.id == groupId);
  }

  @override
  Future<AddonGroup> createBrandAddonGroup(
    String brandId,
    Map<String, dynamic> body,
  ) async {
    await _ensureLoaded();
    final group = AddonGroup(
      id: 'bg-${_brandMenuSeq++}',
      storeId: brandId,
      name: body['name'] as String? ?? '',
      minSelect: (body['min_select'] as num?)?.toInt() ?? 0,
      maxSelect: (body['max_select'] as num?)?.toInt() ?? 1,
      sortOrder: (_brandGroups[brandId] ?? const []).length,
      isActive: true,
      // Derived from minSelect exactly as the generated column is, so the demo
      // cannot show a group the server would call required and it would not.
      isRequired: ((body['min_select'] as num?)?.toInt() ?? 0) > 0,
      options: const [],
    );
    (_brandGroups[brandId] ??= []).add(group);
    return group;
  }

  @override
  Future<AddonGroup> updateBrandAddonGroup(
    String brandId,
    String groupId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    final list = _brandGroups[brandId] ?? [];
    final i = list.indexWhere((g) => g.id == groupId);
    if (i < 0) throw StateError('no such group');
    final old = list[i];
    list[i] = AddonGroup(
      id: old.id,
      storeId: old.storeId,
      name: changes['name'] as String? ?? old.name,
      minSelect: (changes['min_select'] as num?)?.toInt() ?? old.minSelect,
      maxSelect: (changes['max_select'] as num?)?.toInt() ?? old.maxSelect,
      isRequired:
          ((changes['min_select'] as num?)?.toInt() ?? old.minSelect) > 0,
      sortOrder: old.sortOrder,
      isActive: changes['is_active'] as bool? ?? old.isActive,
      options: old.options,
    );
    return list[i];
  }

  @override
  Future<void> deleteBrandAddonGroup(String brandId, String groupId) async {
    await _ensureLoaded();
    _brandGroups[brandId]?.removeWhere((g) => g.id == groupId);
  }

  @override
  Future<Addon> createBrandAddon(
    String brandId,
    String groupId,
    Map<String, dynamic> body,
  ) async {
    final group = await brandAddonGroup(brandId, groupId);
    final addon = Addon(
      id: 'ba-${_brandMenuSeq++}',
      addonGroupId: groupId,
      name: body['name'] as String? ?? '',
      priceDeltaCents: (body['price_delta_cents'] as num?)?.toInt() ?? 0,
      isDefault: body['is_default'] as bool? ?? false,
      isAvailable: true,
      maxQuantity: (body['max_quantity'] as num?)?.toInt() ?? 1,
      sortOrder: group.options.length,
    );
    _replaceBrandGroup(brandId, group, [...group.options, addon]);
    return addon;
  }

  @override
  Future<Addon> updateBrandAddon(
    String brandId,
    String addonId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    for (final group in _brandGroups[brandId] ?? const <AddonGroup>[]) {
      final i = group.options.indexWhere((a) => a.id == addonId);
      if (i < 0) continue;

      final old = group.options[i];
      final updated = Addon(
        id: old.id,
        addonGroupId: old.addonGroupId,
        name: changes['name'] as String? ?? old.name,
        priceDeltaCents:
            (changes['price_delta_cents'] as num?)?.toInt() ??
            old.priceDeltaCents,
        isDefault: changes['is_default'] as bool? ?? old.isDefault,
        isAvailable: changes['is_available'] as bool? ?? old.isAvailable,
        maxQuantity:
            (changes['max_quantity'] as num?)?.toInt() ?? old.maxQuantity,
        sortOrder: old.sortOrder,
      );
      final addons = [...group.options]..[i] = updated;
      _replaceBrandGroup(brandId, group, addons);
      return updated;
    }
    throw StateError('no such option');
  }

  @override
  Future<void> deleteBrandAddon(String brandId, String addonId) async {
    await _ensureLoaded();
    for (final group in _brandGroups[brandId] ?? const <AddonGroup>[]) {
      if (!group.options.any((a) => a.id == addonId)) continue;
      _replaceBrandGroup(brandId, group, [
        for (final a in group.options)
          if (a.id != addonId) a,
      ]);
      return;
    }
  }

  @override
  Future<void> setBrandProductAddonGroups(
    String brandId,
    String productId,
    List<String> groupIds,
  ) async {
    await _ensureLoaded();
    final list = _brandProducts[brandId] ?? [];
    final i = list.indexWhere((p) => p.id == productId);
    if (i < 0) return;
    final old = list[i];
    list[i] = BrandProduct(
      id: old.id,
      brandId: old.brandId,
      brandCategoryId: old.brandCategoryId,
      name: old.name,
      description: old.description,
      priceCents: old.priceCents,
      isAvailable: old.isAvailable,
      sortOrder: old.sortOrder,
      addonGroupIds: groupIds,
    );
  }

  /// Swaps one group's option list, keeping its position in the brand's list.
  void _replaceBrandGroup(
    String brandId,
    AddonGroup group,
    List<Addon> addons,
  ) {
    final list = _brandGroups[brandId] ?? [];
    final i = list.indexWhere((g) => g.id == group.id);
    if (i < 0) return;
    list[i] = AddonGroup(
      id: group.id,
      storeId: group.storeId,
      name: group.name,
      minSelect: group.minSelect,
      maxSelect: group.maxSelect,
      isRequired: group.isRequired,
      sortOrder: group.sortOrder,
      isActive: group.isActive,
      options: addons,
    );
  }

  @override
  Future<void> deleteBrandProduct(String brandId, String productId) async {
    await _ensureLoaded();
    _brandProducts[brandId]?.removeWhere((p) => p.id == productId);
  }

  @override
  Stream<OrderEvent> orderEvents(String orderId) async* {
    await _ensureLoaded();

    final order = _orders[orderId];
    if (order == null) return;

    yield OrderStatusEvent(
      orderId: order.id,
      orderNumber: order.orderNumber,
      status: order.status,
      at: order.createdAt,
    );

    // A driver walking towards the drop-off, so the map has something to draw
    // without a real phone reporting from a real road. Only while somebody is
    // actually carrying it, which is the same rule the live one follows.
    if (order.driverId != null &&
        order.status == OrderStatus.outForDelivery &&
        order.deliveryLatitude != null &&
        order.deliveryLongitude != null) {
      final toLat = order.deliveryLatitude!;
      final toLon = order.deliveryLongitude!;

      // Start a little under two kilometres out, on a diagonal.
      var lat = toLat - 0.012;
      var lon = toLon - 0.012;

      yield* Stream.periodic(const Duration(seconds: 4), (tick) {
        // Close a twelfth of the remaining gap each time, so it approaches
        // without ever quite arriving - a demo that reaches the door and stops
        // looks broken rather than finished.
        lat += (toLat - lat) / 12;
        lon += (toLon - lon) / 12;
        return DriverLocationEvent(
          orderId: order.id,
          driverId: order.driverId!,
          latitude: lat,
          longitude: lon,
          at: DateTime.now(),
        );
      });
    }

    yield* _feed.stream.where((e) => e.orderId == orderId);
  }

  /// Drops a new order into the queue every so often, so the live feed has
  /// something to show without someone having to place one.
  void _startTicker(String storeId) {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 45), (_) {
      final store = _stores[storeId];
      if (store == null) return;
      final number =
          'TT260830-${(200 + _random.nextInt(699)).toString().padLeft(5, '0')}';

      // **Real food, not an empty order.** The card that announces an arrival
      // asks "can the kitchen make this now", and a total cannot answer that —
      // so the invented order carries lines drawn from the store's own menu,
      // and its totals are the sum of them rather than a plausible-looking
      // number that disagrees with the items underneath.
      final menu = _menus[storeId];
      // Only food, and only from a real category. The uncategorised bucket is
      // where the till's service rows live — Cashback and Flash — and a
      // customer app order for "1 × Cashback, delivery" is not a thing that
      // happens.
      final catalogue = [
        for (final c in menu?.categories ?? const <MenuCategory>[])
          ...c.products,
      ];
      final lines = <Map<String, dynamic>>[];
      var subtotal = 0;
      var markup = 0;

      for (var i = 0; i < 1 + _random.nextInt(3) && catalogue.isNotEmpty; i++) {
        final product = catalogue[_random.nextInt(catalogue.length)];
        final quantity = 1 + _random.nextInt(2);
        final unit = product.displayPriceCents;
        subtotal += unit * quantity;
        markup += (unit - product.priceCents) * quantity;
        lines.add({
          'id': _id('oi'),
          'product_id': product.id,
          // Snapshots. The order keeps the name and price it was placed at,
          // whatever the catalogue does afterwards.
          'product_name': product.name,
          'quantity': quantity,
          'unit_price_cents': unit,
          'addons_total_cents': 0,
          'line_total_cents': unit * quantity,
          'markup_cents': (unit - product.priceCents) * quantity,
          'options': const [],
        });
      }

      final delivery = _random.nextBool() ? 3000 : 0;

      final order = Order.fromJson({
        'id': _id('o'),
        'order_number': number,
        'store_id': storeId,
        'store_name': store.name,
        'customer_name': _names[_random.nextInt(_names.length)],
        'customer_phone': '08${_random.nextInt(90000000) + 10000000}',
        'status': 'pending',
        'payment_status': 'unpaid',
        'payment_method': 'cash',
        'fulfilment_type': delivery > 0 ? 'delivery' : 'pickup',
        'channel': 'app',
        'delivery_address_line1': '11 Mphephu Drive',
        'delivery_city': 'Thohoyandou',
        'currency': store.currency,
        'subtotal_cents': subtotal,
        'delivery_fee_cents': delivery,
        'total_cents': subtotal + delivery,
        // Already inside the subtotal above. The store is owed the difference,
        // not the whole of it.
        'markup_cents': markup,
        'created_at': DateTime.now().toIso8601String(),
        'placed_at': DateTime.now().toIso8601String(),
        'items': lines,
      });
      _orders[order.id] = order;
      _feed.add(
        OrderStatusEvent(
          orderId: order.id,
          orderNumber: order.orderNumber,
          status: OrderStatus.pending,
          at: DateTime.now(),
        ),
      );
    });
  }

  static const _names = [
    'Mulalo Ramavhoya',
    'Rendani Mudau',
    'Azwindini Tshivhase',
    'Khodani Nemauluma',
    'Tshifhiwa Ravele',
  ];

  // --- Dispatch -----------------------------------------------------------

  @override
  Future<List<OrderAssignment>> offerOrder(String orderId) async {
    await _ensureLoaded();
    final target = await order(orderId);

    final available = _drivers.values
        .where((d) => d.status == DriverStatus.available)
        .take(3)
        .toList();

    // An empty list is a fact about the moment, not an error: nobody is on
    // shift, and the server's sweeper keeps trying.
    final made = <OrderAssignment>[];
    for (final driver in available) {
      final assignment = OrderAssignment(
        id: _id('a'),
        orderId: target.id,
        driverId: driver.id,
        driverName: driver.name,
        status: AssignmentStatus.offered,
        offeredAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(seconds: 60)),
      );
      _assignments[assignment.id] = assignment;
      _offerFeed.add(
        DriverOfferEvent(
          orderId: assignment.orderId,
          status: 'offered',
          at: DateTime.now(),
        ),
      );
      made.add(assignment);
    }
    return made;
  }

  @override
  Future<List<OrderAssignment>> orderAssignments(String orderId) async {
    await _ensureLoaded();
    return _assignments.values.where((a) => a.orderId == orderId).toList()
      ..sort((a, b) => b.offeredAt.compareTo(a.offeredAt));
  }

  @override
  Future<void> releaseOrder(String orderId) async {
    await _ensureLoaded();
    final current = await order(orderId);
    _orders[current.id] = _copyOrder(current, clearDriver: true);
    for (final a in _assignments.values.toList()) {
      if (a.orderId == orderId && a.status == AssignmentStatus.accepted) {
        _assignments[a.id] = OrderAssignment(
          id: a.id,
          orderId: a.orderId,
          driverId: a.driverId,
          driverName: a.driverName,
          status: AssignmentStatus.cancelled,
          offeredAt: a.offeredAt,
          respondedAt: DateTime.now(),
          expiresAt: a.expiresAt,
        );
      }
    }
  }

  // --- POS ----------------------------------------------------------------

  @override
  Future<Order> createPosOrder(PosOrderRequest request) async {
    await _ensureLoaded();

    // Idempotency, reproduced: a replayed request returns the order the first
    // attempt made rather than a second one. Without this the demo would never
    // exercise the path the sync queue depends on.
    for (final o in _orders.values) {
      if (o.id == 'pos-${request.clientOrderId}') return o;
    }

    // Read from the WIRE BODY, not from the request's typed fields.
    //
    // A replayed sale arrives as `PosOrderRequest.raw` — the JSON the queue
    // stored, with no CartLine objects behind it — so anything reading
    // `request.lines` would price a queued order as empty. Going through
    // toJson() is also closer to the truth: this is what the server receives,
    // and it carries product ids and quantities, never prices.
    final body = request.toJson();
    final store = _resolveStore(body['store_id'] as String? ?? '');
    final menu = _menus[store.id]!;

    var subtotal = 0;
    final items = <Map<String, dynamic>>[];

    for (final raw in (body['items'] as List? ?? const [])) {
      final item = raw as Map<String, dynamic>;
      final product = menu.productById(item['product_id'] as String? ?? '');
      if (product == null) {
        // Exactly what the server does with an item that is gone, sold out, or
        // from another store's menu: refuse the basket rather than quietly
        // drop a line somebody is standing there waiting for.
        throw ApiException(
          422,
          'order_rejected',
          'an item is no longer available',
          const {},
        );
      }

      final quantity = (item['quantity'] as num?)?.toInt() ?? 1;

      // Priced at price_cents, not display_price_cents: a POS sale is
      // zero-rated, and this is the server-side half of that decision.
      var addons = 0;
      final addonNames = <Map<String, dynamic>>[];
      for (final selection in (item['selections'] as List? ?? const [])) {
        final chosen = selection as Map<String, dynamic>;
        final addon = _findAddon(menu, chosen['addon_id'] as String? ?? '');
        if (addon == null) continue;
        final n = (chosen['quantity'] as num?)?.toInt() ?? 1;
        addons += addon.priceDeltaCents * n;
        addonNames.add({
          'addon_name': addon.name,
          'price_delta_cents': addon.priceDeltaCents,
          'quantity': n,
          'children': const [],
        });
      }

      final unit = product.priceCents + addons;
      final lineTotal = (unit < 0 ? 0 : unit) * quantity;
      subtotal += lineTotal;

      items.add({
        'id': _id('i'),
        'product_id': product.id,
        'product_name': product.name,
        'quantity': quantity,
        'unit_price_cents': product.priceCents,
        'addons_total_cents': addons,
        'line_total_cents': lineTotal,
        'markup_cents': 0,
        'notes': item['notes'],
        'addons': addonNames,
      });
    }

    // Custom charges, simulated the same way applyCustomCharges decides them
    // server-side: a matching trigger always applies, requested otherwise,
    // against the items subtotal above -- frozen in `subtotal` before this
    // runs, so a threshold trigger sees the food alone. Absent entirely on
    // a service sale (cashback/flash/airtime never send it — see
    // PosOrderRequest.toJson), so nothing here needs to check for one.
    final requestedIds = (body['custom_charge_ids'] as List? ?? const [])
        .cast<String>()
        .toSet();
    final paymentMethod = body['payment_method'] as String?;

    // Counter services beside the items (cash back, airtime), each at the
    // amount the till named — the one amount a till sends. Their fees are
    // the real server's to price; the demo leaves them out.
    for (final raw in [
      if (body['service'] != null) body['service'],
      ...(body['services'] as List? ?? const []),
    ]) {
      final service = raw as Map<String, dynamic>;
      final kind = service['kind'] as String? ?? '';
      final unit = (service['amount_cents'] as num?)?.toInt() ?? 0;
      final quantity = (service['quantity'] as num?)?.toInt() ?? 1;
      items.add({
        'id': _id('i'),
        'product_id': null,
        'product_name': switch (kind) {
          'cashback' => 'Cash withdrawal',
          'flash' => 'Flash voucher',
          _ => 'Airtime',
        },
        'quantity': quantity,
        'unit_price_cents': unit,
        'addons_total_cents': 0,
        'line_total_cents': unit * quantity,
        'markup_cents': 0,
        'service': kind,
        'addons': const [],
      });
      subtotal += unit * quantity;
    }

    for (final charge in _customCharges.values) {
      if (charge.storeId != store.id || !charge.enabled) continue;

      final matches = charge.triggerMatches(
        paymentMethod: paymentMethod,
        itemsSubtotalCents: subtotal,
        fulfilmentType: body['fulfilment_type'] as String?,
      );
      // The real server names each condition that matched; the demo only
      // needs "not manual" (OrderItem.isAutoCharge).
      final reason = matches
          ? 'auto'
          : (requestedIds.contains(charge.id) ? 'manual' : null);
      if (reason == null) continue;

      items.add({
        'id': _id('i'),
        'product_id': null,
        'product_name': charge.name,
        'quantity': 1,
        'unit_price_cents': charge.amountCents,
        'addons_total_cents': 0,
        'line_total_cents': charge.amountCents,
        'markup_cents': 0,
        'service': 'custom_charge',
        'custom_charge_id': charge.id,
        'custom_charge_reason': reason,
        'addons': const [],
      });
      subtotal += charge.amountCents;
    }

    final order = Order.fromJson({
      'id': 'pos-${request.clientOrderId}',
      'order_number':
          'POS${DateTime.now().millisecondsSinceEpoch.remainder(100000)}',
      'store_id': store.id,
      'store_name': store.name,
      'customer_name': body['customer_name'] ?? 'Counter',
      'customer_phone': body['customer_phone'],
      // Same rule as the server's initialStatus: a sale handed across the
      // counter is born finished, because there was never a moment when it was
      // waiting for anything. Anything else is born accepted, for a kitchen to
      // pick up.
      'status': body['handed_over'] == true ? 'delivered' : 'confirmed',
      'payment_status': 'unpaid',
      'payment_method': body['payment_method'] ?? 'cash',
      'fulfilment_type': body['fulfilment_type'] ?? 'pickup',
      'channel': 'pos',
      'currency': store.currency,
      'subtotal_cents': subtotal,
      'delivery_fee_cents': 0,
      'tax_cents': 0,
      'discount_cents': 0,
      'tip_cents': 0,
      'total_cents': subtotal,
      'markup_cents': 0,
      'notes': body['notes'],
      'placed_at':
          body['placed_offline_at'] ?? DateTime.now().toIso8601String(),
      'created_at': DateTime.now().toIso8601String(),
      'items': items,
    });

    _orders[order.id] = order;
    return order;
  }

  /// Finds an option anywhere in the menu, at any nesting depth.
  Addon? _findAddon(Menu menu, String addonId) {
    Addon? search(AddonGroup group) {
      for (final option in group.options) {
        if (option.id == addonId) return option;
        final child = option.childGroup;
        if (child != null) {
          final found = search(child);
          if (found != null) return found;
        }
      }
      return null;
    }

    for (final product in menu.allProducts) {
      for (final group in product.addonGroups) {
        final found = search(group);
        if (found != null) return found;
      }
    }
    return null;
  }

  @override
  Future<Order> recordPayment(String orderId, PaymentRequest request) async {
    await _ensureLoaded();
    final current = await order(orderId);
    final updated = _copyOrder(
      current,
      paymentStatus: request.paymentStatus,
      paymentMethod: request.paymentMethod,
    );
    _orders[updated.id] = updated;
    return updated;
  }

  // --- Card machines ----------------------------------------------------------

  final Map<String, PaymentTerminal> _terminals = {};

  @override
  Future<List<PaymentTerminal>> terminals(String storeId) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    return [
      for (final t in _terminals.values)
        if (t.storeId == store.id) t,
    ];
  }

  @override
  Future<PaymentTerminal> createTerminal(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    final id = _id('term');
    final terminal = PaymentTerminal(
      id: id,
      storeId: store.id,
      provider: TerminalProvider.parse(body['provider'] as String?),
      label: (body['label'] as String? ?? '').trim(),
      connection: TerminalConnection.parse(body['connection'] as String?),
      merchantId: body['merchant_id'] as String?,
      terminalId: body['terminal_id'] as String?,
      // The key itself is dropped on the floor, exactly as the server drops it
      // out of every read. All that survives is that one was given.
      hasSecret: (body['api_secret'] as String? ?? '').isNotEmpty,
      isActive: body['is_active'] as bool? ?? true,
    );
    _terminals[id] = terminal;
    return terminal;
  }

  @override
  Future<PaymentTerminal> updateTerminal(
    String terminalId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    final old = _terminals[terminalId];
    if (old == null) {
      throw ApiException(404, 'not_found', 'No such terminal.', const {});
    }

    final secret = changes['api_secret'] as String?;
    final updated = PaymentTerminal(
      id: old.id,
      storeId: old.storeId,
      provider: changes.containsKey('provider')
          ? TerminalProvider.parse(changes['provider'] as String?)
          : old.provider,
      label: (changes['label'] as String?)?.trim() ?? old.label,
      connection: changes.containsKey('connection')
          ? TerminalConnection.parse(changes['connection'] as String?)
          : old.connection,
      merchantId: changes.containsKey('merchant_id')
          ? changes['merchant_id'] as String?
          : old.merchantId,
      terminalId: changes.containsKey('terminal_id')
          ? changes['terminal_id'] as String?
          : old.terminalId,
      // Three-state, like the server: absent leaves it, empty clears it.
      hasSecret: secret == null ? old.hasSecret : secret.isNotEmpty,
      isActive: changes['is_active'] as bool? ?? old.isActive,
    );
    _terminals[terminalId] = updated;
    return updated;
  }

  @override
  Future<void> deleteTerminal(String terminalId) async {
    await _ensureLoaded();
    if (_terminals.remove(terminalId) == null) {
      throw ApiException(404, 'not_found', 'No such terminal.', const {});
    }
  }

  // --- Delivery presets --------------------------------------------------

  final Map<String, StoreDeliveryPreset> _deliveryPresets = {};

  @override
  Future<List<StoreDeliveryPreset>> deliveryPresets(String storeId) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    return [
      for (final p in _deliveryPresets.values)
        if (p.storeId == store.id) p,
    ];
  }

  @override
  Future<StoreDeliveryPreset> createDeliveryPreset(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    final id = _id('preset');
    final preset = StoreDeliveryPreset(
      id: id,
      storeId: store.id,
      placeName: (body['place_name'] as String? ?? '').trim(),
      feeCents: (body['fee_cents'] as num?)?.toInt() ?? 0,
    );
    _deliveryPresets[id] = preset;
    return preset;
  }

  @override
  Future<StoreDeliveryPreset> updateDeliveryPreset(
    String presetId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    final old = _deliveryPresets[presetId];
    if (old == null) {
      throw ApiException(
        404,
        'not_found',
        'No such delivery preset.',
        const {},
      );
    }

    final updated = StoreDeliveryPreset(
      id: old.id,
      storeId: old.storeId,
      placeName: (changes['place_name'] as String?)?.trim() ?? old.placeName,
      feeCents: (changes['fee_cents'] as num?)?.toInt() ?? old.feeCents,
    );
    _deliveryPresets[presetId] = updated;
    return updated;
  }

  @override
  Future<void> deleteDeliveryPreset(String presetId) async {
    await _ensureLoaded();
    if (_deliveryPresets.remove(presetId) == null) {
      throw ApiException(
        404,
        'not_found',
        'No such delivery preset.',
        const {},
      );
    }
  }

  // --- Custom charges ------------------------------------------------------

  final Map<String, CustomCharge> _customCharges = {};

  @override
  Future<List<CustomCharge>> customCharges(String storeId) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    return [
      for (final c in _customCharges.values)
        if (c.storeId == store.id) c,
    ];
  }

  @override
  Future<CustomCharge> createCustomCharge(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    final id = _id('charge');
    // As the server reads it back: the conditions, or an old build's one
    // trigger (CustomCharge.fromJson takes either).
    final charge = CustomCharge.fromJson({
      ...body,
      'id': id,
      'store_id': store.id,
      'name': (body['name'] as String? ?? '').trim(),
      'enabled': body['enabled'] as bool? ?? true,
    });
    _customCharges[id] = charge;
    return charge;
  }

  @override
  Future<CustomCharge> updateCustomCharge(
    String chargeId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    final old = _customCharges[chargeId];
    if (old == null) {
      throw ApiException(404, 'not_found', 'No such custom charge.', const {});
    }

    // Each field absent leaves it alone, as the real backend's optional.Field;
    // present (even null) replaces it. An old build's trigger_type replaces
    // every condition with its one, as the server's conditionsRequest.legacy.
    final current = <String, dynamic>{
      'id': old.id,
      'store_id': old.storeId,
      'name': old.name,
      'amount_cents': old.amountCents,
      'enabled': old.enabled,
      'per_cents': old.perCents,
      'min_fee_cents': old.minFeeCents,
      'max_fee_cents': old.maxFeeCents,
      'percent_bp': old.percentBp,
      'tiers': [
        for (final t in old.tiers)
          {'upper_bound_cents': t.upperBoundCents, 'fee_cents': t.feeCents},
      ],
      if (!changes.containsKey('trigger_type')) ...{
        'trigger_payment_methods': old.paymentMethods,
        'trigger_fulfilment_types': old.fulfilmentTypes,
        'trigger_service_kinds': old.serviceKinds,
        'trigger_below_cents': old.belowCents,
        'trigger_above_cents': old.aboveCents,
        'trigger_product_mode': old.productMode,
        'trigger_product_ids': old.productIds,
      },
    };
    final updated = CustomCharge.fromJson({
      ...current,
      ...changes,
      'id': old.id,
      'store_id': old.storeId,
      if (changes['name'] is String) 'name': (changes['name'] as String).trim(),
    });
    _customCharges[chargeId] = updated;
    return updated;
  }

  @override
  Future<void> deleteCustomCharge(String chargeId) async {
    await _ensureLoaded();
    if (_customCharges.remove(chargeId) == null) {
      throw ApiException(404, 'not_found', 'No such custom charge.', const {});
    }
  }

  // --- This device ----------------------------------------------------------
  //
  // All three are no-ops. There is no FCM project behind the demo and nothing
  // to report a position to; failing loudly would make every screen that calls
  // them unusable offline, which is what the demo backend exists to prevent.

  @override
  Future<void> registerDeviceToken(String token, String platform) async {}

  @override
  Future<void> deleteDeviceToken(String token) async {}

  @override
  Future<void> reportDriverLocation(double latitude, double longitude) async {}

  // --- Driver -------------------------------------------------------------

  @override
  Future<Driver> driverMe() async {
    await _ensureLoaded();
    final identity = Roles.fromJson(_manager!['roles'] as Map<String, dynamic>)
        .driver;
    if (identity == null) {
      throw ApiException(
        403,
        'forbidden',
        'This account is not registered as a driver.',
        const {},
      );
    }
    return _drivers[identity.id]!;
  }

  @override
  Future<List<OrderAssignment>> driverOffers() async {
    final me = await driverMe();
    final now = DateTime.now();
    return [
      for (final a in _assignments.values)
        if (a.driverId == me.id && a.isLive(now))
          OrderAssignment(
            id: a.id,
            orderId: a.orderId,
            driverId: a.driverId,
            driverName: a.driverName,
            status: a.status,
            offeredAt: a.offeredAt,
            respondedAt: a.respondedAt,
            expiresAt: a.expiresAt,
            // An offer with no pickup, address or total is not something
            // anyone can decide on, so the order rides along.
            order: _orders[a.orderId],
          ),
    ];
  }

  @override
  Future<Page<Order>> driverOrders({String? cursor, int limit = 20}) async {
    final me = await driverMe();
    final mine = _orders.values.where((o) => o.driverId == me.id).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return Page(mine.take(limit).toList(), null);
  }

  @override
  Future<Driver> applyAsDriver(DriverApplication application) async {
    // Demo data's account is already an approved driver, so this answers the
    // way the server does for one: there is nothing to apply for.
    throw ApiException(
      409,
      'already_a_driver',
      'This account is already an approved driver.',
      const {},
    );
  }

  @override
  Future<Driver> setOwnDriverStatus(DriverStatus status) async {
    final me = await driverMe();
    if (!status.isSelfSettable) {
      throw ApiException(
        422,
        'validation_failed',
        'A driver may only go offline or available.',
        const {'status': 'not settable by a driver'},
      );
    }
    final updated = Driver(
      id: me.id,
      userId: me.userId,
      name: me.name,
      phone: me.phone,
      vehicleType: me.vehicleType,
      vehicleRegistration: me.vehicleRegistration,
      status: status,
      latitude: me.latitude,
      longitude: me.longitude,
      locationUpdatedAt: me.locationUpdatedAt,
      rating: me.rating,
      ratingCount: me.ratingCount,
    );
    _drivers[me.id] = updated;
    return updated;
  }

  @override
  Future<OrderAssignment> acceptOffer(String assignmentId) async {
    await _ensureLoaded();
    final offer = _assignments[assignmentId];
    if (offer == null) {
      throw ApiException(404, 'not_found', 'No such offer.', const {});
    }
    if (offer.status != AssignmentStatus.offered) {
      throw ApiException(
        409,
        'already_assigned',
        'Somebody else took this one.',
        const {},
      );
    }
    final accepted = OrderAssignment(
      id: offer.id,
      orderId: offer.orderId,
      driverId: offer.driverId,
      driverName: offer.driverName,
      status: AssignmentStatus.accepted,
      offeredAt: offer.offeredAt,
      respondedAt: DateTime.now(),
      expiresAt: offer.expiresAt,
      order: _orders[offer.orderId],
    );
    _assignments[offer.id] = accepted;
    _offerFeed.add(
      DriverOfferEvent(
        orderId: offer.orderId,
        status: 'accepted',
        at: DateTime.now(),
      ),
    );

    final driver = _drivers[offer.driverId];
    final target = _orders[offer.orderId];
    if (target != null && driver != null) {
      _orders[target.id] = _copyOrder(target, driver: driver);
    }
    return accepted;
  }

  @override
  Future<OrderAssignment> declineOffer(String assignmentId) async {
    await _ensureLoaded();
    final offer = _assignments[assignmentId];
    if (offer == null) {
      throw ApiException(404, 'not_found', 'No such offer.', const {});
    }
    final declined = OrderAssignment(
      id: offer.id,
      orderId: offer.orderId,
      driverId: offer.driverId,
      driverName: offer.driverName,
      status: AssignmentStatus.declined,
      offeredAt: offer.offeredAt,
      respondedAt: DateTime.now(),
      expiresAt: offer.expiresAt,
    );
    _assignments[offer.id] = declined;
    _offerFeed.add(
      DriverOfferEvent(
        orderId: offer.orderId,
        status: 'declined',
        at: DateTime.now(),
      ),
    );
    return declined;
  }

  // --- Admin --------------------------------------------------------------

  @override
  Future<Page<Store>> adminStores({
    String? query,
    String? cursor,
    int limit = 20,
  }) async {
    await _ensureLoaded();
    final needle = (query ?? '').toLowerCase();
    final matches =
        _stores.values
            .where(
              (s) => needle.isEmpty || s.name.toLowerCase().contains(needle),
            )
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return Page(matches.take(limit).toList(), null);
  }

  @override
  Future<Store> adminCreateStore(Map<String, dynamic> body) async {
    await _ensureLoaded();
    final store = Store.fromJson({
      'id': _id('s'),
      'currency': 'ZAR',
      'status': 'active',
      'is_open': false,
      'markup_rate': 0.13,
      'markup_type': 'percentage',
      'delivery_fee_cents': 3000,
      'min_order_cents': 0,
      'prep_time_minutes': 0,
      'rating': 0,
      'rating_count': 0,
      ...body,
    });
    _stores[store.id] = store;
    _menus[store.id] = Menu(
      store: store,
      categories: const [],
      uncategorised: const [],
      fetchedAt: DateTime.now(),
    );
    return store;
  }

  @override
  Future<List<StoreStaff>> storeStaff(String storeId) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    return _staff[store.id] ??
        [
          const StoreStaff(
            userId: '9f000000-0000-4000-8000-000000000001',
            role: 'owner',
            displayName: 'Reggie',
            email: 'reggie@onln.co.za',
          ),
        ];
  }

  @override
  Future<StoreStaff> grantStaff(
    String storeId, {
    required String email,
    required String role,
    String? password,
    String? name,
  }) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    final existing = await storeStaff(store.id);
    final granted = StoreStaff(
      userId: _id('u'),
      role: role,
      email: email,
      displayName: email.split('@').first,
    );
    _staff[store.id] = [...existing, granted];
    return granted;
  }

  @override
  Future<void> revokeStaff(String storeId, String userId) async {
    await _ensureLoaded();
    final store = _resolveStore(storeId);
    final existing = await storeStaff(store.id);
    _staff[store.id] = existing
        .where((s) => s.userId != userId)
        .toList(growable: false);
  }

  @override
  Future<Page<Order>> adminOrders({
    OrderQuery query = const OrderQuery(),
    String? cursor,
    int limit = 20,
  }) async {
    await _ensureLoaded();
    final matches = _matching(query)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return Page([for (final o in matches.take(limit)) _withoutItems(o)], null);
  }

  @override
  Future<OrderStats> adminOrderStats(OrderQuery query) async {
    await _ensureLoaded();
    final matches = _matching(query);
    if (matches.isEmpty) return OrderStats.empty;

    var revenue = 0;
    var markup = 0;
    var delivery = 0;
    var tips = 0;
    final customers = <String>{};

    for (final o in matches) {
      revenue += o.totalCents;
      markup += o.markupCents;
      delivery += o.deliveryFeeCents;
      tips += o.tipCents;
      final id = o.customerId;
      if (id != null) customers.add(id);
    }

    return OrderStats(
      orders: matches.length,
      revenueCents: revenue,
      markupCents: markup,
      deliveryFeeCents: delivery,
      tipCents: tips,
      customers: customers.length,
      averageOrderCents: revenue ~/ matches.length,
      byStatus: _bucket(matches, (o) => (o.status.wire, o.status.label)),
      byFulfilment: _bucket(matches, (o) {
        final t = o.fulfilmentType;
        return (t, FulfilmentType.label(t));
      }),
      // 'not recorded' is a real and interesting bucket — it is the money
      // nobody has accounted for — so an unpaid order is counted, not dropped.
      byPayment: _bucket(matches, (o) {
        final m = o.paymentMethod ?? 'not recorded';
        return (m, m);
      }),
      byChannel: _bucket(matches, (o) => (o.channel.wire, o.channel.wire)),
      byStore: _bucket(
        matches,
        (o) => (o.storeId, o.storeName ?? 'Unknown store'),
      ),
      byDay: _bucket(matches, (o) {
        final at = o.createdAt.toLocal();
        final key =
            '${at.year.toString().padLeft(4, '0')}-'
            '${at.month.toString().padLeft(2, '0')}-'
            '${at.day.toString().padLeft(2, '0')}';
        return (key, key);
      })..sort((a, b) => a.key.compareTo(b.key)),
    );
  }

  List<Order> _matching(OrderQuery q) => [
    for (final o in _orders.values)
      if ((q.storeId == null || o.storeId == q.storeId) &&
          (q.status == null || o.status == q.status) &&
          (q.fulfilmentType == null || o.fulfilmentType == q.fulfilmentType) &&
          (q.paymentMethod == null ||
              (o.paymentMethod ?? 'not recorded') == q.paymentMethod) &&
          (q.paymentStatus == null || o.paymentStatus == q.paymentStatus) &&
          (q.channel == null || o.channel.wire == q.channel) &&
          (q.customer == null || _matchesCustomer(o, q.customer!)) &&
          (q.from == null || !o.createdAt.isBefore(q.from!)) &&
          (q.to == null || o.createdAt.isBefore(q.to!)))
        o,
  ];

  /// Name, email, or phone with the punctuation taken off both sides.
  bool _matchesCustomer(Order o, String needle) {
    final q = needle.toLowerCase();
    if (o.customerName.toLowerCase().contains(q)) return true;
    if ((o.customerEmail ?? '').toLowerCase().contains(q)) return true;

    final digits = RegExp(r'[^0-9]');
    final wanted = needle.replaceAll(digits, '');
    if (wanted.isEmpty) return false;
    return (o.customerPhone ?? '').replaceAll(digits, '').contains(wanted);
  }

  /// Groups orders by a (key, label) the caller derives, biggest first.
  List<StatBucket> _bucket(
    List<Order> orders,
    (String, String) Function(Order) by,
  ) {
    final counts = <String, int>{};
    final revenue = <String, int>{};
    final labels = <String, String>{};

    for (final o in orders) {
      final (key, label) = by(o);
      counts[key] = (counts[key] ?? 0) + 1;
      revenue[key] = (revenue[key] ?? 0) + o.totalCents;
      labels[key] = label;
    }

    return [
      for (final key in counts.keys)
        StatBucket(
          key: key,
          label: labels[key]!,
          orders: counts[key]!,
          revenueCents: revenue[key]!,
        ),
    ]..sort((a, b) => b.orders.compareTo(a.orders));
  }

  @override
  Future<Page<Driver>> adminDrivers({String? cursor, int limit = 50}) async {
    await _ensureLoaded();
    return Page(_drivers.values.take(limit).toList(), null);
  }

  @override
  Future<Driver> adminCreateDriver(Map<String, dynamic> body) async {
    await _ensureLoaded();
    final driver = Driver.fromJson({
      'id': _id('d'),
      'status': 'offline',
      'rating': 0,
      'rating_count': 0,
      ...body,
    });
    _drivers[driver.id] = driver;
    return driver;
  }

  @override
  Future<Driver> createDriverLogin(
    String driverId, {
    required String email,
    required String password,
  }) => adminUpdateDriver(driverId, {
    'user_id': 'demo-user-$driverId',
    'email': email,
  });

  @override
  Future<Driver> adminUpdateDriver(
    String driverId,
    Map<String, dynamic> changes,
  ) async {
    await _ensureLoaded();
    final current = _drivers[driverId];
    if (current == null) {
      throw ApiException(404, 'not_found', 'No such driver.', const {});
    }
    final updated = Driver.fromJson({
      'id': current.id,
      'user_id': current.userId,
      'email': current.email,
      'name': current.name,
      'phone': current.phone,
      'vehicle_type': current.vehicleType,
      'vehicle_registration': current.vehicleRegistration,
      'vehicle_make': current.vehicleMake,
      'vehicle_model': current.vehicleModel,
      'vehicle_color': current.vehicleColor,
      'status': current.status.wire,
      'approval': current.approval.wire,
      'review_note': current.reviewNote,
      'latitude': current.latitude,
      'longitude': current.longitude,
      'rating': current.rating,
      'rating_count': current.ratingCount,
      ...changes,
    });
    _drivers[driverId] = updated;
    return updated;
  }

  @override
  Future<Driver> adminReviewDriver(
    String driverId, {
    required bool approve,
    String? note,
  }) => adminUpdateDriver(driverId, {
    'approval': approve ? 'approved' : 'rejected',
    'review_note': ?note,
  });

  @override
  Future<Driver> updateDriverCredentials(
    String driverId, {
    String? email,
    String? password,
  }) => adminUpdateDriver(driverId, {'email': ?email});

  @override
  Stream<OrderEvent> driverEvents() async* {
    await _ensureLoaded();
    yield* _offerFeed.stream;
  }

  // --- Driver: rides --------------------------------------------------------
  //
  // Demo mode never offers a ride to the demo driver — the fixtures model a
  // single-vertical delivery fleet, and simulating a whole second dispatch
  // pipeline here for a screen that would then never actually show anything
  // is effort spent on a state nobody exercises. driverRideOffers staying
  // empty is what keeps the rest of these genuinely unreachable rather than
  // silently wrong.

  @override
  Future<Ride?> driverCurrentRide() async => null;

  @override
  Future<List<RideAssignment>> driverRideOffers() async => const [];

  @override
  Future<RideAssignment> acceptRideOffer(String assignmentId) async {
    throw ApiException(404, 'not_found', 'No such ride offer.', const {});
  }

  @override
  Future<RideAssignment> declineRideOffer(String assignmentId) async {
    throw ApiException(404, 'not_found', 'No such ride offer.', const {});
  }

  @override
  Future<Ride> setRideStatus(String rideId, RideStatus status) async {
    throw ApiException(404, 'not_found', 'No such ride.', const {});
  }

  // Unlike the ride stubs above, this one is genuinely reachable: the demo
  // does carry orders, and the driver's own map asks for a route to the
  // delivery address the same way it would against the real backend. There
  // is no routing engine here either, so this is a straight line between the
  // two points — the same shape the map itself falls back to when the real
  // Directions proxy comes back empty.
  @override
  Future<DriveRoute> route({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
  }) async {
    final meters = _straightLineMeters(originLat, originLng, destLat, destLng);
    final seconds = (meters / 8).round(); // ~30 km/h average
    return DriveRoute(
      points: [
        RoutePoint(lat: originLat, lng: originLng),
        RoutePoint(lat: destLat, lng: destLng),
      ],
      distanceMeters: meters.round(),
      durationSeconds: seconds,
      steps: [
        RouteStep(
          instruction: 'Head to destination',
          distanceMeters: meters.round(),
          durationSeconds: seconds,
          lat: destLat,
          lng: destLng,
        ),
      ],
    );
  }

  @override
  Stream<OrderStatusEvent> adminEvents() async* {
    await _ensureLoaded();
    yield* _feed.stream;
  }

  // --- Helpers ------------------------------------------------------------

  int _sequence = 0;

  String _id(String prefix) {
    _sequence++;
    return '$prefix${_sequence.toString().padLeft(8, '0')}'
        '-0000-4000-8000-${_random.nextInt(0xFFFFFF).toRadixString(16).padLeft(12, '0')}';
  }

  Order _withoutItems(Order o) => _copyOrder(o, items: const []);

  Order _copyOrder(
    Order o, {
    OrderStatus? status,
    String? reason,
    String? paymentStatus,
    String? paymentMethod,
    Driver? driver,
    bool clearDriver = false,
    List<OrderItem>? items,
    DateTime? editedAt,
    int? subtotalCents,
    int? totalCents,
  }) => Order(
    id: o.id,
    orderNumber: o.orderNumber,
    storeId: o.storeId,
    storeName: o.storeName,
    customerId: o.customerId,
    customerName: o.customerName,
    customerPhone: o.customerPhone,
    customerEmail: o.customerEmail,
    status: status ?? o.status,
    paymentStatus: paymentStatus ?? o.paymentStatus,
    paymentMethod: paymentMethod ?? o.paymentMethod,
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
    driverId: clearDriver ? null : (driver?.id ?? o.driverId),
    driverName: clearDriver ? null : (driver?.name ?? o.driverName),
    driverPhone: clearDriver ? null : (driver?.phone ?? o.driverPhone),
    assignedAt: clearDriver
        ? null
        : (driver != null ? DateTime.now() : o.assignedAt),
    pickedUpAt: o.pickedUpAt,
    currency: o.currency,
    subtotalCents: subtotalCents ?? o.subtotalCents,
    deliveryFeeCents: o.deliveryFeeCents,
    taxCents: o.taxCents,
    discountCents: o.discountCents,
    tipCents: o.tipCents,
    totalCents: totalCents ?? o.totalCents,
    markupCents: o.markupCents,
    notes: o.notes,
    placedAt: o.placedAt,
    confirmedAt: status == OrderStatus.confirmed
        ? DateTime.now()
        : o.confirmedAt,
    deliveredAt: status == OrderStatus.delivered
        ? DateTime.now()
        : o.deliveredAt,
    cancelledAt: status == OrderStatus.cancelled
        ? DateTime.now()
        : o.cancelledAt,
    cancellationReason: reason ?? o.cancellationReason,
    editedAt: editedAt ?? o.editedAt,
    items: items ?? o.items,
    createdAt: o.createdAt,
  );

  void dispose() {
    _ticker?.cancel();
    _feed.close();
    _offerFeed.close();
  }
}

extension on Product {
  /// Reattaches option groups after a round trip through JSON, which drops
  /// them — the write payloads never carry a product's groups.
  Product _withGroups(List<AddonGroup> groups) => Product(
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
    isAvailable: isAvailable,
    isAvailableOnline: isAvailableOnline,
    isFeatured: isFeatured,
    prepTimeMinutes: prepTimeMinutes,
    calories: calories,
    tags: tags,
    sortOrder: sortOrder,
    addonGroups: groups,
  );
}

/// The wire shape of a group, for merging a PATCH into it.
///
/// Written by hand rather than as a `toJson` on the model: the models are
/// read-side and gain nothing from a serialiser only the fixture backend uses.
Map<String, dynamic> _groupJson(AddonGroup g) => {
  'id': g.id,
  'store_id': g.storeId,
  'name': g.name,
  'description': g.description,
  'min_select': g.minSelect,
  'max_select': g.maxSelect,
  'is_required': g.minSelect > 0,
  'sort_order': g.sortOrder,
  'is_active': g.isActive,
  'options': [for (final o in g.options) _addonJson(o)],
};

Map<String, dynamic> _addonJson(Addon a) => {
  'id': a.id,
  'addon_group_id': a.addonGroupId,
  'name': a.name,
  'price_delta_cents': a.priceDeltaCents,
  'is_default': a.isDefault,
  'is_available': a.isAvailable,
  'max_quantity': a.maxQuantity,
  'sort_order': a.sortOrder,
  if (a.childGroupId != null) 'child_group_id': a.childGroupId,
  if (a.childGroup != null) 'child_group': _groupJson(a.childGroup!),
};
