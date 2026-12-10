import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../models/catalogue.dart';
import 'menu_source.dart';

/// The store's catalogue, and the edits made to it.
///
/// One `GET /stores/{id}/menu` backs the whole screen. The alternative — a call
/// per category, then per product, then per option group — is what the menu
/// endpoint exists to avoid, and it would make a shop with forty items forty
/// requests deep on every open.
class CatalogueState {
  const CatalogueState({
    this.menu,
    this.loading = true,
    this.error,
    this.openCategoryId,
    this.busyProductIds = const {},
    this.search = '',
  });

  final Menu? menu;
  final bool loading;
  final Object? error;

  /// Which category's products are showing. Null means the category grid.
  final String? openCategoryId;

  /// Products with a write in flight, so a second tap on the same tile does
  /// not race the first.
  final Set<String> busyProductIds;

  /// What the search box holds.
  final String search;

  bool get isSearching => search.trim().isNotEmpty;

  MenuCategory? get openCategory {
    final m = menu;
    if (m == null || openCategoryId == null) return null;
    for (final c in m.categories) {
      if (c.category.id == openCategoryId) return c;
    }
    return null;
  }

  /// The uncategorised bucket, rendered as if it were a category.
  ///
  /// **It is absent from the JSON when empty and must be walked separately** —
  /// a screen that only iterates `categories` makes these products invisible,
  /// and invisible is exactly how a sold-out item stays sold out.
  bool get showingUncategorised => openCategoryId == uncategorisedId;

  static const uncategorisedId = '__uncategorised__';

  /// **Searching escapes the open category**, the same way the till's does.
  ///
  /// Somebody editing a menu is usually looking for one item to correct and
  /// does not remember which section it ended up in - and an item filed in the
  /// wrong category is exactly the thing a search is used to find, which a
  /// search confined to one category could never do.
  List<Product> get openProducts {
    if (isSearching) {
      final needle = search.trim().toLowerCase();
      return [
        for (final product in allProducts)
          if (product.name.toLowerCase().contains(needle)) product,
      ];
    }
    if (showingUncategorised) return menu?.uncategorised ?? const [];
    return openCategory?.products ?? const [];
  }

  /// Everything on the menu, categorised or not.
  List<Product> get allProducts => [
    for (final category in menu?.categories ?? const []) ...category.products,
    ...?menu?.uncategorised,
  ];

  /// Which section an item is filed under, for the line under a result.
  String? categoryNameOf(Product product) {
    for (final category in menu?.categories ?? const []) {
      for (final p in category.products) {
        if (p.id == product.id) return category.category.name;
      }
    }
    return 'Uncategorised';
  }

  String get openTitle {
    if (isSearching) {
      return '${openProducts.length} matching "${search.trim()}"';
    }
    if (showingUncategorised) return 'Uncategorised';
    return openCategory?.category.name ?? '';
  }

  CatalogueState copyWith({
    Menu? menu,
    bool? loading,
    Object? error,
    bool clearError = false,
    String? openCategoryId,
    bool clearCategory = false,
    Set<String>? busyProductIds,
    String? search,
  }) => CatalogueState(
    menu: menu ?? this.menu,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
    openCategoryId: clearCategory
        ? null
        : (openCategoryId ?? this.openCategoryId),
    busyProductIds: busyProductIds ?? this.busyProductIds,
    search: search ?? this.search,
  );
}

