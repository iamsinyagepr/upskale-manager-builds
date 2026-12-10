// Pure money maths. No Flutter imports — this is the part most worth testing,
// and it stays runnable without a widget tree.
//
// Every value here is an int of minor units (cents). A double anywhere in this
// file would eventually produce a total that is one unit off, and it would
// happen on a real sale.
//
// Ported from `frontend/lib/features/cart/pricing.dart`, which is itself the
// Dart twin of `backend/internal/repository/delivery_pricing.go`. Three copies
// of one rule is already one too many; a fourth is how a customer gets quoted
// R0,00 on an order that costs R102, which has happened once.

import 'dart:math';

import '../models/cart.dart';
import '../models/catalogue.dart';
import '../models/order.dart';

// ---------------------------------------------------------------------------
// What one unit costs — and the markup decision that governs it
// ---------------------------------------------------------------------------

/// The price to charge for one of [product] through [channel].
///
/// **A POS sale is zero-rated.** `display_price_cents` is `price_cents` plus the
/// platform's 8–13.5% markup, charged because the platform brokered the order.
/// **A walk-in was brokered by nobody**, so a counter sale is priced at what the
/// merchant charges and the merchant keeps all of it.
///
/// The visible consequence, which is not a bug: **the same item rings up
/// cheaper at the till than it does in the customer app.** Anyone comparing a
/// receipt against an app screen will see the difference, and this is the
/// comment that explains it.
///
/// The server enforces the same rule when it recomputes the order
/// (`markup_rate` is forced to 0 for `channel = 'pos'`), so a POS total
/// calculated here and a POS total calculated there agree. This copy exists to
/// show a number before there is an order to ask about.
int unitPriceCents(Product product, OrderChannel channel) =>
    channel == OrderChannel.pos
    ? product.priceCents
    : product.displayPriceCents;

/// Sum of every selected option at any nesting depth.
///
/// Two things people get wrong, both handled here:
///  - Nested selections count. A drink chosen inside "Which drink?" contributes
///    its own delta on top of the option that revealed it.
///  - The result CAN BE NEGATIVE ("No pepper, −50") and may legitimately reduce
///    the line total. Intermediate sums are never clamped.
int optionsTotal(Iterable<SelectedOption> selected) => selected.fold(
  0,
  (sum, s) =>
      sum + s.option.priceDeltaCents * s.quantity + optionsTotal(s.children),
);

/// What one unit of this line costs, options included. Used by the item sheet,
/// where quantity is still being chosen.
int unitTotal(
  Product product,
  Iterable<SelectedOption> selected,
  OrderChannel channel,
) {
  final unit = unitPriceCents(product, channel) + optionsTotal(selected);
  return unit < 0 ? 0 : unit;
}

/// `(unit price + options) × quantity`, floored at zero.
///
/// The floor is the schema's, not an opinion: `line_total_cents >= 0`. It
/// applies only to the finished line, never to the option sum feeding it.
int lineTotal(CartLine line, OrderChannel channel) {
  final unit =
      unitPriceCents(line.product, channel) + optionsTotal(line.selected);
  final total = unit * line.quantity;
  return total < 0 ? 0 : total;
}

int subtotal(Iterable<CartLine> lines, OrderChannel channel) =>
    lines.fold(0, (sum, line) => sum + lineTotal(line, channel));

/// `subtotal + delivery + tax − discount + tip`.
///
/// Note `discount` is SUBTRACTED while everything else is added. There is no tax
/// or discount engine on the server — those columns exist but nothing computes
/// them, so they stay 0 until a rules engine appears.
int orderTotal({
  required int subtotalCents,
  int deliveryFeeCents = 0,
  int taxCents = 0,
  int discountCents = 0,
  int tipCents = 0,
}) {
  final total =
      subtotalCents + deliveryFeeCents + taxCents - discountCents + tipCents;
  return total < 0 ? 0 : total;
}

// ---------------------------------------------------------------------------
// Delivery distance and the fee that follows from it
//
// THIS HAS A TWIN in `backend/internal/repository/delivery_pricing.go`. They
// agree by taking the same inputs — the store's own columns — and doing the
// same arithmetic. The server is the authority; this copy exists to show a
// number before the order is placed.
// ---------------------------------------------------------------------------

/// Turns straight-line distance into an estimate of street distance.
///
/// Crow-flies always under-reads: roads bend, and rivers and railways force
/// detours. 1.3 is the usual urban correction — one constant, not a per-store
/// column, because it describes road networks rather than pricing policy.
///
/// Must match `roadFactor` in delivery_pricing.go.
const roadFactor = 1.3;

const _earthRadiusKm = 6371.0;

double _radians(double degrees) => degrees * pi / 180;

/// Great-circle distance between two points, in kilometres.
///
/// Must match `haversineKm` in delivery_pricing.go.
double haversineKm(double lat1, double lon1, double lat2, double lon2) {
  final p1 = _radians(lat1);
  final p2 = _radians(lat2);
  final dp = _radians(lat2 - lat1);
  final dl = _radians(lon2 - lon1);

  final h =
      sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2);

  return 2 * _earthRadiusKm * asin(sqrt(h));
}

/// The distance the fee is charged on.
///
/// Ceiling, not rounding: it keeps the arithmetic in whole units like the rest
/// of the money path, and errs toward the person doing the driving. A 200m
/// delivery bills one kilometre.
int billableKm(double straightLineKm) =>
    straightLineKm <= 0 ? 0 : (straightLineKm * roadFactor).ceil();

/// Store-to-customer distance, or null where either end has no coordinates.
///
/// Null is a normal outcome, not a failure: 4 of the 26 live stores carry no
/// coordinates at all.
double? distanceKmBetween({
  double? storeLat,
  double? storeLon,
  double? toLat,
  double? toLon,
}) {
  if (storeLat == null || storeLon == null || toLat == null || toLon == null) {
    return null;
  }
  return haversineKm(storeLat, storeLon, toLat, toLon);
}

