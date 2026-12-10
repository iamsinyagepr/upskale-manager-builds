import '../../core/backend/backend.dart';
import '../../models/brand.dart';
import '../../models/catalogue.dart';

/// A menu the editor can edit, wherever it lives.
///
/// **There is one menu editor, and it now serves two owners.** A shop's own
/// catalogue and a franchise's template are the same shape - sections, items,
/// option groups, options - and were about to become the same screen written
/// twice. The second copy would have been the one that fell behind: every
/// option-group fix, every validation, every keyboard nicety would land on one
/// of them and not the other, and nobody would notice until an admin found the
/// brand editor could not do something a till could.
///
/// So the editor talks to this instead of to a store id. Everything above it -
/// the screen, the product editor, the options editor - is unchanged and does
/// not know which kind of menu it has open.
///
/// The store implementation is a straight passthrough to the calls the editor
/// already made. The brand one adapts, and where it has to invent a value it
/// says so.
abstract class MenuSource {
  /// What to call this menu on screen.
  String get title;

  /// True where the rows belong to a franchise rather than one shop.
  ///
  /// The editor uses it for wording only - "every location selling this" rather
  /// than "your menu" - never to decide what is allowed. What is allowed is the
  /// server's business.
  bool get isBrand;

  Future<Menu> menu();

  /// A nudge whenever this menu changes somewhere else - the web dashboard,
  /// another till, a brand's menu applied wholesale.
  ///
  /// Null where there is nothing to subscribe to: a brand is not a store, and
  /// migration 0032's triggers fire on `products`/`categories`/`addon_groups`,
  /// never on `brand_products`/`brand_categories` - editing a brand's own
  /// template has no live signal, only re-opening the editor. See
  /// [Backend.menuEvents].
  Stream<MenuChangedEvent>? menuEvents();

  Future<void> createProduct(Map<String, dynamic> body);
  Future<Product> updateProduct(String productId, Map<String, dynamic> changes);
  Future<void> deleteProduct(String productId);
  Future<Product> setProductAvailability(String productId, bool available);

  Future<void> createCategory(String name);
  Future<void> updateCategory(String categoryId, Map<String, dynamic> changes);
  Future<void> deleteCategory(String categoryId);

  Future<List<AddonGroup>> addonGroups();
  Future<AddonGroup> addonGroup(String groupId);
  Future<AddonGroup> createAddonGroup(Map<String, dynamic> body);
  Future<AddonGroup> updateAddonGroup(
    String groupId,
    Map<String, dynamic> changes,
  );
  Future<void> deleteAddonGroup(String groupId);

  Future<Addon> createAddon(String groupId, Map<String, dynamic> body);
  Future<Addon> updateAddon(String addonId, Map<String, dynamic> changes);
  Future<void> deleteAddon(String addonId);

  Future<void> setProductAddonGroups(String productId, List<String> groupIds);
}

/// One shop's own catalogue: exactly what the editor did before this seam
/// existed.
class StoreMenuSource implements MenuSource {
  const StoreMenuSource(this._backend, this.storeId, this.storeName);

  final Backend _backend;
  final String storeId;
  final String storeName;

  @override
  String get title => storeName;

  @override
  bool get isBrand => false;

  @override
  Future<Menu> menu() => _backend.menu(storeId);

  @override
  Stream<MenuChangedEvent> menuEvents() => _backend.menuEvents(storeId);

  @override
  Future<void> createProduct(Map<String, dynamic> body) =>
      _backend.createProduct(storeId, body);

  @override
  Future<Product> updateProduct(
    String productId,
    Map<String, dynamic> changes,
  ) => _backend.updateProduct(productId, changes);

  @override
  Future<void> deleteProduct(String productId) =>
      _backend.deleteProduct(productId);

  @override
  Future<Product> setProductAvailability(String productId, bool available) =>
      _backend.setProductAvailability(productId, available);

  @override
  Future<void> createCategory(String name) =>
      _backend.createCategory(storeId, {'name': name});