class CatalogueController extends StateNotifier<CatalogueState>
    with WidgetsBindingObserver {
  CatalogueController(this._source) : super(const CatalogueState()) {
    load();
    _listen();
    WidgetsBinding.instance.addObserver(this);
  }

  /// The menu being edited - a shop's own, or a franchise's.
  ///
  /// **The controller does not know which.** Every call below goes through this
  /// seam, so one editor serves both owners rather than the brand getting a
  /// second copy that falls behind on every fix. See MenuSource.
  final MenuSource _source;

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
  /// is exactly the window a franchise apply or another till's edit is
  /// likely to have landed in unnoticed, so coming back to the app re-tries
  /// the connection immediately rather than waiting for the till to notice
  /// the drop on its own — the same recovery [_scheduleReconnect] already
  /// does after a detected failure, run proactively instead of reactively.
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
  /// somewhere other than this screen — the web dashboard, another till.
  ///
  /// **A full reload, never a patch.** Unlike stock's `_apply`, a menu nudge
  /// carries no data to apply - see [MenuChangedEvent] - so the only honest
  /// response is [load], the same call a pull-to-refresh already makes.
  ///
  /// Null for a brand: see [MenuSource.menuEvents].
  void _listen() {
    final events = _source.menuEvents();
    if (events == null) return;

    _feed?.cancel();
    _feed = events.listen(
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

  Future<void> load() async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final menu = await _source.menu();
      state = state.copyWith(menu: menu, loading: false);
    } catch (error) {
      state = state.copyWith(loading: false, error: error);
    }
  }

  void setSearch(String value) => state = state.copyWith(search: value);

  void openCategory(String? categoryId) {
    state = categoryId == null
        ? state.copyWith(clearCategory: true)
        : state.copyWith(openCategoryId: categoryId);
  }

  /// The one-tap sold-out switch.
  ///
  /// Its own route, separate from the general PATCH, because marking something
  /// unavailable is the action a kitchen takes twenty times a service — and it
  /// is applied optimistically for the same reason. A tile that waits for a
  /// round trip before changing gets tapped again.
  Future<void> toggleAvailability(Product product) async {
    if (state.busyProductIds.contains(product.id)) return;

    final wanted = !product.isAvailable;
    _replaceProduct(product.withAvailability(wanted));
    state = state.copyWith(
      busyProductIds: {...state.busyProductIds, product.id},
    );

    try {
      final updated = await _source.setProductAvailability(product.id, wanted);
      _replaceProduct(updated);
    } on ApiException {
      // Put it back. A tile showing "sold out" over a product the server still
      // sells is worse than the tap appearing not to have worked.
      _replaceProduct(product);
      rethrow;
    } finally {
      state = state.copyWith(
        busyProductIds: {...state.busyProductIds}..remove(product.id),
      );
    }
  }

  /// Sends only what changed.
  ///
  /// PATCH distinguishes three states: an absent key leaves the column alone, a
  /// null clears it, a value sets it. Sending a whole object would clobber a
  /// concurrent edit from another till, and unknown keys are refused 422.
  Future<void> updateProduct(
    String productId,
    Map<String, dynamic> changes,
  ) async {
    if (changes.isEmpty) return;
    final updated = await _source.updateProduct(productId, changes);
    _replaceProduct(updated);
    // A price change moves display_price_cents with it server-side, and the
    // product returned above carries the new one — but a category change moves
    // the product between buckets, which the local tree cannot do in place.
    if (changes.containsKey('category_id')) await load();
  }

  Future<void> createProduct(Map<String, dynamic> body) async {
    await _source.createProduct(body);
    await load();
  }

  Future<void> deleteProduct(String productId) async {
    await _source.deleteProduct(productId);
    await load();
  }

  Future<void> createCategory(String name) async {
    await _source.createCategory(name);
    await load();
  }

  Future<void> updateCategory(
    String categoryId,
    Map<String, dynamic> changes,
  ) async {
    await _source.updateCategory(categoryId, changes);
    await load();
  }

  Future<void> deleteCategory(String categoryId) async {
    await _source.deleteCategory(categoryId);
    // Deleting a category does not delete its products — they fall into the
    // uncategorised bucket — so the whole menu is re-read rather than having
    // one branch pruned locally.
    if (state.openCategoryId == categoryId) openCategory(null);
    await load();
  }

  // --- Option groups ------------------------------------------------------
  //
  // A group is a STORE row, not a field on a product: "Choose your size" is
  // written once and attached to nine burgers. Every one of these reloads the
  // menu afterwards, because a single edit can change any number of products
  // and there is no local patch that honestly covers that.

  Future<List<AddonGroup>> addonGroups() => _source.addonGroups();

  /// One group with its options joined on. The list above carries none.
  Future<AddonGroup> addonGroup(String groupId) => _source.addonGroup(groupId);

  Future<AddonGroup> createAddonGroup(Map<String, dynamic> body) =>
      _source.createAddonGroup(body);

  Future<AddonGroup> updateAddonGroup(
    String groupId,
    Map<String, dynamic> changes,
  ) async {
    final group = await _source.updateAddonGroup(groupId, changes);
    await load();
    return group;
  }

  Future<void> deleteAddonGroup(String groupId) async {
    await _source.deleteAddonGroup(groupId);
    await load();
  }

  Future<Addon> createAddon(String groupId, Map<String, dynamic> body) async {
    final addon = await _source.createAddon(groupId, body);
    await load();
    return addon;
  }

  Future<Addon> updateAddon(
    String addonId,
    Map<String, dynamic> changes,
  ) async {
    final addon = await _source.updateAddon(addonId, changes);
    await load();
    return addon;
  }

  Future<void> deleteAddon(String addonId) async {
    await _source.deleteAddon(addonId);
    await load();
  }

  Future<void> setProductAddonGroups(
    String productId,
    List<String> groupIds,
  ) async {
    await _source.setProductAddonGroups(productId, groupIds);
    await load();
  }

  /// Swaps one product for its updated self, wherever it sits in the tree.
  void _replaceProduct(Product product) {
    final menu = state.menu;
    if (menu == null) return;

    List<Product> swap(List<Product> products) => [
      for (final p in products)
        if (p.id == product.id) product else p,
    ];

    state = state.copyWith(
      menu: Menu(
        store: menu.store,
        categories: [
          for (final c in menu.categories)
            MenuCategory(category: c.category, products: swap(c.products)),
        ],
        uncategorised: swap(menu.uncategorised),
        fetchedAt: menu.fetchedAt,
      ),
    );
  }
}

/// Keyed by the MENU, not by a store id.
///
/// MenuSource carries value equality on the id it addresses, so a family keyed
/// on one behaves exactly as the old String key did for stores - and gives a
/// brand its own controller without a second provider that would drift.
final catalogueControllerProvider =
    StateNotifierProvider.family<
      CatalogueController,
      CatalogueState,
      MenuSource
    >((ref, source) => CatalogueController(source));
