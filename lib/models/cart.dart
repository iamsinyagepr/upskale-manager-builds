import 'catalogue.dart';
import 'order.dart';
import 'pos_order.dart';

/// One chosen option, plus anything chosen inside the group it revealed.
///
/// The nesting is not decoration: `POST /orders` expects `selections` to mirror
/// this tree exactly, `children` included, and `order_item_addons` stores it
/// with a `parent_id` so an order records "Add a drink → Water" as a tree
/// rather than two unrelated rows.
class SelectedOption {
  const SelectedOption({
    required this.option,
    this.quantity = 1,
    this.children = const [],
  });

  final Addon option;
  final int quantity; // 1..option.maxQuantity
  final List<SelectedOption> children;

  SelectedOption copyWith({int? quantity, List<SelectedOption>? children}) =>
      SelectedOption(
        option: option,
        quantity: quantity ?? this.quantity,
        children: children ?? this.children,
      );

  /// The wire shape `POST /orders` expects.
  Map<String, dynamic> toSelectionJson() => {
    'addon_id': option.id,
    'quantity': quantity,
    if (children.isNotEmpty)
      'children': [for (final c in children) c.toSelectionJson()],
  };

  /// Enough of the option to rebuild the line after a restart. A parked sale
  /// has to survive the till being rebooted mid-shift, and it cannot re-fetch
  /// the catalogue to do it — that is the case where the network is down.
  Map<String, dynamic> toStorageJson() => {
    'option': {
      'id': option.id,
      'addon_group_id': option.addonGroupId,
      'name': option.name,
      'price_delta_cents': option.priceDeltaCents,
      'is_default': option.isDefault,
      'is_available': option.isAvailable,
      'max_quantity': option.maxQuantity,
      'sort_order': option.sortOrder,
      if (option.childGroupId != null) 'child_group_id': option.childGroupId,
    },
    'quantity': quantity,
    'children': [for (final c in children) c.toStorageJson()],
  };

  factory SelectedOption.fromStorageJson(Map<String, dynamic> j) =>
      SelectedOption(
        option: Addon.fromJson(j['option'] as Map<String, dynamic>),
        quantity: (j['quantity'] as num?)?.toInt() ?? 1,
        children: (j['children'] as List? ?? const [])
            .cast<Map<String, dynamic>>()
            .map(SelectedOption.fromStorageJson)
            .toList(growable: false),
      );

  /// Every option in this subtree, including this one.
  Iterable<SelectedOption> get flattened sync* {
    yield this;
    for (final c in children) {
      yield* c.flattened;
    }
  }
}

class CartLine {
  const CartLine({
    required this.id,
    required this.product,
    required this.quantity,
    this.selected = const [],
    this.note,
  });

  /// Local only — the React app calls this `cartId` and mints it with
  /// `randomString(11)`. Two lines of the same product with different options
  /// are different lines, so identity cannot come from the product.
  final String id;

  final Product product;
  final int quantity;
  final List<SelectedOption> selected; // may nest
  final String? note;

  CartLine copyWith({
    int? quantity,
    List<SelectedOption>? selected,
    String? note,
  }) => CartLine(
    id: id,
    product: product,
    quantity: quantity ?? this.quantity,
    selected: selected ?? this.selected,
    note: note ?? this.note,
  );

  /// A one-line summary of the chosen options, for the cart row.
  String get optionsSummary => selected
      .expand((s) => s.flattened)
      .map(
        (s) =>
            s.quantity > 1 ? '${s.quantity}x ${s.option.name}' : s.option.name,
      )
      .join(', ');

  /// The wire shape for one item of `POST /orders`.
  ///
  /// **It carries no prices.** The server reads every price from the catalogue
  /// inside the transaction that writes the order; a client-supplied total
  /// would be a client-supplied discount.
  Map<String, dynamic> toOrderItemJson() => {
    'product_id': product.id,
    'quantity': quantity,
    if (note != null && note!.isNotEmpty) 'notes': note,
    if (selected.isNotEmpty)
      'selections': [for (final s in selected) s.toSelectionJson()],
  };

