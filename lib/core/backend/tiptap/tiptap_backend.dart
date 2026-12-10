import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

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
import '../auth_token.dart';
import '../backend.dart';
import '../page.dart';
import 'stream_extensions.dart';
import '../../../models/brand.dart';

/// The one adapter: TipTap's Go API, spoken over HTTP.
///
/// Every endpoint lives here so the base URL, the headers and the error
/// translation are in a single place. Screens see [Backend] and [ApiException]
/// and never learn that Dio exists.
///
/// Several routes below **do not exist on the deployed backend yet** — the
/// role resolution, the store event stream, the admin surface, POS orders and
/// payments. They are written against the contract in MANAGER_APP.md and land
/// with the Go work; until then a call to one returns 404 and the screen above
/// it says so. That is deliberate: an adapter that quietly faked them would
/// hide the thing most worth knowing.
class TipTapBackend implements Backend {
  TipTapBackend(this._dio, this._auth) {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          // An explicit header set by the caller wins over the ambient
          // session — see closeShift's authToken: a queued close is
          // authorised by whoever's shift it is, which may no longer be
          // whoever (or whether anyone) is signed in on this device by the
          // time it actually syncs.
          if (!options.headers.containsKey('Authorization')) {
            final token = await _auth.idToken();
            if (token != null) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          handler.next(options);
        },
      ),
    );
  }

  TipTapBackend.forBaseUrl(String baseUrl, AuthTokenProvider auth)
    : this(buildDio(baseUrl), auth);

  final Dio _dio;
  final AuthTokenProvider _auth;

  static Dio buildDio(String baseUrl) => Dio(
    BaseOptions(
      baseUrl: '$baseUrl/api/v1',
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      headers: {'Content-Type': 'application/json'},
      // Let non-2xx through so ApiException can classify it, rather than
      // having Dio throw before the envelope has been read.
      validateStatus: (_) => true,
    ),
  );

  // --- Health -------------------------------------------------------------

  @override
  Future<bool> health() async {
    try {
      // /health sits outside the /api/v1 prefix, so this goes out absolute.
      final root = _dio.options.baseUrl.replaceAll('/api/v1', '');
      final res = await _dio.get<dynamic>(
        '$root/health',
        // A generous budget for a COLD request: the backend is a hosted
        // container that can have scaled to zero, and this call also pays for
        // a TLS handshake on a mobile connection. Undershoot it and the app
        // reports an outage over a server that is merely waking up.
        options: Options(receiveTimeout: const Duration(seconds: 8)),
      );
      return res.statusCode == 200;
    } on DioException {
      return false;
    }
  }

  // --- Identity -----------------------------------------------------------

  @override
  Future<Roles> roles() async {
    final res = await _get('/me/roles');
    return Roles.fromJson(_map(res));
  }

  @override
  Future<void> deleteAccount() async {
    await _send('DELETE', '/me');
  }

  // --- Catalogue: read ----------------------------------------------------

  @override
  Future<Store> store(String storeIdOrSlug) async {
    final res = await _get('/stores/$storeIdOrSlug');
    return Store.fromJson(_map(res));
  }

  @override
  Future<Menu> menu(String storeIdOrSlug, {bool includeUnlisted = true}) async {
    final res = await _get(
      '/stores/$storeIdOrSlug/menu',
      query: {
        // Only sent when true. An extra query parameter on every catalogue read
        // would defeat any cache keyed on the URL, and the server's default is
        // the public menu.
        if (includeUnlisted) 'include_unlisted': 'true',
      },
    );
    return Menu.fromJson(_map(res)).withFetchedAt(DateTime.now());
  }

  @override
  Future<AddonGroup> addonGroup(String groupId) async {
    final res = await _get('/addon-groups/$groupId');
    final group = AddonGroup.fromJson(_map(res));
    if (group.options.isNotEmpty) return group;

    // The group endpoint does not always carry its options; the list route
    // always does.
    final addons = await _get('/addon-groups/$groupId/addons');
    return AddonGroup(
      id: group.id,
      storeId: group.storeId,
      name: group.name,
      description: group.description,
      minSelect: group.minSelect,
      maxSelect: group.maxSelect,
      isRequired: group.isRequired,
      sortOrder: group.sortOrder,
      isActive: group.isActive,
      options: Page.listFromJson(_map(addons), Addon.fromJson),
    );
  }

  @override
  Future<List<AddonGroup>> storeAddonGroups(String storeId) async {
    final res = await _get('/stores/$storeId/addon-groups');
    return Page.listFromJson(_map(res), AddonGroup.fromJson);
  }

  // --- Catalogue: write ---------------------------------------------------

  @override
  Future<AddonGroup> createAddonGroup(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    final res = await _send(
      'POST',
      '/stores/$storeId/addon-groups',
      body: body,
    );
    return AddonGroup.fromJson(_map(res));
  }

  @override
  Future<AddonGroup> updateAddonGroup(
    String groupId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send('PATCH', '/addon-groups/$groupId', body: changes);
    return AddonGroup.fromJson(_map(res));
  }

  @override
  Future<void> deleteAddonGroup(String groupId) =>
      _send('DELETE', '/addon-groups/$groupId');

  @override
  Future<Addon> createAddon(String groupId, Map<String, dynamic> body) async {
    final res = await _send(
      'POST',
      '/addon-groups/$groupId/addons',
      body: body,
    );
    return Addon.fromJson(_map(res));
  }

  @override
  Future<Addon> updateAddon(
    String addonId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send('PATCH', '/addons/$addonId', body: changes);
    return Addon.fromJson(_map(res));
  }

  @override
  Future<void> deleteAddon(String addonId) =>
      _send('DELETE', '/addons/$addonId');

  @override
  Future<void> setProductAddonGroups(String productId, List<String> groupIds) =>
      _send(
        'PUT',
        '/products/$productId/addon-groups',
        body: {'addon_group_ids': groupIds},
      );

  @override
  Future<Product> setProductAvailability(
    String productId,
    bool isAvailable,
  ) async {
    final res = await _send(
      'PATCH',
      '/products/$productId/availability',
      body: {'is_available': isAvailable},
    );
    return Product.fromJson(_map(res));
  }

  @override
  Future<Product> updateProduct(
    String productId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send('PATCH', '/products/$productId', body: changes);
    return Product.fromJson(_map(res));
  }

  @override
  Future<Product> createProduct(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    final res = await _send('POST', '/stores/$storeId/products', body: body);
    return Product.fromJson(_map(res));
  }

  @override
  Future<void> deleteProduct(String productId) =>
      _send('DELETE', '/products/$productId');

  @override
  Future<Category> createCategory(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    final res = await _send('POST', '/stores/$storeId/categories', body: body);
    return Category.fromJson(_map(res));
  }

  @override
  Future<Category> updateCategory(
    String categoryId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send('PATCH', '/categories/$categoryId', body: changes);
    return Category.fromJson(_map(res));
  }

  @override
  Future<void> deleteCategory(String categoryId) =>
      _send('DELETE', '/categories/$categoryId');

  @override
  Future<void> reorderCategories(String storeId, List<String> categoryIds) =>
      _send(
        'PUT',
        '/stores/$storeId/categories/reorder',
        body: {'category_ids': categoryIds},
      );

  @override
  Future<Store> updateStore(
    String storeId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send('PATCH', '/stores/$storeId', body: changes);
    return Store.fromJson(_map(res));
  }

  // --- Stock ---------------------------------------------------------------

  @override
  Future<List<Ingredient>> ingredients(String storeId) async {
    final res = await _get('/stores/$storeId/ingredients');
    return Page.listFromJson(_map(res), Ingredient.fromJson);
  }

  @override
  Future<Ingredient> createIngredient(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    final res = await _send('POST', '/stores/$storeId/ingredients', body: body);
    return Ingredient.fromJson(_map(res));
  }

  @override
  Future<Ingredient> updateIngredient(
    String ingredientId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send(
      'PATCH',
      '/ingredients/$ingredientId',
      body: changes,
    );
    return Ingredient.fromJson(_map(res));
  }

  @override
  Future<void> deleteIngredient(String ingredientId) =>
      _send('DELETE', '/ingredients/$ingredientId');

  @override
  Future<Ingredient> recordStock(
    String ingredientId, {
    Quantity? delta,
    Quantity? counted,
    StockReason reason = StockReason.adjustment,
    String? note,
  }) async {
    assert(
      (delta == null) != (counted == null),
      'send a delta or a count, not both and not neither',
    );

    final res = await _send(
      'POST',
      '/ingredients/$ingredientId/movements',
      body: {
        if (delta != null) 'delta': delta.wire,
        if (counted != null) 'counted': counted.wire,
        if (delta != null) 'reason': reason.wire,
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      },
    );
    return Ingredient.fromJson(_map(res));
  }

  @override
  Future<List<StockMovement>> stockMovements(String ingredientId) async {
    final res = await _get('/ingredients/$ingredientId/movements');
    return Page.listFromJson(_map(res), StockMovement.fromJson);
  }

  @override
  Future<List<RecipeItem>> recipe({String? productId, String? addonId}) async {
    assert(
      (productId == null) != (addonId == null),
      'a recipe belongs to a product or an addon, never both',
    );
    final path = productId != null
        ? '/products/$productId/recipe'
        : '/addons/$addonId/recipe';
    final res = await _get(path);
    return Page.listFromJson(_map(res), RecipeItem.fromJson);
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
    final res = await _send(
      'POST',
      '/recipe-items',
      body: {
        'ingredient_id': ingredientId,
        // Exactly one is sent. The server refuses a body carrying more or
        // fewer than one, so an omitted key is the message, not a missing
        // value.
        'product_id': ?productId,
        'addon_id': ?addonId,
        'service_kind': ?serviceKind,
        'service_variant': ?serviceVariant,
        'quantity': quantity.wire,
      },
    );
    return RecipeItem.fromJson(_map(res));
  }

  @override
  Future<void> unlinkRecipe(String recipeItemId) =>
      _send('DELETE', '/recipe-items/$recipeItemId');

  @override
  Future<List<BrandIngredient>> brandIngredients(String brandId) async {
    final res = await _get('/admin/brands/$brandId/ingredients');
    return Page.listFromJson(_map(res), BrandIngredient.fromJson);
  }

  @override
  Future<BrandIngredient> createBrandIngredient(
    String brandId,
    Map<String, dynamic> body,
  ) async {
    final res = await _send(
      'POST',
      '/admin/brands/$brandId/ingredients',
      body: body,
    );
    return BrandIngredient.fromJson(_map(res));
  }

  @override
  Future<BrandIngredient> updateBrandIngredient(
    String brandId,
    String ingredientId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send(
      'PATCH',
      '/admin/brands/$brandId/ingredients/$ingredientId',
      body: changes,
    );
    return BrandIngredient.fromJson(_map(res));
  }

  @override
  Future<void> deleteBrandIngredient(String brandId, String ingredientId) =>
      _send('DELETE', '/admin/brands/$brandId/ingredients/$ingredientId');

  @override
  Future<List<BrandRecipeItem>> brandRecipe(
    String brandId, {
    String? productId,
    String? addonId,
  }) async {
    assert(
      (productId == null) != (addonId == null),
      'a recipe belongs to a product or an addon, never both',
    );
    final path = productId != null
        ? '/admin/brands/$brandId/products/$productId/recipe'
        : '/admin/brands/$brandId/addons/$addonId/recipe';
    final res = await _get(path);
    return Page.listFromJson(_map(res), BrandRecipeItem.fromJson);
  }

  @override
  Future<BrandRecipeItem> linkBrandRecipe(
    String brandId, {
    required String ingredientId,
    String? productId,
    String? addonId,
    required Quantity quantity,
  }) async {
    final res = await _send(
      'POST',
      '/admin/brands/$brandId/recipe-items',
      body: {
        'ingredient_id': ingredientId,
        'product_id': ?productId,
        'addon_id': ?addonId,
        'quantity': quantity.wire,
      },
    );
    return BrandRecipeItem.fromJson(_map(res));
  }

  @override
  Future<void> unlinkBrandRecipe(String brandId, String recipeItemId) =>
      _send('DELETE', '/admin/brands/$brandId/recipe-items/$recipeItemId');

  @override
  Future<CurrentShift?> currentShift(String storeId) async {
    final res = await _get('/stores/$storeId/shifts/current');
    return CurrentShift.fromJson(_map(res));
  }

  @override
  Future<OpenedShift> openShift(
    String storeId, {
    required String accessCode,
    required int openingFloatCents,
    String? clientOpenId,
  }) async {
    final res = await _send(
      'POST',
      '/stores/$storeId/shifts',
      body: {
        'access_code': accessCode,
        'opening_float_cents': openingFloatCents,
        'client_open_id': ?clientOpenId,
      },
    );
    return OpenedShift.fromJson(_map(res));
  }

  @override
  Future<ShiftSummary> shiftSummary(String shiftId) async {
    final res = await _get('/shifts/$shiftId');
    return ShiftSummary.fromJson(_map(res));
  }

  @override
  Future<ShiftSummary> closeShift(
    String shiftId, {
    required int countedCashCents,
    String? notes,
    String? clientCloseId,
    String? authToken,
  }) async {
    final res = await _send(
      'POST',
      '/shifts/$shiftId/close',
      body: {
        'counted_cash_cents': countedCashCents,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
        'client_close_id': ?clientCloseId,
      },
      headers: authToken == null
          ? null
          : {'Authorization': 'Bearer $authToken'},
    );
    return ShiftSummary.fromJson(_map(res));
  }

  @override
  Future<List<Shift>> shifts(String storeId, {String? userId}) async {
    final res = await _get(
      '/stores/$storeId/shifts',
      query: {'user_id': ?userId},
    );
    return Page.listFromJson(_map(res), Shift.fromJson);
  }

  @override
  Future<Shift> forceCloseShift(String shiftId, {required String notes}) async {
    final res = await _send(
      'POST',
      '/admin/shifts/$shiftId/close',
      body: {'notes': notes},
    );
    return Shift.fromJson(_map(res));
  }

  @override
  Future<void> setAccessCode(String storeId, String userId, String code) async {
    await _send(
      'PUT',
      '/admin/stores/$storeId/staff/$userId/access-code',
      body: {'access_code': code},
    );
  }

  @override
  Future<DispatchAvailability> dispatchAvailability(String storeId) async {
    final res = await _send('GET', '/stores/$storeId/dispatch-availability');
    return DispatchAvailability.fromJson(_map(res));
  }

  @override
  Future<DispatchAvailability> myDispatchAvailability() async {
    final res = await _send('GET', '/me/dispatch-availability');
    return DispatchAvailability.fromJson(_map(res));
  }

  @override
  Future<Store> setStoreOpen(String storeId, bool isOpen) async {
    final res = await _send(
      'PATCH',
      '/stores/$storeId/status',
      body: {'is_open': isOpen},
    );
    return Store.fromJson(_map(res));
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
    final res = await _get(
      '/stores/$storeId/orders',
      query: {
        'status': ?status?.wire,
        // Only send it when true: `active_only=false` alongside an explicit
        // status is a contradiction the server has to resolve, and the caller
        // meant the status.
        if (activeOnly && status == null) 'active_only': true,
        'cursor': ?cursor,
        'limit': limit,
      },
    );
    return Page.fromJson(_map(res), Order.fromJson);
  }

  @override
  Future<Order> order(String orderIdOrNumber) async {
    final res = await _get('/orders/$orderIdOrNumber');
    return Order.fromJson(_map(res));
  }

  @override
  Future<Order> setOrderStatus(
    String orderId,
    OrderStatus status, {
    String? reason,
  }) async {
    final res = await _send(
      'PATCH',
      '/orders/$orderId/status',
      body: {'status': status.wire, 'reason': reason},
    );
    return Order.fromJson(_map(res));
  }

  @override
  Future<Order> forceOrderStatus(
    String orderId,
    OrderStatus status, {
    String? reason,
    required String authorizationCode,
  }) async {
    final res = await _send(
      'PATCH',
      '/orders/$orderId/force-status',
      body: {
        'status': status.wire,
        'reason': reason,
        'authorization_code': authorizationCode,
      },
    );
    return Order.fromJson(_map(res));
  }

  @override
  Future<Order> editOrderItems(
    String orderId,
    List<CartLine> lines, {
    required String authorizationCode,
  }) async {
    final res = await _send(
      'PATCH',
      '/orders/$orderId/items',
      body: {
        'items': [for (final l in lines) l.toOrderItemJson()],
        'authorization_code': authorizationCode,
      },
    );
    return Order.fromJson(_map(res));
  }

  @override
  Stream<OrderStatusEvent> storeEvents(String storeId) =>
      // Narrowed at the edge. The store feed carries nothing else today, and
      // every screen reading it is a list of orders with no map to put a
      // position on.
      _events('/stores/$storeId/events').whereType<OrderStatusEvent>();

  @override
  Stream<StockLevelEvent> stockEvents(String storeId) =>
      _stockEvents('/stores/$storeId/stock/events');

  @override
  Stream<MenuChangedEvent> menuEvents(String storeId) =>
      _menuEvents('/stores/$storeId/menu/events');

  @override
  Stream<OrderEvent> orderEvents(String orderId) =>
      _events('/orders/$orderId/events');

  @override
  Future<List<StaffPerson>> allStaff() async {
    final res = await _get('/admin/staff');
    return Page.listFromJson(_map(res), StaffPerson.fromJson);
  }

  // --- Brands -------------------------------------------------------------

  @override
  Future<List<Brand>> brands() async {
    final res = await _get('/admin/brands');
    return Page.listFromJson(_map(res), Brand.fromJson);
  }

  @override
  Future<Brand> createBrand({
    required String name,
    String? description,
    String? currency,
  }) async {
    final res = await _send(
      'POST',
      '/admin/brands',
      body: {
        'name': name,
        if (description != null && description.isNotEmpty)
          'description': description,
        if (currency != null && currency.isNotEmpty) 'currency': currency,
      },
    );
    return Brand.fromJson(_map(res));
  }

  @override
  Future<CopyReport> importBrandMenu(String brandId, String storeId) async {
    final res = await _send(
      'POST',
      '/admin/brands/$brandId/import',
      body: {'store_id': storeId},
    );
    return CopyReport.fromJson(_map(res));
  }

  @override
  Future<CopyReport> applyBrand(String brandId, String storeId) async {
    final res = await _send(
      'POST',
      '/admin/brands/$brandId/stores',
      body: {'store_id': storeId},
    );
    return CopyReport.fromJson(_map(res));
  }

  @override
  Future<BrandMenu> brandMenu(String brandId) async {
    final res = await _get('/admin/brands/$brandId/menu');
    return BrandMenu.fromJson(_map(res));
  }

  @override
  Future<void> createBrandCategory(String brandId, String name) =>
      _send('POST', '/admin/brands/$brandId/categories', body: {'name': name});

  @override
  Future<void> renameBrandCategory(
    String brandId,
    String categoryId,
    String name,
  ) => _send(
    'PATCH',
    '/admin/brands/$brandId/categories/$categoryId',
    body: {'name': name},
  );

  @override
  Future<void> deleteBrandCategory(String brandId, String categoryId) =>
      _send('DELETE', '/admin/brands/$brandId/categories/$categoryId');

  @override
  Future<void> createBrandProduct(
    String brandId, {
    required String name,
    required int priceCents,
    String? categoryId,
  }) => _send(
    'POST',
    '/admin/brands/$brandId/products',
    body: {
      'name': name,
      'price_cents': priceCents,
      'brand_category_id': ?categoryId,
    },
  );

  @override
  Future<void> updateBrandProduct(
    String brandId,
    String productId,
    Map<String, dynamic> changes,
  ) =>
      // Passed through as sent. The server patches on presence, so a caller
      // that includes a field is asking for it to change - including to null.
      _send(
        'PATCH',
        '/admin/brands/$brandId/products/$productId',
        body: changes,
      );

  @override
  Future<void> deleteBrandProduct(String brandId, String productId) =>
      _send('DELETE', '/admin/brands/$brandId/products/$productId');

  @override
  Future<void> updateBrandCategory(
    String brandId,
    String categoryId,
    Map<String, dynamic> changes,
  ) => _send(
    'PATCH',
    '/admin/brands/$brandId/categories/$categoryId',
    body: changes,
  );

  /// Groups plus their options, assembled here.
  ///
  /// The brand menu carries the groups and a separate call carries each group's
  /// options; the editor wants them together, exactly as the store-side
  /// endpoint returns them. Doing it here keeps that difference out of the
  /// screen, which should not know which kind of menu it has open.
  ///
  /// The menu is fetched ONCE and the options per group. Calling the
  /// single-group method in a loop would re-read the whole menu per row, which
  /// on a brand of thirty groups is thirty copies of the same document.
  @override
  Future<List<AddonGroup>> brandAddonGroups(String brandId) async {
    final res = await _get('/admin/brands/$brandId/menu');
    final raw = (_map(res)['addon_groups'] as List? ?? const [])
        .cast<Map<String, dynamic>>();

    return Future.wait([
      for (final group in raw) _groupWithAddons(brandId, group),
    ]);
  }

  @override
  Future<AddonGroup> brandAddonGroup(String brandId, String groupId) async {
    final res = await _get('/admin/brands/$brandId/menu');
    final raw = (_map(res)['addon_groups'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .firstWhere(
          (g) => g['id'] == groupId,
          orElse: () => <String, dynamic>{'id': groupId},
        );

    return _groupWithAddons(brandId, raw);
  }

  /// One group's own fields plus its options, merged as JSON.
  ///
  /// Merged before parsing rather than after: AddonGroup.fromJson already knows
  /// how to read a group with its options nested, and going through it means
  /// the brand path and the store path produce a group the same way.
  Future<AddonGroup> _groupWithAddons(
    String brandId,
    Map<String, dynamic> group,
  ) async {
    final id = group['id'] as String? ?? '';
    final res = await _get('/admin/brands/$brandId/groups/$id/addons');
    final addons = (_map(res)['data'] as List? ?? const [])
        .cast<Map<String, dynamic>>();

    return AddonGroup.fromJson({...group, 'addons': addons});
  }

  @override
  Future<AddonGroup> createBrandAddonGroup(
    String brandId,
    Map<String, dynamic> body,
  ) async {
    final res = await _send(
      'POST',
      '/admin/brands/$brandId/groups',
      body: body,
    );
    return AddonGroup.fromJson(_map(res));
  }

  @override
  Future<AddonGroup> updateBrandAddonGroup(
    String brandId,
    String groupId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send(
      'PATCH',
      '/admin/brands/$brandId/groups/$groupId',
      body: changes,
    );
    return AddonGroup.fromJson(_map(res));
  }

  @override
  Future<void> deleteBrandAddonGroup(String brandId, String groupId) =>
      _send('DELETE', '/admin/brands/$brandId/groups/$groupId');

  @override
  Future<Addon> createBrandAddon(
    String brandId,
    String groupId,
    Map<String, dynamic> body,
  ) async {
    final res = await _send(
      'POST',
      '/admin/brands/$brandId/groups/$groupId/addons',
      body: body,
    );
    return Addon.fromJson(_map(res));
  }

  @override
  Future<Addon> updateBrandAddon(
    String brandId,
    String addonId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send(
      'PATCH',
      '/admin/brands/$brandId/addons/$addonId',
      body: changes,
    );
    return Addon.fromJson(_map(res));
  }

  @override
  Future<void> deleteBrandAddon(String brandId, String addonId) =>
      _send('DELETE', '/admin/brands/$brandId/addons/$addonId');

  @override
  Future<void> setBrandProductAddonGroups(
    String brandId,
    String productId,
    List<String> groupIds,
  ) => _send(
    'PUT',
    '/admin/brands/$brandId/products/$productId/groups',
    body: {'ids': groupIds},
  );

  // --- Dispatch -----------------------------------------------------------

  @override
  Future<List<OrderAssignment>> offerOrder(String orderId) async {
    final res = await _send('POST', '/orders/$orderId/offer');
    return Page.listFromJson(_map(res), OrderAssignment.fromJson);
  }

  @override
  Future<List<OrderAssignment>> orderAssignments(String orderId) async {
    final res = await _get('/orders/$orderId/assignments');
    return Page.listFromJson(_map(res), OrderAssignment.fromJson);
  }

  @override
  Future<void> releaseOrder(String orderId) =>
      _send('DELETE', '/orders/$orderId/assignment');

  // --- POS ----------------------------------------------------------------

  @override
  Future<Order> createPosOrder(PosOrderRequest request) async {
    final res = await _send('POST', '/orders', body: request.toJson());
    return Order.fromJson(_map(res));
  }

  @override
  Future<Order> recordPayment(String orderId, PaymentRequest request) async {
    final res = await _send(
      'POST',
      '/orders/$orderId/payment',
      body: request.toJson(),
    );
    return Order.fromJson(_map(res));
  }

  // --- Card machines ----------------------------------------------------------

  @override
  Future<List<PaymentTerminal>> terminals(String storeId) async {
    final res = await _get('/stores/$storeId/terminals');
    return Page.listFromJson(_map(res), PaymentTerminal.fromJson);
  }

  @override
  Future<PaymentTerminal> createTerminal(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    final res = await _send('POST', '/stores/$storeId/terminals', body: body);
    return PaymentTerminal.fromJson(_map(res));
  }

  @override
  Future<PaymentTerminal> updateTerminal(
    String terminalId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send('PATCH', '/terminals/$terminalId', body: changes);
    return PaymentTerminal.fromJson(_map(res));
  }

  @override
  Future<void> deleteTerminal(String terminalId) =>
      _send('DELETE', '/terminals/$terminalId');

  // --- Delivery presets --------------------------------------------------

  @override
  Future<List<StoreDeliveryPreset>> deliveryPresets(String storeId) async {
    final res = await _get('/stores/$storeId/delivery-presets');
    return Page.listFromJson(_map(res), StoreDeliveryPreset.fromJson);
  }

  @override
  Future<StoreDeliveryPreset> createDeliveryPreset(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    final res = await _send(
      'POST',
      '/stores/$storeId/delivery-presets',
      body: body,
    );
    return StoreDeliveryPreset.fromJson(_map(res));
  }

  @override
  Future<StoreDeliveryPreset> updateDeliveryPreset(
    String presetId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send(
      'PATCH',
      '/delivery-presets/$presetId',
      body: changes,
    );
    return StoreDeliveryPreset.fromJson(_map(res));
  }

  @override
  Future<void> deleteDeliveryPreset(String presetId) =>
      _send('DELETE', '/delivery-presets/$presetId');

  // --- Custom charges ------------------------------------------------------

  @override
  Future<List<CustomCharge>> customCharges(String storeId) async {
    final res = await _get('/stores/$storeId/custom-charges');
    return Page.listFromJson(_map(res), CustomCharge.fromJson);
  }

  @override
  Future<CustomCharge> createCustomCharge(
    String storeId,
    Map<String, dynamic> body,
  ) async {
    final res = await _send(
      'POST',
      '/stores/$storeId/custom-charges',
      body: body,
    );
    return CustomCharge.fromJson(_map(res));
  }

  @override
  Future<CustomCharge> updateCustomCharge(
    String chargeId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send(
      'PATCH',
      '/custom-charges/$chargeId',
      body: changes,
    );
    return CustomCharge.fromJson(_map(res));
  }

  @override
  Future<void> deleteCustomCharge(String chargeId) =>
      _send('DELETE', '/custom-charges/$chargeId');

  // --- This device ----------------------------------------------------------

  @override
  Future<void> registerDeviceToken(String token, String platform) => _send(
    'POST',
    '/me/device-tokens',
    body: {'token': token, 'platform': platform},
  );

  @override
  Future<void> deleteDeviceToken(String token) =>
      _send('DELETE', '/me/device-tokens', body: {'token': token});

  @override
  Future<void> reportDriverLocation(double latitude, double longitude) => _send(
    'PATCH',
    '/drivers/me/location',
    body: {'latitude': latitude, 'longitude': longitude},
  );

  // --- Driver -------------------------------------------------------------

  @override
  Future<Driver> driverMe() async {
    final res = await _get('/drivers/me');
    return Driver.fromJson(_map(res));
  }

  @override
  Future<Driver> applyAsDriver(DriverApplication application) async {
    final res = await _send('POST', '/drivers/me', body: application.toJson());
    return Driver.fromJson(_map(res));
  }

  @override
  Future<List<OrderAssignment>> driverOffers() async {
    final res = await _get('/drivers/me/offers');
    return Page.listFromJson(_map(res), OrderAssignment.fromJson);
  }

  @override
  Future<Page<Order>> driverOrders({String? cursor, int limit = 20}) async {
    final res = await _get(
      '/drivers/me/orders',
      query: {'cursor': ?cursor, 'limit': limit},
    );
    return Page.fromJson(_map(res), Order.fromJson);
  }

  @override
  Future<Driver> setOwnDriverStatus(DriverStatus status) async {
    final res = await _send(
      'PATCH',
      '/drivers/me/status',
      body: {'status': status.wire},
    );
    return Driver.fromJson(_map(res));
  }

  @override
  Future<OrderAssignment> acceptOffer(String assignmentId) async {
    final res = await _send('POST', '/assignments/$assignmentId/accept');
    return OrderAssignment.fromJson(_map(res));
  }

  @override
  Future<OrderAssignment> declineOffer(String assignmentId) async {
    final res = await _send('POST', '/assignments/$assignmentId/decline');
    return OrderAssignment.fromJson(_map(res));
  }

  // --- Driver: rides --------------------------------------------------------

  @override
  Future<Ride?> driverCurrentRide() async {
    try {
      final res = await _get('/drivers/me/ride');
      return Ride.fromJson(_map(res));
    } on ApiException catch (e) {
      // No ride in hand is the ordinary case, not a failure — see
      // CurrentForDriver on the backend.
      if (e.isNotFound) return null;
      rethrow;
    }
  }

  @override
  Future<List<RideAssignment>> driverRideOffers() async {
    final res = await _get('/drivers/me/ride-offers');
    return Page.listFromJson(_map(res), RideAssignment.fromJson);
  }

  @override
  Future<RideAssignment> acceptRideOffer(String assignmentId) async {
    final res = await _send('POST', '/ride-assignments/$assignmentId/accept');
    return RideAssignment.fromJson(_map(res));
  }

  @override
  Future<RideAssignment> declineRideOffer(String assignmentId) async {
    final res = await _send('POST', '/ride-assignments/$assignmentId/decline');
    return RideAssignment.fromJson(_map(res));
  }

  @override
  Future<Ride> setRideStatus(String rideId, RideStatus status) async {
    final res = await _send(
      'PATCH',
      '/rides/$rideId/status',
      body: {'status': status.wire},
    );
    return Ride.fromJson(_map(res));
  }

  @override
  Future<DriveRoute> route({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
  }) async {
    final res = await _get(
      '/directions/route',
      query: {
        'origin_latitude': originLat,
        'origin_longitude': originLng,
        'destination_latitude': destLat,
        'destination_longitude': destLng,
      },
    );
    return DriveRoute.fromJson(_map(res));
  }

  // --- Admin --------------------------------------------------------------

  @override
  Future<Page<Store>> adminStores({
    String? query,
    String? cursor,
    int limit = 20,
  }) async {
    final res = await _get(
      '/admin/stores',
      query: {
        if (query != null && query.isNotEmpty) 'q': query,
        'cursor': ?cursor,
        'limit': limit,
      },
    );
    return Page.fromJson(_map(res), Store.fromJson);
  }

  @override
  Future<Page<Store>> setupStores({String? query, int limit = 50}) async {
    final res = await _get(
      '/manager/stores',
      query: {
        if (query != null && query.isNotEmpty) 'q': query,
        'limit': limit,
      },
    );
    return Page.fromJson(_map(res), Store.fromJson);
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
    final res = await _send(
      'POST',
      '/stores/$storeId/staff-session',
      body: {'access_code': accessCode},
    );
    return StaffSession.fromJson(_map(res));
  }

  @override
  Future<void> kitchenHeartbeat(String storeId) =>
      _send('POST', '/stores/$storeId/kitchen-presence');

  @override
  Future<bool> kitchenPresence(String storeId) async {
    final res = await _send('GET', '/stores/$storeId/kitchen-presence');
    return (_map(res)['active'] as bool?) ?? false;
  }

  @override
  Future<Store> adminCreateStore(Map<String, dynamic> body) async {
    final res = await _send('POST', '/admin/stores', body: body);
    return Store.fromJson(_map(res));
  }

  @override
  Future<List<StoreStaff>> storeStaff(String storeId) async {
    final res = await _get('/admin/stores/$storeId/staff');
    return Page.listFromJson(_map(res), StoreStaff.fromJson);
  }

  @override
  Future<StoreStaff> grantStaff(
    String storeId, {
    required String email,
    required String role,
    String? password,
    String? name,
  }) async {
    final res = await _send(
      'POST',
      '/admin/stores/$storeId/staff',
      body: {
        'email': email,
        'role': role,
        // Sent only when creating: the server ignores a password for an
        // address that already has an account, and omitting the keys keeps
        // that intent visible on the wire.
        if (password != null && password.isNotEmpty) 'password': password,
        if (name != null && name.isNotEmpty) 'name': name,
      },
    );
    return StoreStaff.fromJson(_map(res));
  }

  @override
  Future<void> revokeStaff(String storeId, String userId) => _send(
    'DELETE',
    '/admin/stores/$storeId/staff',
    body: {'user_id': userId},
  );

  @override
  Future<Page<Order>> adminOrders({
    OrderQuery query = const OrderQuery(),
    String? cursor,
    int limit = 20,
  }) async {
    final res = await _get(
      '/admin/orders',
      query: {...query.toQuery(), 'cursor': ?cursor, 'limit': limit},
    );
    return Page.fromJson(_map(res), Order.fromJson);
  }

  @override
  Future<OrderStats> adminOrderStats(OrderQuery query) async {
    final res = await _get('/admin/orders/stats', query: query.toQuery());
    return OrderStats.fromJson(_map(res));
  }

  @override
  Future<Page<Driver>> adminDrivers({String? cursor, int limit = 50}) async {
    final res = await _get(
      '/admin/drivers',
      query: {'cursor': ?cursor, 'limit': limit},
    );
    return Page.fromJson(_map(res), Driver.fromJson);
  }

  @override
  Future<Driver> adminCreateDriver(Map<String, dynamic> body) async {
    final res = await _send('POST', '/admin/drivers', body: body);
    return Driver.fromJson(_map(res));
  }

  @override
  Future<Driver> adminReviewDriver(
    String driverId, {
    required bool approve,
    String? note,
  }) async {
    final res = await _send(
      'POST',
      '/admin/drivers/$driverId/review',
      body: {
        'decision': approve ? 'approve' : 'reject',
        if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      },
    );
    return Driver.fromJson(_map(res));
  }

  @override
  Future<Driver> createDriverLogin(
    String driverId, {
    required String email,
    required String password,
  }) async {
    final res = await _send(
      'POST',
      '/admin/drivers/$driverId/login',
      body: {'email': email, 'password': password},
    );
    return Driver.fromJson(_map(res));
  }

  @override
  Future<Driver> adminUpdateDriver(
    String driverId,
    Map<String, dynamic> changes,
  ) async {
    final res = await _send('PATCH', '/admin/drivers/$driverId', body: changes);
    return Driver.fromJson(_map(res));
  }

  @override
  Future<Driver> updateDriverCredentials(
    String driverId, {
    String? email,
    String? password,
  }) async {
    final res = await _send(
      'PATCH',
      '/admin/drivers/$driverId/credentials',
      body: {'email': ?email, 'password': ?password},
    );
    return Driver.fromJson(_map(res));
  }

  @override
  Stream<OrderEvent> driverEvents() => _events('/drivers/me/events').where(
    (e) => e is DriverOfferEvent || e is RideOfferEvent || e is RideStatusEvent,
  );

  @override
  Stream<OrderStatusEvent> adminEvents() =>
      _events('/admin/events').whereType<OrderStatusEvent>();

  // --- Server-sent events -------------------------------------------------

  /// One SSE connection, parsed into status frames.
  ///
  /// Behaviour this accounts for, all of it already true of the customer app's
  /// order stream:
  ///  - the current state arrives immediately on connect, so a queue opened
  ///    mid-service renders without waiting for something to change;
  ///  - a `: ping` comment frame keeps the connection alive and is ignored;
  ///  - a clean close surfaces as the stream simply ending, never as an error.
  ///    Reconnection is the caller's, because only the caller knows whether the
  ///    screen is still on screen.
  /// The stock feed, which is a different shape from the order streams.
  ///
  /// Kept separate rather than folded into [_events] and its sealed OrderEvent
  /// union: an ingredient count is not an order event, and widening that union
  /// would make every till screen's exhaustive switch handle a frame it has no
  /// use for. The SSE parsing is the same handful of lines either way.
  Stream<StockLevelEvent> _stockEvents(String path) async* {
    final res = await _dio.get<ResponseBody>(
      path,
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Accept': 'text/event-stream'},
        receiveTimeout: Duration.zero,
      ),
    );

    if (res.statusCode != 200) {
      throw ApiException(
        res.statusCode ?? 0,
        'stream_failed',
        'Could not open the stock feed.',
        const {},
      );
    }

    final lines = res.data!.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter());

    String? eventName;
    final data = StringBuffer();

    await for (final line in lines) {
      if (line.startsWith(':')) continue; // keep-alive comment

      if (line.isEmpty) {
        if (data.isNotEmpty && eventName == 'stock') {
          final decoded = jsonDecode(data.toString());
          if (decoded is Map<String, dynamic>) {
            yield StockLevelEvent.fromJson(decoded);
          }
        }
        eventName = null;
        data.clear();
        continue;
      }

      if (line.startsWith('event:')) {
        eventName = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        data.write(line.substring(5).trim());
      }
    }
  }

  /// The menu feed: nudges, not data — see [Backend.menuEvents].
  ///
  /// Kept separate for the same reason [_stockEvents] is: the SSE parsing is
  /// the same handful of lines either way, and folding a bare "look again"
  /// into [_events]'s OrderEvent union would make every order screen's
  /// exhaustive switch handle a frame about a completely different resource.
  Stream<MenuChangedEvent> _menuEvents(String path) async* {
    final res = await _dio.get<ResponseBody>(
      path,
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Accept': 'text/event-stream'},
        receiveTimeout: Duration.zero,
      ),
    );

    if (res.statusCode != 200) {
      throw ApiException(
        res.statusCode ?? 0,
        'stream_failed',
        'Could not open the menu feed.',
        const {},
      );
    }

    final lines = res.data!.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter());

    String? eventName;
    final data = StringBuffer();

    await for (final line in lines) {
      if (line.startsWith(':')) continue; // keep-alive comment

      if (line.isEmpty) {
        if (data.isNotEmpty && eventName == 'menu') {
          final decoded = jsonDecode(data.toString());
          if (decoded is Map<String, dynamic>) {
            yield MenuChangedEvent.fromJson(decoded);
          }
        }
        eventName = null;
        data.clear();
        continue;
      }

      if (line.startsWith('event:')) {
        eventName = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        data.write(line.substring(5).trim());
      }
    }
  }

  Stream<OrderEvent> _events(String path) async* {
    final res = await _dio.get<ResponseBody>(
      path,
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Accept': 'text/event-stream'},
        // A long-lived stream never "times out"; silence is the normal state
        // of a kitchen between orders.
        receiveTimeout: Duration.zero,
      ),
    );

    if (res.statusCode != 200) {
      throw ApiException(
        res.statusCode ?? 0,
        'stream_failed',
        'Could not open the live feed.',
        const {},
      );
    }

    final lines = res.data!.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter());

    String? eventName;
    final data = StringBuffer();

    await for (final line in lines) {
      if (line.startsWith(':')) continue; // keep-alive comment

      if (line.isEmpty) {
        // A blank line dispatches the accumulated frame.
        if (data.isNotEmpty) {
          final decoded = jsonDecode(data.toString());
          if (decoded is Map<String, dynamic>) {
            // No event: name means a status frame - what the server sent
            // before names existed, and what SSE defaults to. An unknown name
            // is skipped rather than guessed at, so a server that starts
            // sending a third kind does not break a client that has not
            // learnt it.
            final event = switch (eventName) {
              null || 'status' => OrderStatusEvent.fromJson(decoded),
              'driver_location' => DriverLocationEvent.fromJson(decoded),
              'offer' => DriverOfferEvent.fromJson(decoded),
              'ride_offer' => RideOfferEvent.fromJson(decoded),
              'ride_status' => RideStatusEvent.fromJson(decoded),
              _ => null,
            };
            if (event != null) yield event;
          }
        }
        eventName = null;
        data.clear();
        continue;
      }

      if (line.startsWith('event:')) {
        eventName = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        data.write(line.substring(5).trim());
      }
    }
  }

  // --- Plumbing -----------------------------------------------------------

  Future<Response<dynamic>> _get(String path, {Map<String, dynamic>? query}) =>
      _send('GET', path, query: query);

  Future<Response<dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
    Map<String, dynamic>? headers,
  }) async {
    final Response<dynamic> res;
    try {
      res = await _dio.request<dynamic>(
        path,
        data: body,
        queryParameters: query,
        options: Options(method: method, headers: headers),
      );
    } on DioException catch (e) {
      // No response at all: DNS, a refused connection, a timeout.
      if (e.response == null) throw ApiException.offline(e);
      throw ApiException.fromResponse(e.response!);
    }

    final code = res.statusCode ?? 0;
    if (code < 200 || code >= 300) throw ApiException.fromResponse(res);
    return res;
  }

  Map<String, dynamic> _map(Response<dynamic> res) {
    final data = res.data;
    if (data is Map<String, dynamic>) return data;
    if (data is String && data.isNotEmpty) {
      final decoded = jsonDecode(data);
      if (decoded is Map<String, dynamic>) return decoded;
    }
    return const {};
  }
}
