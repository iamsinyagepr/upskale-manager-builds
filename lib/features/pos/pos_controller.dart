import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../core/backend/backend.dart';
import '../../core/pricing.dart';
import '../../core/providers.dart';
import '../../models/cart.dart';
import '../../models/catalogue.dart';
import '../../models/order.dart';

const _uuid = Uuid();

class PosState {
  const PosState({
    this.menu,
    this.loading = true,
    this.error,
    this.baskets = const {},
    this.activeName = TillBasket.defaultName,
    this.openCategoryId,
    this.search = '',
  });

  final Menu? menu;
  final bool loading;
  final Object? error;

  /// Every basket open at this till, keyed by its tab name.
  final Map<String, TillBasket> baskets;

  final String activeName;

  /// Null means the category grid; otherwise the products pane.
  final String? openCategoryId;

  /// What the cashier has typed into the search box.
  final String search;

  bool get isSearching => search.trim().isNotEmpty;

  TillBasket get active =>
      baskets[activeName] ?? const TillBasket(name: TillBasket.defaultName);

  /// Tab order: "Default" first, then the parked ones as they were opened.
  List<String> get names => [
    TillBasket.defaultName,
    ...baskets.keys.where((n) => n != TillBasket.defaultName),
  ];

  MenuCategory? get openCategory {
    final m = menu;
    if (m == null || openCategoryId == null) return null;
    for (final c in m.categories) {
      if (c.category.id == openCategoryId) return c;
    }
    return null;
  }

  /// **A till prices at `price_cents`.** Every total on this screen goes
  /// through `unitPriceCents(product, OrderChannel.pos)`, which is zero-rated.
  ///
  /// What the products pane shows: the open category, and only that.
  ///
  /// **Searching used to reach in here and replace this list**, which meant a
  /// search moved the pane behind the box, slid the page, and rewrote the
  /// heading. It is a drawer of its own now — see [searchResults] — so the
  /// grid stays where the cashier left it while they look something up.
  List<Product> get openProducts =>
      openCategory?.products ?? menu?.uncategorised ?? const [];

  /// What the search drawer lists.
  ///
  /// **The whole menu, never the open category.** Somebody with a queue at the
  /// counter is looking for one item and does not know or care which section it
  /// was filed under; a search that only looked in the section they happened to
  /// have open would find nothing most of the time, which is worse than no
  /// search at all.
  ///
  /// Matches anywhere in the name rather than at the start: a cook typing
  /// "slaw" and a cashier typing "cole" both want Coleslaw.
  ///
  /// Empty when nothing is typed. A drawer opening onto the entire menu is a
  /// second menu, and the one thing this is for is not scrolling one.
  List<Product> get searchResults {
    if (!isSearching) return const [];

    final needle = search.trim().toLowerCase();
    return [
      for (final product in allProducts)
        if (product.name.toLowerCase().contains(needle)) product,
    ];
  }

  /// Everything on the menu, categories and strays alike.
  List<Product> get allProducts => [
    for (final category in menu?.categories ?? const []) ...category.products,
    ...?menu?.uncategorised,
  ];

  /// Which section an item belongs to, for the line under a search result.
  ///
  /// A result list with no category is a list of names floating free: "Large"
  /// could be a drink or a chips, and the section is what places it.
  String? categoryNameOf(Product product) {
    for (final category in menu?.categories ?? const []) {
      for (final p in category.products) {
        if (p.id == product.id) return category.category.name;
      }
    }
    return null;
  }

  String get openTitle => openCategory?.category.name ?? 'Uncategorised';

  /// What the active basket comes to, before anything is added at checkout.
  int get activeSubtotal => subtotal(active.lines, OrderChannel.pos);

  String get currency => menu?.store.currency ?? 'ZAR';

  PosState copyWith({
    Menu? menu,
    bool? loading,
    Object? error,
    bool clearError = false,
    Map<String, TillBasket>? baskets,
    String? activeName,
    String? openCategoryId,
    bool clearCategory = false,
    String? search,
  }) => PosState(
    menu: menu ?? this.menu,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
    baskets: baskets ?? this.baskets,
    activeName: activeName ?? this.activeName,
    openCategoryId: clearCategory
        ? null
        : (openCategoryId ?? this.openCategoryId),
    search: search ?? this.search,
  );
}