  @override
  Future<void> updateCategory(
    String categoryId,
    Map<String, dynamic> changes,
  ) => _backend.updateCategory(categoryId, changes);

  @override
  Future<void> deleteCategory(String categoryId) =>
      _backend.deleteCategory(categoryId);

  @override
  Future<List<AddonGroup>> addonGroups() => _backend.storeAddonGroups(storeId);

  @override
  Future<AddonGroup> addonGroup(String groupId) => _backend.addonGroup(groupId);

  @override
  Future<AddonGroup> createAddonGroup(Map<String, dynamic> body) =>
      _backend.createAddonGroup(storeId, body);

  @override
  Future<AddonGroup> updateAddonGroup(
    String groupId,
    Map<String, dynamic> changes,
  ) => _backend.updateAddonGroup(groupId, changes);

  @override
  Future<void> deleteAddonGroup(String groupId) =>
      _backend.deleteAddonGroup(groupId);

  @override
  Future<Addon> createAddon(String groupId, Map<String, dynamic> body) =>
      _backend.createAddon(groupId, body);

  @override
  Future<Addon> updateAddon(String addonId, Map<String, dynamic> changes) =>
      _backend.updateAddon(addonId, changes);

  @override
  Future<void> deleteAddon(String addonId) => _backend.deleteAddon(addonId);

  @override
  Future<void> setProductAddonGroups(String productId, List<String> groupIds) =>
      _backend.setProductAddonGroups(productId, groupIds);

  // **Value equality on the id.** This is a Riverpod family key: without it,
  // every rebuild would construct a source that compares unequal to the last
  // one and get a brand new controller - which reloads the menu, loses the open
  // category, and makes the editor flicker on every keystroke.
  @override
  bool operator ==(Object other) =>
      other is StoreMenuSource && other.storeId == storeId;

  @override
  int get hashCode => Object.hash('store', storeId);
}

/// A franchise's menu, shaped like a shop's so the editor cannot tell.
///
/// Two things are invented here, both because the store-side models require
/// them and a brand genuinely has no answer:
///
///   * **storeId** is the brand's id. Nothing reads it back - every write below
///     addresses a brand route - and leaving it empty would produce a Product
///     that fails an equality check against itself somewhere downstream.
///   * **displayPriceCents** equals priceCents. A display price is the merchant
///     price plus a store's markup rate, and a brand has no markup rate: it is
///     not a store and takes no orders. The location's own row gets a real
///     display price from its own store's rate when the menu is copied in.
class BrandMenuSource implements MenuSource {
  const BrandMenuSource(this._backend, this.brand);

  final Backend _backend;
  final Brand brand;

  @override
  String get title => brand.name;

  @override
  bool get isBrand => true;

  @override
  Future<Menu> menu() async {
    final brandMenu = await _backend.brandMenu(brand.id);
    final groups = await _backend.brandAddonGroups(brand.id);

    // A Store the brand does not have. Carries the two facts the editor reads
    // off one - the name in the header and the currency every price is
    // formatted with - and nothing else is touched.
    final store = Store(
      id: brand.id,
      name: brand.name,
      slug: brand.slug,
      currency: brand.currency,
      status: brand.status,
      isOpen: true,
      // The rest are required by the model and meaningless on a brand, which
      // has no delivery, no ratings and no markup. Zeroes rather than invented
      // figures: nothing in the editor reads them, and a plausible-looking
      // number here would be a lie waiting for somebody to display it.
      deliveryFeeCents: 0,
      minOrderCents: 0,
      prepTimeMinutes: 0,
      rating: 0,
      ratingCount: 0,
      markupRate: 0,
      markupType: 'percentage',
    );

    final products = [
      for (final p in brandMenu.products) _asProduct(p, groups),
    ];

    return Menu(
      store: store,
      categories: [
        for (final c in brandMenu.categories)
          MenuCategory(
            category: Category(
              id: c.id,
              storeId: brand.id,
              name: c.name,
              description: c.description,
              sortOrder: c.sortOrder,
              isActive: c.isActive,
            ),
            products: [
              for (final p in products)
                if (p.categoryId == c.id) p,
            ],
          ),
      ],
      uncategorised: [
        for (final p in products)
          if (p.categoryId == null) p,
      ],
    );
  }