int _clampFee({
  required int base,
  required int perKm,
  required int min,
  required int? max,
  required int billable,
}) {
  var fee = base + billable * perKm;
  if (fee < min) fee = min;
  // Null max means uncapped, matching the nullable column.
  if (max != null && fee > max) fee = max;
  return fee < 0 ? 0 : fee;
}

/// What delivering from this store to a point [distanceKm] away costs.
///
/// Null [distanceKm] means there was no distance to work from — no customer
/// location, or a store carrying no coordinates — and the store's flat
/// [Store.deliveryFeeCents] stands in, which is exactly what that column was
/// before distance pricing existed.
int storeDeliveryFeeFor(Store store, double? distanceKm) {
  if (distanceKm == null) return store.deliveryFeeCents;

  return _clampFee(
    base: store.deliveryBaseFeeCents,
    perKm: store.deliveryPerKmCents,
    min: store.deliveryMinFeeCents,
    max: store.deliveryMaxFeeCents,
    billable: billableKm(distanceKm),
  );
}

/// A distance for a person to read: `3,4 km`.
///
/// Comma decimal separator, matching the `R1 234,56` money format — a screen
/// that writes "R42,00 delivery · 3.4 km" is using two conventions at once.
/// Formatted by hand rather than through `intl` because this file deliberately
/// has no package imports, which is what keeps it testable without a widget
/// tree.
String formatDistanceKm(double km) {
  final rounded = km < 0 ? 0.0 : km;
  return '${rounded.toStringAsFixed(1).replaceAll('.', ',')} km';
}

/// Whether this delivery is beyond what the store serves.
///
/// False when no radius is set or no distance is known: an unknown distance
/// must not refuse an order the store would happily take. Compared against the
/// road-adjusted distance, so it means the same thing the fee does.
bool outOfDeliveryRange(Store store, double? distanceKm) {
  final radius = store.deliveryRadiusKm;
  if (radius == null || distanceKm == null) return false;
  return distanceKm * roadFactor > radius;
}

// ---------------------------------------------------------------------------
// Option group validation
// ---------------------------------------------------------------------------

/// Whether one group's selection rules are satisfied.
///
/// `min_select` / `max_select` are the whole rule — `is_required` is just
/// `min_select > 0` computed server-side.
bool groupSatisfied(AddonGroup group, List<SelectedOption> selectedInGroup) {
  final count = selectedInGroup.length;
  if (count < group.minSelect) return false;
  if (count > group.maxSelect) return false;
  for (final s in selectedInGroup) {
    if (s.quantity < 1 || s.quantity > s.option.maxQuantity) return false;
  }
  return true;
}

/// Whether every required group on the product is satisfied, INCLUDING nested
/// groups that a selection has revealed.
///
/// A required child group blocks the whole item: choosing "Add a drink" makes
/// "Which drink?" required, so the primary button goes back to disabled until a
/// drink is picked. This recurses; checking only the top level is the bug that
/// ships the first time a vendor marks a group required.
bool selectionComplete(Product product, List<SelectedOption> selected) {
  for (final group in product.addonGroups) {
    final inGroup = selected
        .where((s) => s.option.addonGroupId == group.id)
        .toList(growable: false);
    if (!groupSatisfied(group, inGroup)) return false;
    if (!_childrenComplete(inGroup)) return false;
  }
  return true;
}

bool _childrenComplete(List<SelectedOption> selected) {
  for (final s in selected) {
    final child = s.option.childGroup;

    // Revealed but unresolvable: the menu stopped resolving below the nesting
    // limit. Treat a required-looking gap as incomplete rather than letting a
    // silently-dropped question through to the server.
    if (child == null) {
      if (s.option.hasUnresolvedChild) return false;
      continue;
    }

    final inChild = s.children
        .where((c) => c.option.addonGroupId == child.id)
        .toList();
    if (!groupSatisfied(child, inChild)) return false;
    if (!_childrenComplete(s.children)) return false;
  }
  return true;
}

/// Groups still blocking "Add item", named so the UI can say which.
List<String> unsatisfiedGroupNames(
  Product product,
  List<SelectedOption> selected,
) {
  final names = <String>[];
  for (final group in product.addonGroups) {
    final inGroup = selected
        .where((s) => s.option.addonGroupId == group.id)
        .toList();
    if (!groupSatisfied(group, inGroup)) names.add(group.name);
    _collectUnsatisfiedChildren(inGroup, names);
  }
  return names;
}

void _collectUnsatisfiedChildren(
  List<SelectedOption> selected,
  List<String> into,
) {
  for (final s in selected) {
    final child = s.option.childGroup;
    if (child == null) continue;
    final inChild = s.children
        .where((c) => c.option.addonGroupId == child.id)
        .toList();
    if (!groupSatisfied(child, inChild)) into.add(child.name);
    _collectUnsatisfiedChildren(s.children, into);
  }
}

/// The options a sheet should open with: every `is_default` option in each
/// group, capped at the group's `max_select`.
///
/// **A required group with no default gets nothing**, which leaves it
/// unanswered and gates the item. Auto-selecting a first option to get past
/// that would quietly change what is charged, since options carry price deltas.
List<SelectedOption> defaultSelections(Product product) {
  final out = <SelectedOption>[];
  for (final group in product.addonGroups) {
    var taken = 0;
    for (final option in group.options) {
      if (!option.isDefault || !option.isAvailable) continue;
      if (taken >= group.maxSelect) break;
      out.add(SelectedOption(option: option));
      taken++;
    }
  }
  return out;
}
