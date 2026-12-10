import 'package:upskale_manager/models/catalogue.dart';

/// Small hand-built catalogue objects for the maths tests.
///
/// Built through `fromJson` rather than through constructors, so the tests
/// exercise the parsing the app actually does — a model that only ever gets
/// built in Dart is a model whose `fromJson` is untested.
Product product({
  String id = 'p1',
  int priceCents = 5000,
  int? displayPriceCents,
  List<AddonGroup> groups = const [],
}) =>
    Product.fromJson({
      'id': id,
      'store_id': 's1',
      'name': 'Burger',
      'price_cents': priceCents,
      'display_price_cents': displayPriceCents ?? (priceCents * 1.13).round(),
      'is_available': true,
      'sort_order': 0,
      'addon_groups': [for (final g in groups) _groupJson(g)],
    });

AddonGroup optionGroup({
  String id = 'g1',
  String name = 'Choose your size',
  int minSelect = 0,
  int maxSelect = 1,
  List<Addon> options = const [],
}) =>
    AddonGroup.fromJson({
      'id': id,
      'store_id': 's1',
      'name': name,
      'min_select': minSelect,
      'max_select': maxSelect,
      'sort_order': 0,
      'options': [for (final o in options) _addonJson(o)],
    });

Addon addon({
  String id = 'a1',
  String groupId = 'g1',
  String name = 'Large',
  int priceDeltaCents = 0,
  bool isDefault = false,
  bool isAvailable = true,
  int maxQuantity = 1,
  AddonGroup? childGroup,
  String? childGroupId,
}) =>
    Addon.fromJson({
      'id': id,
      'addon_group_id': groupId,
      'name': name,
      'price_delta_cents': priceDeltaCents,
      'is_default': isDefault,
      'is_available': isAvailable,
      'max_quantity': maxQuantity,
      'sort_order': 0,
      'child_group_id': ?childGroupId,
      if (childGroup != null) ...{
        'child_group_id': childGroup.id,
        'child_group': _groupJson(childGroup),
      },
    });

Map<String, dynamic> _groupJson(AddonGroup g) => {
      'id': g.id,
      'store_id': g.storeId,
      'name': g.name,
      'min_select': g.minSelect,
      'max_select': g.maxSelect,
      'sort_order': g.sortOrder,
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

/// A store with the delivery columns filled in the way a live one is.
Store store({
  double? latitude = -22.977764,
  double? longitude = 30.456729,
  int deliveryFeeCents = 3000,
  int baseFeeCents = 3000,
  int perKmCents = 1200,
  int minFeeCents = 3000,
  int? maxFeeCents = 12000,
  double? radiusKm = 15,
  double markupRate = 0.13,
}) =>
    Store.fromJson({
      'id': 's1',
      'name': 'Chicking',
      'slug': 'chicking',
      'currency': 'ZAR',
      'status': 'active',
      'is_open': true,
      'latitude': latitude,
      'longitude': longitude,
      'delivery_fee_cents': deliveryFeeCents,
      'min_order_cents': 0,
      'delivery_base_fee_cents': baseFeeCents,
      'delivery_per_km_cents': perKmCents,
      'delivery_min_fee_cents': minFeeCents,
      'delivery_max_fee_cents': ?maxFeeCents,
      'delivery_radius_km': ?radiusKm,
      'prep_time_minutes': 0,
      'rating': 0,
      'rating_count': 0,
      'markup_rate': markupRate,
      'markup_type': 'percentage',
    });