  @override
  Stream<MenuChangedEvent>? menuEvents() => null;

  Product _asProduct(BrandProduct p, List<AddonGroup> groups) => Product(
    id: p.id,
    storeId: brand.id,
    categoryId: p.brandCategoryId,
    name: p.name,
    description: p.description,
    priceCents: p.priceCents,
    displayPriceCents: p.priceCents,
    noMarkup: false,
    isAvailable: p.isAvailable,
    isFeatured: false,
    tags: const [],
    sortOrder: p.sortOrder,
    addonGroups: [
      for (final g in groups)
        if (p.addonGroupIds.contains(g.id)) g,
    ],
  );

  @override
  Future<void> createProduct(Map<String, dynamic> body) =>
      _backend.createBrandProduct(
        brand.id,
        name: body['name'] as String? ?? '',
        priceCents: (body['price_cents'] as num?)?.toInt() ?? 0,
        categoryId: body['category_id'] as String?,
      );

  @override
  Future<Product> updateProduct(
    String productId,
    Map<String, dynamic> changes,
  ) async {
    await _backend.updateBrandProduct(brand.id, productId, changes);
    // The editor reloads after a write, so the returned row is only used to
    // repaint one tile. Re-reading the whole menu to build a truthful one would
    // cost a round trip for a value about to be replaced.
    final refreshed = await menu();
    return refreshed.allProducts.firstWhere((p) => p.id == productId);
  }

  @override
  Future<void> deleteProduct(String productId) =>
      _backend.deleteBrandProduct(brand.id, productId);

  @override
  Future<Product> setProductAvailability(String productId, bool available) =>
      updateProduct(productId, {'is_available': available});

  @override
  Future<void> createCategory(String name) =>
      _backend.createBrandCategory(brand.id, name);

  @override
  Future<void> updateCategory(
    String categoryId,
    Map<String, dynamic> changes,
  ) => _backend.updateBrandCategory(brand.id, categoryId, changes);

  @override
  Future<void> deleteCategory(String categoryId) =>
      _backend.deleteBrandCategory(brand.id, categoryId);

  @override
  Future<List<AddonGroup>> addonGroups() => _backend.brandAddonGroups(brand.id);

  @override
  Future<AddonGroup> addonGroup(String groupId) =>
      _backend.brandAddonGroup(brand.id, groupId);

  @override
  Future<AddonGroup> createAddonGroup(Map<String, dynamic> body) =>
      _backend.createBrandAddonGroup(brand.id, body);

  @override
  Future<AddonGroup> updateAddonGroup(
    String groupId,
    Map<String, dynamic> changes,
  ) => _backend.updateBrandAddonGroup(brand.id, groupId, changes);

  @override
  Future<void> deleteAddonGroup(String groupId) =>
      _backend.deleteBrandAddonGroup(brand.id, groupId);

  @override
  Future<Addon> createAddon(String groupId, Map<String, dynamic> body) =>
      _backend.createBrandAddon(brand.id, groupId, body);

  @override
  Future<Addon> updateAddon(String addonId, Map<String, dynamic> changes) =>
      _backend.updateBrandAddon(brand.id, addonId, changes);

  @override
  Future<void> deleteAddon(String addonId) =>
      _backend.deleteBrandAddon(brand.id, addonId);

  @override
  Future<void> setProductAddonGroups(String productId, List<String> groupIds) =>
      _backend.setBrandProductAddonGroups(brand.id, productId, groupIds);

  // See the note on StoreMenuSource: this is a family key.
  @override
  bool operator ==(Object other) =>
      other is BrandMenuSource && other.brand.id == brand.id;

  @override
  int get hashCode => Object.hash('brand', brand.id);
}
