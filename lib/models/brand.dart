/// A business whose menu several locations sell.
///
/// **A brand is not a store.** It has no hours, no coordinates, no till and no
/// orders - it is a menu and a name. Everything operational stays on the store
/// rows the menu is copied into, which is why a location can close, run out of
/// an item, or charge its own price without the brand knowing.
class Brand {
  const Brand({
    required this.id,
    required this.name,
    required this.slug,
    this.description,
    this.logoUrl,
    required this.currency,
    required this.status,
    required this.locations,
    required this.items,
  });

  final String id;
  final String name;
  final String slug;
  final String? description;
  final String? logoUrl;

  /// A gate, not a display choice. Brand prices are whole cents and nothing
  /// converts them, so a location trading in another currency is refused the
  /// menu rather than being handed the same numbers under a different symbol.
  final String currency;

  final String status;

  /// How many live stores carry this brand. Counted server-side on read.
  final int locations;

  /// How many things are on the brand's menu.
  ///
  /// The screen branches on it: a brand with no menu is offered one to copy in,
  /// a brand that has one is offered the editor instead. Pouring a second
  /// shop's catalogue over an existing brand menu is almost never meant, so
  /// that button stops being offered once there is something to overwrite.
  final int items;

  bool get hasMenu => items > 0;

  factory Brand.fromJson(Map<String, dynamic> j) => Brand(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    slug: j['slug'] as String? ?? '',
    description: j['description'] as String?,
    logoUrl: j['logo_url'] as String?,
    currency: j['currency'] as String? ?? 'ZAR',
    status: j['status'] as String? ?? 'active',
    locations: (j['locations'] as num?)?.toInt() ?? 0,
    items: (j['items'] as num?)?.toInt() ?? 0,
  );
}

/// What a copy actually moved, per table.
///
/// Shown rather than logged: "185 items, 13 sections" is the difference between
/// a copy that worked and one that silently matched nothing, and an operator
/// who presses a button that rewrites a catalogue deserves to see which.
class CopyReport {
  const CopyReport({
    required this.categories,
    required this.addonGroups,
    required this.addons,
    required this.products,
  });

  final int categories;
  final int addonGroups;
  final int addons;
  final int products;

  bool get isEmpty =>
      categories == 0 && addonGroups == 0 && addons == 0 && products == 0;

  /// One line an operator can read at a glance.
  String get summary {
    if (isEmpty) return 'Nothing new — this location already had it all.';
    final parts = <String>[
      if (products > 0) '$products item${products == 1 ? '' : 's'}',
      if (categories > 0) '$categories section${categories == 1 ? '' : 's'}',
      if (addonGroups > 0)
        '$addonGroups option group${addonGroups == 1 ? '' : 's'}',
      if (addons > 0) '$addons option${addons == 1 ? '' : 's'}',
    ];
    return parts.join(', ');
  }

  factory CopyReport.fromJson(Map<String, dynamic> j) => CopyReport(
    categories: (j['categories'] as num?)?.toInt() ?? 0,
    addonGroups: (j['addon_groups'] as num?)?.toInt() ?? 0,
    addons: (j['addons'] as num?)?.toInt() ?? 0,
    products: (j['products'] as num?)?.toInt() ?? 0,
  );
}

/// A section on a brand's menu.
class BrandCategory {
  const BrandCategory({
    required this.id,
    required this.brandId,
    required this.name,
    this.description,
    required this.sortOrder,
    required this.isActive,
  });

  final String id;
  final String brandId;
  final String name;
  final String? description;
  final int sortOrder;
  final bool isActive;

  factory BrandCategory.fromJson(Map<String, dynamic> j) => BrandCategory(
    id: j['id'] as String? ?? '',
    brandId: j['brand_id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    description: j['description'] as String?,
    sortOrder: (j['sort_order'] as num?)?.toInt() ?? 0,
    isActive: j['is_active'] as bool? ?? true,
  );
}

/// An item on a brand's menu.
///
/// No display price and no markup: a brand has no markup rate to derive one
/// from. A location's own row gets its display price from its own store's rate
/// when the menu is copied in.
class BrandProduct {
  const BrandProduct({
    required this.id,
    required this.brandId,
    this.brandCategoryId,
    required this.name,
    this.description,
    required this.priceCents,
    required this.isAvailable,
    required this.sortOrder,
    this.addonGroupIds = const [],
  });

  final String id;
  final String brandId;
  final String? brandCategoryId;
  final String name;
  final String? description;
  final int priceCents;
  final bool isAvailable;
  final int sortOrder;

  /// Which option groups hang off this item, in menu order.
  ///
  /// Ids rather than the groups: a group is attached to many items and sending
  /// it with each would repeat the whole set per row. The groups arrive with
  /// the menu and are stitched by id.
  final List<String> addonGroupIds;

  factory BrandProduct.fromJson(Map<String, dynamic> j) => BrandProduct(
    id: j['id'] as String? ?? '',
    brandId: j['brand_id'] as String? ?? '',
    brandCategoryId: j['brand_category_id'] as String?,
    name: j['name'] as String? ?? '',
    description: j['description'] as String?,
    priceCents: (j['price_cents'] as num?)?.toInt() ?? 0,
    isAvailable: j['is_available'] as bool? ?? true,
    sortOrder: (j['sort_order'] as num?)?.toInt() ?? 0,
    addonGroupIds: (j['addon_group_ids'] as List? ?? const [])
        .map((e) => e.toString())
        .toList(growable: false),
  );
}

/// A set of options on a brand's menu.
class BrandAddonGroup {
  const BrandAddonGroup({
    required this.id,
    required this.brandId,
    required this.name,
    required this.minSelect,
    required this.maxSelect,
    required this.isRequired,
    required this.sortOrder,
  });

  final String id;
  final String brandId;
  final String name;
  final int minSelect;
  final int maxSelect;

  /// Generated from `min_select > 0`, so it cannot disagree with the numbers
  /// it describes.
  final bool isRequired;

  final int sortOrder;

  factory BrandAddonGroup.fromJson(Map<String, dynamic> j) => BrandAddonGroup(
    id: j['id'] as String? ?? '',
    brandId: j['brand_id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    minSelect: (j['min_select'] as num?)?.toInt() ?? 0,
    maxSelect: (j['max_select'] as num?)?.toInt() ?? 1,
    isRequired: j['is_required'] as bool? ?? false,
    sortOrder: (j['sort_order'] as num?)?.toInt() ?? 0,
  );
}

/// A brand's whole menu, in the three lists the editor stitches by id.
class BrandMenu {
  const BrandMenu({
    required this.brand,
    required this.categories,
    required this.products,
    required this.groups,
  });

  final Brand brand;
  final List<BrandCategory> categories;
  final List<BrandProduct> products;
  final List<BrandAddonGroup> groups;

  /// Items in one section, in menu order. An item whose section was deleted
  /// has a null category and is reachable through [uncategorised].
  List<BrandProduct> inCategory(String categoryId) => [
    for (final p in products)
      if (p.brandCategoryId == categoryId) p,
  ];

  List<BrandProduct> get uncategorised => [
    for (final p in products)
      if (p.brandCategoryId == null) p,
  ];

  factory BrandMenu.fromJson(Map<String, dynamic> j) => BrandMenu(
    brand: Brand.fromJson(j['brand'] as Map<String, dynamic>? ?? const {}),
    categories: (j['categories'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(BrandCategory.fromJson)
        .toList(),
    products: (j['products'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(BrandProduct.fromJson)
        .toList(),
    groups: (j['addon_groups'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(BrandAddonGroup.fromJson)
        .toList(),
  );
}
