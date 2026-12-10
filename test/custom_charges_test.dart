import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/models/cart.dart';
import 'package:upskale_manager/models/catalogue.dart';

import 'fixtures.dart';

/// The trigger and fee arithmetic are deliberately duplicated: the server
/// decides for real inside the transaction that writes the order, and this
/// copy exists so the till can show a charge — and its amount — as
/// already-checked before there is an order to ask about. These cases
/// mirror CustomCharge.TriggerMatches and CustomCharge.FeeFor in the Go
/// backend one for one.
void main() {
  group('custom charge trigger', () {
    test('no trigger never matches on its own', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Booking fee',
        amountCents: 500,
        enabled: true,
      );
      expect(
        charge.triggerMatches(paymentMethod: 'card', itemsSubtotalCents: 0),
        isFalse,
      );
    });

    test('payment method matches', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Card surcharge',
        amountCents: 300,
        enabled: true,
        paymentMethods: ['card'],
      );
      expect(
        charge.triggerMatches(paymentMethod: 'card', itemsSubtotalCents: 0),
        isTrue,
      );
      expect(
        charge.triggerMatches(paymentMethod: 'cash', itemsSubtotalCents: 0),
        isFalse,
      );
      expect(
        charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: 0),
        isFalse,
      );
    });

    test('order total strictly below the threshold matches', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Small order fee',
        amountCents: 200,
        enabled: true,
        belowCents: 5000,
      );
      expect(
        charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: 4999),
        isTrue,
      );
      expect(
        charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: 5000),
        isFalse,
      );
      expect(
        charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: 5001),
        isFalse,
      );
    });

    test('order total at or above the threshold matches (inclusive)', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Large order fee',
        amountCents: 100,
        enabled: true,
        aboveCents: 2000,
      );
      expect(
        charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: 1999),
        isFalse,
      );
      expect(
        charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: 2000),
        isTrue,
      );
      expect(
        charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: 2001),
        isTrue,
      );
    });

    test('service kind matches only the configured kind', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Cashback fee',
        amountCents: 100,
        enabled: true,
        serviceKinds: ['cashback'],
      );
      expect(
        charge.triggerMatches(
          paymentMethod: null,
          itemsSubtotalCents: 0,
          serviceKind: 'cashback',
        ),
        isTrue,
      );
      expect(
        charge.triggerMatches(
          paymentMethod: null,
          itemsSubtotalCents: 0,
          serviceKind: 'flash',
        ),
        isFalse,
      );
      // A merchandise checkout passes no serviceKind at all.
      expect(
        charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: 0),
        isFalse,
      );
    });

    test('fulfilment type matches', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Delivery surcharge',
        amountCents: 400,
        enabled: true,
        fulfilmentTypes: ['delivery'],
      );
      expect(
        charge.triggerMatches(
          paymentMethod: null,
          itemsSubtotalCents: 0,
          fulfilmentType: 'delivery',
        ),
        isTrue,
      );
      expect(
        charge.triggerMatches(
          paymentMethod: null,
          itemsSubtotalCents: 0,
          fulfilmentType: 'pickup',
        ),
        isFalse,
      );
      expect(
        charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: 0),
        isFalse,
      );
      // Never matches a counter sale, even the same wire value.
      expect(
        charge.triggerMatches(
          paymentMethod: null,
          itemsSubtotalCents: 0,
          fulfilmentType: 'delivery',
          serviceKind: 'cashback',
        ),
        isFalse,
      );
    });

    test(
      'only-listed product set requires every basket product to be listed',
      () {
        const charge = CustomCharge(
          id: 'products-only',
          storeId: 's1',
          name: 'Selected product discount',
          amountCents: -500,
          enabled: true,
          productMode: 'only_listed',
          productIds: ['p1', 'p2'],
        );
        expect(
          charge.triggerMatches(
            paymentMethod: null,
            itemsSubtotalCents: 1000,
            productIds: ['p1', 'p2', 'p1'],
          ),
          isTrue,
        );
        expect(
          charge.triggerMatches(
            paymentMethod: null,
            itemsSubtotalCents: 1000,
            productIds: ['p1', 'p3'],
          ),
          isFalse,
        );
        expect(
          charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: 1000),
          isFalse,
        );
      },
    );

    test('contains-unlisted product set requires an outside-list item', () {
      const charge = CustomCharge(
        id: 'outside-products',
        storeId: 's1',
        name: 'Other product discount',
        amountCents: -500,
        enabled: true,
        productMode: 'contains_unlisted',
        productIds: ['p1', 'p2'],
      );
      expect(
        charge.triggerMatches(
          paymentMethod: null,
          itemsSubtotalCents: 1000,
          productIds: ['p1', 'p3'],
        ),
        isTrue,
      );
      expect(
        charge.triggerMatches(
          paymentMethod: null,
          itemsSubtotalCents: 1000,
          productIds: ['p1', 'p2'],
        ),
        isFalse,
      );
    });

    test("an older server's one trigger reads as its condition", () {
      final charge = CustomCharge.fromJson(const {
        'id': 'c1',
        'store_id': 's1',
        'name': 'Card surcharge',
        'amount_cents': 300,
        'enabled': true,
        'trigger_type': 'payment_method',
        'trigger_payment_method': 'card',
      });
      expect(charge.paymentMethods, ['card']);
      expect(charge.belowCents, isNull);
      expect(charge.aboveCents, isNull);
      expect(
        charge.triggerMatches(paymentMethod: 'card', itemsSubtotalCents: 0),
        isTrue,
      );
    });

    test('product-set trigger round-trips through JSON', () {
      final charge = CustomCharge.fromJson(const {
        'id': 'products-only',
        'store_id': 's1',
        'name': 'Selected product discount',
        'amount_cents': -500,
        'enabled': true,
        'trigger_type': 'product_set',
        'trigger_product_mode': 'only_listed',
        'trigger_product_ids': ['p1', 'p2'],
      });
      expect(charge.amountCents, -500);
      expect(charge.productMode, 'only_listed');
      expect(charge.productIds, ['p1', 'p2']);
      expect(
        charge.triggerMatches(
          paymentMethod: null,
          itemsSubtotalCents: 1000,
          productIds: ['p2'],
        ),
        isTrue,
      );
    });

    test('a manual charge round-trips with no trigger at all', () {
      final charge = CustomCharge.fromJson(const {
        'id': 'c1',
        'store_id': 's1',
        'name': 'Booking fee',
        'amount_cents': 500,
        'enabled': true,
      });
      expect(charge.isManual, isTrue);
      expect(charge.paymentMethods, isEmpty);
    });

    test('conditions (0080): every one together, any value within one', () {
      final charge = CustomCharge.fromJson(const {
        'id': 'c1',
        'store_id': 's1',
        'name': 'Delivery by card',
        'amount_cents': 700,
        'enabled': true,
        'trigger_fulfilment_types': ['delivery'],
        'trigger_payment_methods': ['card', 'wallet'],
        // What the server still sends beside conditions it can't express
        // in the old shape: nothing, so nothing here to mislead.
      });
      bool on(String method, String fulfilment) => charge.triggerMatches(
        paymentMethod: method,
        itemsSubtotalCents: 1000,
        fulfilmentType: fulfilment,
      );
      expect(on('card', 'delivery'), isTrue);
      expect(on('wallet', 'delivery'), isTrue);
      expect(on('cash', 'delivery'), isFalse);
      expect(on('card', 'pickup'), isFalse);
      expect(charge.testsPayment, isTrue);
      expect(charge.paymentOnly, isFalse);
    });

    test('a band: at or over the one, under the other', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Mid-size fee',
        amountCents: 100,
        enabled: true,
        aboveCents: 5000,
        belowCents: 20000,
      );
      bool at(int items) =>
          charge.triggerMatches(paymentMethod: null, itemsSubtotalCents: items);
      expect(at(4999), isFalse);
      expect(at(5000), isTrue);
      expect(at(19999), isTrue);
      expect(at(20000), isFalse);
    });

    test('a service with a payment method: both, on a counter sale only', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Flash by card',
        amountCents: 100,
        enabled: true,
        serviceKinds: ['flash'],
        paymentMethods: ['card'],
      );
      expect(
        charge.triggerMatches(
          paymentMethod: 'card',
          itemsSubtotalCents: 0,
          serviceKind: 'flash',
        ),
        isTrue,
      );
      expect(
        charge.triggerMatches(
          paymentMethod: 'cash',
          itemsSubtotalCents: 0,
          serviceKind: 'flash',
        ),
        isFalse,
      );
      expect(
        charge.triggerMatches(paymentMethod: 'card', itemsSubtotalCents: 0),
        isFalse,
      );
    });
  });

  group('CustomCharge.feeFor', () {
    test('a flat charge (no rate) always charges its amount', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Card surcharge',
        amountCents: 300,
        enabled: true,
      );
      expect(charge.feeFor(20000), 300);
      expect(charge.feeFor(0), 300);
    });

    test('a negative flat amount stays a negative discount', () {
      const charge = CustomCharge(
        id: 'promotion',
        storeId: 's1',
        name: 'Promotion',
        amountCents: -500,
        enabled: true,
      );
      expect(charge.feeFor(20000), -500);
    });

    test('R1 for every R10 costs R20 on R200', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Cashback fee',
        amountCents: 100,
        enabled: true,
        perCents: 1000,
      );
      expect(charge.feeFor(20000), 2000);
    });

    test('a started slice is a charged slice', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Cashback fee',
        amountCents: 100,
        enabled: true,
        perCents: 1000,
      );
      // R15 is two slices of R10, not one and a half.
      expect(charge.feeFor(1500), 200);
      // An exact multiple must not round up to a third.
      expect(charge.feeFor(2000), 200);
    });

    test('the minimum lifts a small charge', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Cashback fee',
        amountCents: 100,
        enabled: true,
        perCents: 1000,
        minFeeCents: 500,
      );
      expect(charge.feeFor(1000), 500);
    });

    test('the maximum caps a large one', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Cashback fee',
        amountCents: 100,
        enabled: true,
        perCents: 1000,
        maxFeeCents: 1500,
      );
      expect(charge.feeFor(100000), 1500);
    });

    test('a minimum with no per-slice fee is a flat fee', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Flash fee',
        amountCents: 0,
        enabled: true,
        perCents: 1000,
        minFeeCents: 200,
      );
      expect(charge.feeFor(50000), 200);
    });

    test('zero amount is never charged, minimum included', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Cashback fee',
        amountCents: 100,
        enabled: true,
        perCents: 1000,
        minFeeCents: 500,
      );
      expect(charge.feeFor(0), 0);
    });

    test('rate fields round-trip through JSON', () {
      final charge = CustomCharge.fromJson(const {
        'id': 'c1',
        'store_id': 's1',
        'name': 'Flash fee',
        'amount_cents': 150,
        'enabled': true,
        'per_cents': 2000,
        'min_fee_cents': 100,
        'max_fee_cents': 5000,
      });
      expect(charge.perCents, 2000);
      expect(charge.minFeeCents, 100);
      expect(charge.maxFeeCents, 5000);
      // 20000 is exactly 10 slices of 2000, at 150 a slice.
      expect(charge.feeFor(20000), 1500);
    });

    test('no cap round-trips through JSON as no cap', () {
      final charge = CustomCharge.fromJson(const {
        'id': 'c1',
        'store_id': 's1',
        'name': 'Cashback fee',
        'amount_cents': 100,
        'enabled': true,
        'per_cents': 1000,
      });
      expect(charge.maxFeeCents, isNull);
      expect(charge.feeFor(100000), 10000);
    });

    test('2.5% of R100 is R2.50', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Service fee',
        amountCents: 0,
        enabled: true,
        percentBp: 250,
      );
      expect(charge.feeFor(10000), 250);
    });

    test('percentage floored by a minimum and capped by a maximum', () {
      const floored = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Service fee',
        amountCents: 0,
        enabled: true,
        percentBp: 250,
        minFeeCents: 500,
      );
      expect(floored.feeFor(1000), 500);

      const capped = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Service fee',
        amountCents: 0,
        enabled: true,
        percentBp: 250,
        maxFeeCents: 1000,
      );
      expect(capped.feeFor(1000000), 1000);
    });

    test('tiers pick the band the amount falls in, last one open-ended', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Delivery fee',
        amountCents: 0,
        enabled: true,
        tiers: [
          CustomChargeTier(upperBoundCents: 10000, feeCents: 500),
          CustomChargeTier(upperBoundCents: 30000, feeCents: 1000),
          CustomChargeTier(upperBoundCents: null, feeCents: 2000),
        ],
      );
      expect(charge.feeFor(15000), 1000);
      // The lowest band includes its own upper edge.
      expect(charge.feeFor(10000), 500);
      // The open-ended tier covers everything past the last bound.
      expect(charge.feeFor(999999), 2000);
    });

    test('a closed top band simply stops applying above it', () {
      const charge = CustomCharge(
        id: 'c1',
        storeId: 's1',
        name: 'Delivery fee',
        amountCents: 0,
        enabled: true,
        tiers: [CustomChargeTier(upperBoundCents: 10000, feeCents: 500)],
      );
      expect(charge.feeFor(999999), 0);
    });

    test('tiers round-trip through JSON', () {
      final charge = CustomCharge.fromJson(const {
        'id': 'c1',
        'store_id': 's1',
        'name': 'Delivery fee',
        'amount_cents': 0,
        'enabled': true,
        'tiers': [
          {'upper_bound_cents': 10000, 'fee_cents': 500},
          {'upper_bound_cents': null, 'fee_cents': 2000},
        ],
      });
      expect(charge.tiers.length, 2);
      expect(charge.tiers[0].upperBoundCents, 10000);
      expect(charge.tiers[1].upperBoundCents, isNull);
      expect(charge.feeFor(999999), 2000);
    });
  });

  group('TillBasket.chargesCents', () {
    const autoAbove = CustomCharge(
      id: 'large-order',
      storeId: 's1',
      name: 'Large order fee',
      amountCents: 100,
      enabled: true,
      aboveCents: 2000,
    );
    const manual = CustomCharge(
      id: 'booking',
      storeId: 's1',
      name: 'Booking fee',
      amountCents: 500,
      enabled: true,
    );
    const disabled = CustomCharge(
      id: 'off',
      storeId: 's1',
      name: 'Retired fee',
      amountCents: 999,
      enabled: false,
      aboveCents: 0,
    );

    test('a matching trigger is included with nothing selected', () {
      const basket = TillBasket(name: 'Default');
      expect(
        basket.chargesCents(
          [autoAbove],
          paymentMethod: null,
          itemsSubtotalCents: 2000,
        ),
        100,
      );
    });

    test('a trigger that does not match yet contributes nothing', () {
      const basket = TillBasket(name: 'Default');
      expect(
        basket.chargesCents(
          [autoAbove],
          paymentMethod: null,
          itemsSubtotalCents: 1999,
        ),
        0,
      );
    });

    test('a manual charge only counts once selected', () {
      const unselected = TillBasket(name: 'Default');
      const selected = TillBasket(
        name: 'Default',
        selectedCustomChargeIds: ['booking'],
      );
      expect(
        unselected.chargesCents(
          [manual],
          paymentMethod: null,
          itemsSubtotalCents: 0,
        ),
        0,
      );
      expect(
        selected.chargesCents(
          [manual],
          paymentMethod: null,
          itemsSubtotalCents: 0,
        ),
        500,
      );
    });

    test('a disabled charge never counts, trigger or not', () {
      const basket = TillBasket(name: 'Default');
      expect(
        basket.chargesCents(
          [disabled],
          paymentMethod: null,
          itemsSubtotalCents: 100000,
        ),
        0,
      );
    });

    test('every checked charge sums together', () {
      const basket = TillBasket(
        name: 'Default',
        selectedCustomChargeIds: ['booking'],
      );
      expect(
        basket.chargesCents(
          [autoAbove, manual],
          paymentMethod: null,
          itemsSubtotalCents: 2000,
        ),
        600,
      );
    });

    test('negative charges are capped at the items subtotal', () {
      final basket = TillBasket(
        name: 'Default',
        lines: [
          CartLine(
            id: 'one',
            product: product(id: 'p1'),
            quantity: 1,
          ),
        ],
        selectedCustomChargeIds: ['discount-a', 'discount-b'],
      );
      const discounts = [
        CustomCharge(
          id: 'discount-a',
          storeId: 's1',
          name: 'First discount',
          amountCents: -800,
          enabled: true,
        ),
        CustomCharge(
          id: 'discount-b',
          storeId: 's1',
          name: 'Second discount',
          amountCents: -800,
          enabled: true,
        ),
      ];
      final amounts = basket.chargesByIdCents(
        discounts,
        paymentMethod: null,
        itemsSubtotalCents: 1000,
      );
      expect(amounts.values.fold<int>(0, (sum, value) => sum + value), -1000);
      expect(
        basket.chargesCents(
          discounts,
          paymentMethod: null,
          itemsSubtotalCents: 1000,
        ),
        -1000,
      );
    });

    test('product-set trigger uses basket product IDs', () {
      final basket = TillBasket(
        name: 'Default',
        lines: [
          CartLine(
            id: 'one',
            product: product(id: 'p1'),
            quantity: 1,
          ),
        ],
      );
      const productDiscount = CustomCharge(
        id: 'product-discount',
        storeId: 's1',
        name: 'Selected product discount',
        amountCents: -300,
        enabled: true,
        productMode: 'only_listed',
        productIds: ['p1', 'p2'],
      );
      expect(
        basket.chargesCents(
          [productDiscount],
          paymentMethod: null,
          itemsSubtotalCents: 1000,
        ),
        -300,
      );
    });
  });

  group('till basket custom charges', () {
    test('selected charge ids survive a storage round trip', () {
      const basket = TillBasket(
        name: 'Default',
        selectedCustomChargeIds: ['manual-1'],
      );

      final back = TillBasket.fromStorageJson(basket.toStorageJson());

      expect(back.selectedCustomChargeIds, ['manual-1']);
    });

    test('a basket with no charges round-trips with an empty list', () {
      const basket = TillBasket(name: 'Default');

      final back = TillBasket.fromStorageJson(basket.toStorageJson());

      expect(back.selectedCustomChargeIds, isEmpty);
    });

    test('copyWith replaces the charge list independently of the lines', () {
      const basket = TillBasket(name: 'Default');
      final updated = basket.copyWith(selectedCustomChargeIds: ['c1']);

      expect(updated.selectedCustomChargeIds, ['c1']);
      expect(updated.lines, isEmpty);
    });
  });

  group('till basket services', () {
    const cashbackFee = CustomCharge(
      id: 'cashback-fee',
      storeId: 's1',
      name: 'Cashback fee',
      amountCents: 100,
      perCents: 1000,
      enabled: true,
      serviceKinds: ['cashback'],
    );
    const transferFee = CustomCharge(
      id: 'transfer-fee',
      storeId: 's1',
      name: 'Bank transfer fee',
      amountCents: 100,
      perCents: 1000,
      minFeeCents: 200,
      enabled: true,
      paymentMethods: ['mobile_money'],
    );
    const cashback = BasketService(
      id: 'sv1',
      kind: 'cashback',
      amountCents: 20000,
      label: 'Cash withdrawal',
    );
    const flash = BasketService(
      id: 'sv2',
      kind: 'flash',
      amountCents: 5000,
      label: 'Flash voucher',
    );

    test('a service owes the fee for its kind on its own amount', () {
      const basket = TillBasket(name: 'Default', services: [cashback, flash]);
      expect(basket.servicesCents, 25000);
      expect(
        basket.chargesCents(
          [cashbackFee],
          paymentMethod: null,
          itemsSubtotalCents: 0,
        ),
        2000,
      );
    });

    test('services alone owe a payment-method fee once, on them all', () {
      const basket = TillBasket(name: 'Default', services: [cashback, flash]);
      expect(
        basket.chargesCents(
          [cashbackFee, transferFee],
          paymentMethod: 'mobile_money',
          itemsSubtotalCents: 0,
        ),
        2000 + 2500,
      );
    });

    test('beside items, the payment-method fee is worked on both', () {
      final basket = TillBasket(
        name: 'Default',
        lines: [
          CartLine(id: 'l1', product: product(priceCents: 4500), quantity: 1),
        ],
        services: const [cashback],
      );
      final byId = basket.chargesByIdCents(
        [transferFee],
        paymentMethod: 'mobile_money',
        itemsSubtotalCents: 4500,
      );
      // R245 in all: twenty-five slices of R10.
      expect(byId['transfer-fee'], 2500);
      expect(
        basket.chargesCents(
          [cashbackFee, transferFee],
          paymentMethod: 'mobile_money',
          itemsSubtotalCents: 4500,
        ),
        2500 + 2000,
      );
    });

    test('cash back makes the basket card-only and is paid out', () {
      const basket = TillBasket(name: 'Default', services: [cashback, flash]);
      expect(basket.hasCashback, isTrue);
      expect(basket.cashbackCents, 20000);
      expect(basket.isNotEmpty, isTrue);
      expect(basket.withoutService('sv1').hasCashback, isFalse);
    });

    test('services survive the basket being saved and restored', () {
      const basket = TillBasket(name: 'Default', services: [cashback]);
      final back = TillBasket.fromStorageJson(basket.toStorageJson());
      expect(back.services.single.label, 'Cash withdrawal');
      expect(back.services.single.toServiceLine().toJson(), {
        'kind': 'cashback',
        'amount_cents': 20000,
        'quantity': 1,
        'variant': null,
      });
    });
  });
}