/// The till.
///
/// Two things live here that the catalogue screen has no equivalent of.
///
/// **Several baskets at once.** The reference app keeps a "Default" tab plus
/// any number of named ones, and that is a real counter workflow rather than a
/// novelty: a customer steps aside to find their card while the next one is
/// served, and their sale has to still be there when they come back.
///
/// **They survive a restart.** A parked sale that a crash or a flat battery
/// destroys is a sale somebody has to reconstruct from memory in front of a
/// queue, so baskets are written to disk on every change.
class PosController extends StateNotifier<PosState>
    with WidgetsBindingObserver {
  PosController(this._backend, this._prefs, this._storeId)
    : super(const PosState()) {
    _restore();
    load();
    _listen();
    WidgetsBinding.instance.addObserver(this);
  }

  final Backend _backend;
  final SharedPreferences _prefs;
  final String _storeId;

  StreamSubscription<MenuChangedEvent>? _feed;
  Timer? _reconnect;
  int _attempt = 0;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reconnect?.cancel();
    _feed?.cancel();
    super.dispose();
  }

  /// A phone that was asleep in a pocket has an SSE socket that may have
  /// died silently — no `onError`, no `onDone`, just nothing arriving. That
  /// is exactly the window a brand sync or another till's edit is likely to
  /// have landed in unnoticed, so coming back to the app re-tries the
  /// connection immediately rather than waiting for the till to notice the
  /// drop on its own — see CatalogueController's identical fix for the menu
  /// editor, which this mirrors.
  @override
  // ignore: avoid_renaming_method_parameters
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.resumed) _resync();
  }

  /// Drops whatever the reconnect ladder had climbed to and starts clean —
  /// a resume is a fresh attempt worth making promptly, not a retry to
  /// throttle the way a repeatedly-failing connection is.
  void _resync() {
    _attempt = 0;
    _listen();
    load();
  }

  /// Notices a price, a sold-out toggle or a whole brand import landing from
  /// somewhere other than this till — the web dashboard, another counter.
  ///
  /// **The one screen where a stale menu actually costs money.** A cashier
  /// ringing up whatever `load()` last cached charges the old price until
  /// something makes it ask again - see the offline fallback in [load] this
  /// is the live half of.
  void _listen() {
    _feed?.cancel();
    _feed = _backend
        .menuEvents(_storeId)
        .listen(
          (_) {
            _attempt = 0;
            load();
          },
          onError: (Object _) => _scheduleReconnect(),
          onDone: _scheduleReconnect,
          cancelOnError: true,
        );
  }

  /// Backs off up to 30 seconds, the same ladder stock and the order feeds
  /// climb.
  void _scheduleReconnect() {
    if (!mounted) return;
    _attempt = (_attempt + 1).clamp(1, 6);
    final delay = Duration(seconds: [1, 2, 4, 8, 16, 30][_attempt - 1]);
    _reconnect?.cancel();
    _reconnect = Timer(delay, () {
      if (!mounted) return;
      _listen();
      // Whatever changed while nothing was listening needs the same reload a
      // received nudge would have triggered.
      load();
    });
  }

  String get _key => 'onln.baskets.$_storeId';

  Future<void> load() async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final menu = await _backend.menu(_storeId);
      state = state.copyWith(menu: menu, loading: false);
      await _cacheMenu(menu);
    } catch (error) {
      // Fall back to the cached catalogue rather than showing an empty till:
      // a shop with no network can still sell what it was selling an hour ago,
      // and refusing to is the difference between a slow day and a shut one.
      final cached = _cachedMenu();
      if (cached != null) {
        state = state.copyWith(menu: cached, loading: false);
        return;
      }
      state = state.copyWith(loading: false, error: error);
    }
  }

  String get _menuKey => 'onln.menu.$_storeId';

  Future<void> _cacheMenu(Menu menu) async {
    // The whole payload, as it arrived. `GET /stores/{id}/menu` is one request
    // that already carries categories, products and every option group — which
    // is exactly the shape a till needs and the reason it is cached wholesale
    // rather than assembled from parts.
    await _prefs.setString(
      _menuKey,
      jsonEncode({
        'fetched_at': DateTime.now().toIso8601String(),
        'menu': _menuToJson(menu),
      }),
    );
  }

  Menu? _cachedMenu() {
    final raw = _prefs.getString(_menuKey);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final menu = Menu.fromJson(decoded['menu'] as Map<String, dynamic>);
      final at = DateTime.tryParse(decoded['fetched_at'] as String? ?? '');
      return at == null ? menu : menu.withFetchedAt(at);
    } on FormatException {
      return null;
    }
  }

  // --- Navigation ---------------------------------------------------------

  /// What the search box holds.
  ///
  /// Clearing it drops back to whatever category was open, which is what the
  /// cashier was looking at before they started typing - so an abandoned
  /// search leaves the till exactly where it found it.
  void setSearch(String value) => state = state.copyWith(search: value);

  void openCategory(String? categoryId) {
    state = categoryId == null
        ? state.copyWith(clearCategory: true)
        : state.copyWith(openCategoryId: categoryId);
  }

  // --- Baskets ------------------------------------------------------------

  void switchBasket(String name) => state = state.copyWith(activeName: name);

  /// Parks a new basket and switches to it.
  ///
  /// Named from a short random string, as the reference does. A sequence
  /// number would be tidier to read and worse to use: numbers get reused after
  /// a basket closes, and two sales called "2" ten minutes apart is how the
  /// wrong one gets rung up.
  void newBasket() {
    final name = _uuid.v4().substring(0, 4).toUpperCase();
    state = state.copyWith(
      baskets: {
        ...state.baskets,
        name: TillBasket(name: name),
      },
      activeName: name,
    );
    _persist();
  }

  /// Closes the active basket. "Default" is emptied rather than removed —
  /// there has to be somewhere for the next sale to go.
  void closeActive() {
    final name = state.activeName;
    final baskets = {...state.baskets};

    if (name == TillBasket.defaultName) {
      baskets[name] = const TillBasket(name: TillBasket.defaultName);
      state = state.copyWith(baskets: baskets);
    } else {
      baskets.remove(name);
      state = state.copyWith(
        baskets: baskets,
        activeName: TillBasket.defaultName,
      );
    }
    _persist();
  }

  void addLine(
    Product product,
    int quantity,
    List<SelectedOption> selected, {
    String? note,
  }) {
    final line = CartLine(
      id: _uuid.v4(),
      product: product,
      quantity: quantity,
      selected: selected,
      note: note,
    );
    _updateActive((b) => b.withLine(line));
  }

  void removeLine(String lineId) => _updateActive((b) => b.withoutLine(lineId));

  /// Puts a counter service (cash back, a Flash voucher, airtime) in the
  /// active basket, to be paid for with everything else at checkout.
  void addService({
    required String kind,
    required int amountCents,
    required String label,
    int quantity = 1,
    String? variant,
  }) => _updateActive(
    (b) => b.withService(
      BasketService(
        id: _uuid.v4(),
        kind: kind,
        amountCents: amountCents,
        quantity: quantity,
        variant: variant,
        label: label,
      ),
    ),
  );

  void removeService(String serviceId) =>
      _updateActive((b) => b.withoutService(serviceId));

  void setQuantity(String lineId, int quantity) =>
      _updateActive((b) => b.withQuantity(lineId, quantity));

  void setFulfilment(String fulfilmentType) =>
      _updateActive((b) => b.copyWith(fulfilmentType: fulfilmentType));

  void setCustomer({String? name, String? phone, String? notes}) =>
      _updateActive(
        (b) =>
            b.copyWith(customerName: name, customerPhone: phone, notes: notes),
      );

  /// Manually adds or removes a custom charge on the active basket for this
  /// sale. Only ever called for a charge that is not currently auto-applying
  /// itself — see checkout_sheet.dart's _ChargeChip, which does not offer a
  /// tap for one that is — so this only ever adds or removes from the
  /// cashier's own selections, never waives a matching trigger.
  void setCustomCharge(String chargeId, {required bool checked}) =>
      _updateActive((b) {
        final selected = b.selectedCustomChargeIds.toSet();
        if (checked) {
          selected.add(chargeId);
        } else {
          selected.remove(chargeId);
        }
        return b.copyWith(selectedCustomChargeIds: selected.toList());
      });

  void _updateActive(TillBasket Function(TillBasket) edit) {
    final name = state.activeName;
    final current = state.baskets[name] ?? TillBasket(name: name);
    state = state.copyWith(baskets: {...state.baskets, name: edit(current)});
    _persist();
  }

  // --- Persistence --------------------------------------------------------

  void _restore() {
    final raw = _prefs.getString(_key);
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final baskets = <String, TillBasket>{};
      for (final entry in (decoded['baskets'] as List? ?? const [])) {
        final basket = TillBasket.fromStorageJson(
          entry as Map<String, dynamic>,
        );
        baskets[basket.name] = basket;
      }
      state = state.copyWith(
        baskets: baskets,
        activeName: decoded['active'] as String? ?? TillBasket.defaultName,
      );
    } on FormatException {
      // A corrupted basket file loses parked sales, which is bad — but far
      // less bad than a till that will not open.
    }
  }

  void _persist() {
    _prefs.setString(
      _key,
      jsonEncode({
        'active': state.activeName,
        'baskets': [for (final b in state.baskets.values) b.toStorageJson()],
      }),
    );
  }

  static Map<String, dynamic> _menuToJson(Menu menu) => {
    'store': _storeToJson(menu.store),
    'categories': [
      for (final c in menu.categories)
        {
          'id': c.category.id,
          'store_id': c.category.storeId,
          'name': c.category.name,
          'description': c.category.description,
          'sort_order': c.category.sortOrder,
          'is_active': c.category.isActive,
          'products': [for (final p in c.products) _productToJson(p)],
        },
    ],
    'uncategorised': [for (final p in menu.uncategorised) _productToJson(p)],
  };

  static Map<String, dynamic> _storeToJson(Store s) => {
    'id': s.id,
    'name': s.name,
    'slug': s.slug,
    'currency': s.currency,
    'status': s.status,
    'is_open': s.isOpen,
    'latitude': s.latitude,
    'longitude': s.longitude,
    'delivery_fee_cents': s.deliveryFeeCents,
    'min_order_cents': s.minOrderCents,
    'delivery_base_fee_cents': s.deliveryBaseFeeCents,
    'delivery_per_km_cents': s.deliveryPerKmCents,
    'delivery_min_fee_cents': s.deliveryMinFeeCents,
    'delivery_max_fee_cents': s.deliveryMaxFeeCents,
    'delivery_radius_km': s.deliveryRadiusKm,
    'prep_time_minutes': s.prepTimeMinutes,
    'rating': s.rating,
    'rating_count': s.ratingCount,
    'markup_rate': s.markupRate,
    'markup_type': s.markupType,
  };

  static Map<String, dynamic> _productToJson(Product p) => {
    'id': p.id,
    'store_id': p.storeId,
    'category_id': p.categoryId,
    'name': p.name,
    'description': p.description,
    'image_url': p.imageUrl,
    'price_cents': p.priceCents,
    'display_price_cents': p.displayPriceCents,
    'no_markup': p.noMarkup,
    'is_available': p.isAvailable,
    'is_featured': p.isFeatured,
    'tags': p.tags,
    'sort_order': p.sortOrder,
    'addon_groups': [for (final g in p.addonGroups) _groupToJson(g)],
  };

  static Map<String, dynamic> _groupToJson(AddonGroup g) => {
    'id': g.id,
    'store_id': g.storeId,
    'name': g.name,
    'description': g.description,
    'min_select': g.minSelect,
    'max_select': g.maxSelect,
    'is_required': g.isRequired,
    'sort_order': g.sortOrder,
    'is_active': g.isActive,
    'options': [
      for (final o in g.options)
        {
          'id': o.id,
          'addon_group_id': o.addonGroupId,
          'name': o.name,
          'price_delta_cents': o.priceDeltaCents,
          'is_default': o.isDefault,
          'is_available': o.isAvailable,
          'max_quantity': o.maxQuantity,
          'sort_order': o.sortOrder,
          if (o.childGroupId != null) 'child_group_id': o.childGroupId,
          if (o.childGroup != null) 'child_group': _groupToJson(o.childGroup!),
        },
    ],
  };
}

final posControllerProvider =
    StateNotifierProvider.family<PosController, PosState, String>(
      (ref, storeId) => PosController(
        ref.watch(backendProvider),
        ref.watch(sharedPreferencesProvider),
        storeId,
      ),
    );