  Map<String, dynamic> toStorageJson() => {
    'id': id,
    'product': {
      'id': product.id,
      'store_id': product.storeId,
      'category_id': product.categoryId,
      'name': product.name,
      'description': product.description,
      'image_url': product.imageUrl,
      'price_cents': product.priceCents,
      'display_price_cents': product.displayPriceCents,
      'compare_at_price_cents': product.compareAtPriceCents,
      'is_available': product.isAvailable,
      'tags': product.tags,
    },
    'quantity': quantity,
    'note': note,
    'selected': [for (final s in selected) s.toStorageJson()],
  };

  factory CartLine.fromStorageJson(Map<String, dynamic> j) => CartLine(
    id: j['id'] as String? ?? '',
    product: Product.fromJson(j['product'] as Map<String, dynamic>),
    quantity: (j['quantity'] as num?)?.toInt() ?? 1,
    note: j['note'] as String?,
    selected: (j['selected'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(SelectedOption.fromStorageJson)
        .toList(growable: false),
  );
}

/// One basket at the till.
///
/// The React app keeps several at once — a "Default" tab plus any number of
/// named ones — and that is a real counter workflow, not a novelty: a customer
/// steps aside to find their card while the next one is served, and the first
/// sale has to still be there when they come back. Each basket is one of these.
/// A counter service in a basket — cash back, a Flash voucher, airtime —
/// added from its own sheet and paid for with everything else at checkout.
///
/// The amount is the till's (there is no catalogue row for "R200 of cash");
/// what the shop charges on top is still priced by the server from its own
/// custom charges. [label] is only for the cart and never sent.
class BasketService {
  const BasketService({
    required this.id,
    required this.kind,
    required this.amountCents,
    required this.label,
    this.quantity = 1,
    this.variant,
  });

  final String id;

  /// `cashback`, `flash` or `airtime`.
  final String kind;

  /// Per unit, as ServiceLine.amountCents.
  final int amountCents;
  final int quantity;

  /// Airtime's network and face value — see AirtimeNetwork.variantKey.
  final String? variant;

  /// What the cart calls it: "Cash withdrawal", "2 × Vodacom R29".
  final String label;

  int get totalCents => amountCents * quantity;

  bool get isCashback => kind == 'cashback';

  ServiceLine toServiceLine() => ServiceLine(
    kind: kind,
    amountCents: amountCents,
    quantity: quantity,
    variant: variant,
  );

  Map<String, dynamic> toStorageJson() => {
    'id': id,
    'kind': kind,
    'amount_cents': amountCents,
    'quantity': quantity,
    'variant': variant,
    'label': label,
  };

  factory BasketService.fromStorageJson(Map<String, dynamic> j) =>
      BasketService(
        id: j['id'] as String? ?? '',
        kind: j['kind'] as String? ?? '',
        amountCents: (j['amount_cents'] as num?)?.toInt() ?? 0,
        quantity: (j['quantity'] as num?)?.toInt() ?? 1,
        variant: j['variant'] as String?,
        label: j['label'] as String? ?? '',
      );
}

class TillBasket {
  const TillBasket({
    required this.name,
    this.lines = const [],
    this.services = const [],
    this.fulfilmentType = FulfilmentType.pickup,
    this.customerName,
    this.customerPhone,
    this.notes,
    this.selectedCustomChargeIds = const [],
  });

  /// What the tab says. "Default" is always present and cannot be closed.
  final String name;

  final List<CartLine> lines;

  /// Counter services rung up beside the items, sold in the same order.
  final List<BasketService> services;

  /// Sit-in, take away, or delivery — the three chips on the checkout sheet.
  /// A counter sale defaults to take away.
  final String fulfilmentType;

  final String? customerName;
  final String? customerPhone;
  final String? notes;

  /// Custom charges a cashier has manually added to this sale — either a
  /// no-trigger charge they chose, or a triggered one they added even
  /// though it does not currently match. Lives on the parked basket, not
  /// the checkout sheet, so switching tabs and back does not lose the
  /// choice. See PosOrderRequest.customChargeIds.
  ///
  /// **There is no way to turn OFF a charge that is currently matching its
  /// trigger.** That used to exist and was removed on purpose: a mandatory
  /// fee a cashier could waive with one tap was not mandatory. See
  /// TillBasket.chargesCents and checkout_sheet.dart's _ChargeChip, which
  /// simply does not render a matching trigger as tappable.
  final List<String> selectedCustomChargeIds;

  static const defaultName = 'Default';

  bool get isEmpty => lines.isEmpty && services.isEmpty;
  bool get isNotEmpty => !isEmpty;
  int get itemCount =>
      lines.fold(0, (sum, l) => sum + l.quantity) + services.length;
  bool get isDelivery => fulfilmentType == FulfilmentType.delivery;

  /// What the services come to before their fees.
  int get servicesCents => services.fold(0, (sum, s) => sum + s.totalCents);

  /// Cash back paid out from the drawer at checkout.
  int get cashbackCents => services
      .where((s) => s.isCashback)
      .fold(0, (sum, s) => sum + s.totalCents);

  /// Cash back is paid for by card — the whole point of it — so a basket
  /// holding any is settled by card alone.
  bool get hasCashback => services.any((s) => s.isCashback);

  TillBasket copyWith({
    List<CartLine>? lines,
    List<BasketService>? services,
    String? fulfilmentType,
    String? customerName,
    String? customerPhone,
    String? notes,
    List<String>? selectedCustomChargeIds,
  }) => TillBasket(
    name: name,
    lines: lines ?? this.lines,
    services: services ?? this.services,
    fulfilmentType: fulfilmentType ?? this.fulfilmentType,
    customerName: customerName ?? this.customerName,
    customerPhone: customerPhone ?? this.customerPhone,
    notes: notes ?? this.notes,
    selectedCustomChargeIds:
        selectedCustomChargeIds ?? this.selectedCustomChargeIds,
  );

  TillBasket withLine(CartLine line) => copyWith(lines: [...lines, line]);

  TillBasket withoutLine(String lineId) =>
      copyWith(lines: lines.where((l) => l.id != lineId).toList());

  TillBasket withService(BasketService service) =>
      copyWith(services: [...services, service]);

  TillBasket withoutService(String serviceId) =>
      copyWith(services: services.where((s) => s.id != serviceId).toList());

  /// Quantity never goes below 1 from the cart's stepper — removing a line is
  /// the X, deliberately separate, so a rapid double-tap on minus cannot
  /// silently delete something somebody is about to pay for.
  TillBasket withQuantity(String lineId, int quantity) => copyWith(
    lines: [
      for (final l in lines)
        l.id == lineId ? l.copyWith(quantity: quantity < 1 ? 1 : quantity) : l,
    ],
  );

  TillBasket cleared() => TillBasket(name: name);

  /// Total of every custom charge that actually applies to this basket right
  /// now — a matching trigger always counts and cannot be waived, and a
  /// manual selection adds whatever a cashier has chosen on top — plus what
  /// its services owe (see [serviceFeesCents]). Shared by the checkout
  /// sheet's grand total and the till's own running total, so a cashier sees
  /// the real amount due before opening checkout, not just after — see
  /// cart_drawer.dart and pos_screen.dart's _CheckoutButton.
  ///
  /// paymentMethod is null before a tender is chosen, which is fine: a
  /// payment_method trigger simply cannot match yet, the same answer the
  /// server would give if asked before a tender exists.
  int chargesCents(
    List<CustomCharge> charges, {
    required String? paymentMethod,
    required int itemsSubtotalCents,
  }) {
    return chargesByIdCents(
          charges,
          paymentMethod: paymentMethod,
          itemsSubtotalCents: itemsSubtotalCents,
        ).values.fold(0, (sum, fee) => sum + fee) +
        serviceFeesCents(charges, paymentMethod: paymentMethod);
  }

  /// Effective amount contributed by every selected or triggered charge on
  /// the items. Negative fees are capped across the basket so their combined
  /// discount cannot exceed the items subtotal, matching backend order
  /// pricing. A payment-method charge is worked on the services too: the
  /// customer pays for everything with the one method (applyCustomCharges).
  /// Nothing applies to a basket of services alone; see [serviceFeesCents].
  Map<String, int> chargesByIdCents(
    List<CustomCharge> charges, {
    required String? paymentMethod,
    required int itemsSubtotalCents,
  }) {
    final amounts = <String, int>{};
    // A sale of services alone: nothing here applies (serviceFeesCents).
    if (lines.isEmpty && services.isNotEmpty) return amounts;
    var discountRemaining = itemsSubtotalCents;
    final productIds = lines
        .map((line) => line.product.id)
        .toList(growable: false);
    for (final c in charges) {
      if (!c.enabled) continue;
      final triggered = c.triggerMatches(
        paymentMethod: paymentMethod,
        itemsSubtotalCents: itemsSubtotalCents,
        fulfilmentType: fulfilmentType,
        productIds: productIds,
      );
      final checked = selectedCustomChargeIds.contains(c.id) || triggered;
      if (!checked) continue;

      final byMethod = triggered && c.testsPayment;
      var fee = c.feeFor(itemsSubtotalCents + (byMethod ? servicesCents : 0));
      if (fee < 0) {
        if (discountRemaining <= 0) continue;
        if (fee < -discountRemaining) fee = -discountRemaining;
        discountRemaining += fee;
      }
      amounts[c.id] = fee;
    }
    return amounts;
  }

  /// What the basket's services owe, as the server prices them
  /// (priceService / priceServices): each service its own kind's fees on its
  /// own amount, and — when there are no items to carry it — the payment
  /// method's charges once, on everything the services come to.
  int serviceFeesCents(
    List<CustomCharge> charges, {
    required String? paymentMethod,
  }) {
    if (services.isEmpty) return 0;
    var total = 0;
    for (final service in services) {
      var discountRemaining = service.totalCents;
      for (final c in charges) {
        // Every charge naming this service whose other conditions hold
        // (a Flash fee; a Flash-paid-by-card fee).
        if (!c.enabled ||
            !c.serviceKinds.contains(service.kind) ||
            !c.triggerMatches(
              paymentMethod: paymentMethod,
              itemsSubtotalCents: 0,
              serviceKind: service.kind,
            )) {
          continue;
        }
        var fee = c.feeFor(service.totalCents);
        if (fee < 0) {
          if (discountRemaining <= 0) continue;
          if (fee < -discountRemaining) fee = -discountRemaining;
          discountRemaining += fee;
        }
        total += fee;
      }
    }
    if (lines.isEmpty && paymentMethod != null) {
      var discountRemaining = servicesCents;
      for (final c in charges) {
        if (!c.enabled ||
            !c.paymentOnly ||
            !c.paymentMethods.contains(paymentMethod)) {
          continue;
        }
        var fee = c.feeFor(servicesCents);
        if (fee < 0) {
          if (discountRemaining <= 0) continue;
          if (fee < -discountRemaining) fee = -discountRemaining;
          discountRemaining += fee;
        }
        total += fee;
      }
    }
    return total;
  }

  Map<String, dynamic> toStorageJson() => {
    'name': name,
    'fulfilment_type': fulfilmentType,
    'customer_name': customerName,
    'customer_phone': customerPhone,
    'notes': notes,
    'lines': [for (final l in lines) l.toStorageJson()],
    'services': [for (final s in services) s.toStorageJson()],
    'selected_custom_charge_ids': selectedCustomChargeIds,
  };

  factory TillBasket.fromStorageJson(Map<String, dynamic> j) => TillBasket(
    name: j['name'] as String? ?? defaultName,
    fulfilmentType: j['fulfilment_type'] as String? ?? FulfilmentType.pickup,
    customerName: j['customer_name'] as String?,
    customerPhone: j['customer_phone'] as String?,
    notes: j['notes'] as String?,
    lines: (j['lines'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(CartLine.fromStorageJson)
        .toList(growable: false),
    services: (j['services'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(BasketService.fromStorageJson)
        .toList(growable: false),
    selectedCustomChargeIds:
        (j['selected_custom_charge_ids'] as List? ?? const []).cast<String>(),
  );
}
