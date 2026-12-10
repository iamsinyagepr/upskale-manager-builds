import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/pricing.dart';
import 'package:upskale_manager/models/cart.dart';
import 'package:upskale_manager/models/order.dart';

import 'fixtures.dart';

void main() {
  group('the POS markup decision', () {
    final burger = product(priceCents: 5000, displayPriceCents: 5650);

    test('an app order is charged the display price', () {
      expect(unitPriceCents(burger, OrderChannel.app), 5650);
    });

    test('a till sale is charged what the merchant charges', () {
      // The decision, in one assertion: a walk-in was brokered by nobody, so
      // it carries no platform markup.
      expect(unitPriceCents(burger, OrderChannel.pos), 5000);
    });

    test('the same item genuinely rings up cheaper at the till', () {
      // Not a bug. Anybody comparing a receipt against an app screen will see
      // this difference, and it is the intended consequence of zero-rating.
      expect(
        unitPriceCents(burger, OrderChannel.pos),
        lessThan(unitPriceCents(burger, OrderChannel.app)),
      );
    });

    test('a line total follows the channel', () {
      final line = CartLine(id: 'l1', product: burger, quantity: 2);
      expect(lineTotal(line, OrderChannel.app), 11300);
      expect(lineTotal(line, OrderChannel.pos), 10000);
    });
  });

  group('option totals', () {
    test('sum flat options', () {
      final large = addon(id: 'a1', priceDeltaCents: 800);
      final cheese = addon(id: 'a2', priceDeltaCents: 450);
      expect(
        optionsTotal([
          SelectedOption(option: large),
          SelectedOption(option: cheese),
        ]),
        1250,
      );
    });

    test('multiply by the option quantity', () {
      final extra = addon(priceDeltaCents: 450, maxQuantity: 5);
      expect(optionsTotal([SelectedOption(option: extra, quantity: 3)]), 1350);
    });

    test('count nested selections', () {
      // A drink chosen inside "Which drink?" contributes on top of the option
      // that revealed it.
      final coke = addon(id: 'coke', groupId: 'drinks', priceDeltaCents: 1500);
      final addDrink = addon(
        id: 'add-drink',
        priceDeltaCents: 500,
        childGroup: optionGroup(id: 'drinks', name: 'Which drink?', minSelect: 1),
      );

      expect(
        optionsTotal([
          SelectedOption(
            option: addDrink,
            children: [SelectedOption(option: coke)],
          ),
        ]),
        2000,
      );
    });

    test('may be negative and are not clamped', () {
      // "No pepper, −50" is a real record, and it legitimately reduces a line.
      final noPepper = addon(name: 'No pepper', priceDeltaCents: -50);
      expect(optionsTotal([SelectedOption(option: noPepper)]), -50);
    });
  });

  group('line totals', () {
    test('are floored at zero, matching the schema', () {
      final free = product(priceCents: 100, displayPriceCents: 100);
      final bigDiscount = addon(priceDeltaCents: -5000);
      final line = CartLine(
        id: 'l1',
        product: free,
        quantity: 1,
        selected: [SelectedOption(option: bigDiscount)],
      );
      expect(lineTotal(line, OrderChannel.pos), 0);
    });

    test('the floor applies to the line, never to the option sum', () {
      // A −50 inside a R100 item is a R99,50 item, not a R100 one.
      final burger = product(priceCents: 10000, displayPriceCents: 10000);
      final noPepper = addon(priceDeltaCents: -50);
      final line = CartLine(
        id: 'l1',
        product: burger,
        quantity: 1,
        selected: [SelectedOption(option: noPepper)],
      );
      expect(lineTotal(line, OrderChannel.pos), 9950);
    });
  });

  group('order total', () {
    test('adds everything and subtracts the discount', () {
      expect(
        orderTotal(
          subtotalCents: 10000,
          deliveryFeeCents: 3000,
          taxCents: 100,
          discountCents: 500,
          tipCents: 200,
        ),
        12800,
      );
    });

    test('never goes below zero', () {
      expect(orderTotal(subtotalCents: 100, discountCents: 5000), 0);
    });
  });

  group('delivery fee', () {
    final s = store();

    test('falls back to the flat fee when there is no distance', () {
      // Four of the twenty-six live stores carry no coordinates at all, so a
      // null distance is an ordinary outcome rather than a failure.
      expect(storeDeliveryFeeFor(s, null), 3000);
    });

    test('bills a whole kilometre for a short hop', () {
      // 0.2km × 1.3 ceils to 1. Erring toward the person doing the driving.
      expect(billableKm(0.2), 1);
    });

    test('applies the road correction before ceiling', () {
      // 3km of crow-flies is 3.9km of road, which bills as 4.
      expect(billableKm(3), 4);
    });

    test('clamps to the minimum on a very short delivery', () {
      // base 3000 + 1 × 1200 = 4200, above the 3000 minimum.
      expect(storeDeliveryFeeFor(s, 0.2), 4200);
    });

    test('clamps to the maximum on a long one', () {
      // base 3000 + 20 × 1200 = 27000, capped at 12000.
      expect(storeDeliveryFeeFor(s, 15), 12000);
    });

    test('an uncapped store is not capped', () {
      final uncapped = store(maxFeeCents: null);
      expect(storeDeliveryFeeFor(uncapped, 15), 3000 + 20 * 1200);
    });

    test('haversine agrees with a known distance', () {
      // The Galitos Caltex store to the Alpheus Malivha delivery address, both
      // straight off the live data in MANAGER_APP.md: 4,17km as the crow flies,
      // which the road factor turns into a 6km billable trip.
      final km = haversineKm(-22.977764, 30.456729, -22.951288, 30.48555);
      expect(km, closeTo(4.17, 0.01));
      expect(billableKm(km), 6);
    });

    test('an unknown distance never refuses an order', () {
      // A store would happily take it; the app must not decide otherwise on
      // the strength of a missing coordinate.
      expect(outOfDeliveryRange(s, null), isFalse);
    });

    test('range is measured on the road distance, like the fee', () {
      // 12km straight line is 15.6km of road, past a 15km radius.
      expect(outOfDeliveryRange(s, 12), isTrue);
      expect(outOfDeliveryRange(s, 11), isFalse);
    });

    test('a store with no radius delivers anywhere', () {
      expect(outOfDeliveryRange(store(radiusKm: null), 500), isFalse);
    });

    test('formats a distance with a comma, like the money', () {
      expect(formatDistanceKm(3.42), '3,4 km');
    });
  });

  group('option group rules', () {
    test('a skippable group is satisfied by nothing', () {
      final g = optionGroup(minSelect: 0, maxSelect: 2);
      expect(groupSatisfied(g, const []), isTrue);
    });

    test('a required group is not', () {
      final g = optionGroup(minSelect: 1, maxSelect: 1);
      expect(groupSatisfied(g, const []), isFalse);
    });

    test('too many selections fail', () {
      final one = addon(id: 'a1');
      final two = addon(id: 'a2');
      final g = optionGroup(minSelect: 0, maxSelect: 1, options: [one, two]);
      expect(
        groupSatisfied(
          g,
          [SelectedOption(option: one), SelectedOption(option: two)],
        ),
        isFalse,
      );
    });

    test('an option quantity beyond its maximum fails', () {
      final repeatable = addon(maxQuantity: 2);
      final g = optionGroup(minSelect: 0, maxSelect: 1, options: [repeatable]);
      expect(
        groupSatisfied(g, [SelectedOption(option: repeatable, quantity: 3)]),
        isFalse,
      );
    });

    test('a required nested group blocks the whole item', () {
      // Choosing "Add a drink" makes "Which drink?" required, so the button
      // must go back to disabled until a drink is picked. Checking only the
      // top level is the bug that ships the first time a vendor marks a group
      // required.
      final drinks = optionGroup(id: 'drinks', name: 'Which drink?', minSelect: 1);
      final addDrink =
          addon(id: 'add-drink', groupId: 'extras', childGroup: drinks);
      final extras = optionGroup(
        id: 'extras',
        minSelect: 1,
        maxSelect: 1,
        options: [addDrink],
      );
      final meal = product(groups: [extras]);

      final chosen = [SelectedOption(option: addDrink)];
      expect(selectionComplete(meal, chosen), isFalse);
      expect(unsatisfiedGroupNames(meal, chosen), contains('Which drink?'));

      final coke = addon(id: 'coke', groupId: 'drinks');
      final answered = [
        SelectedOption(
          option: addDrink,
          children: [SelectedOption(option: coke)],
        ),
      ];
      expect(selectionComplete(meal, answered), isTrue);
    });

    test('an unresolved child group counts as incomplete', () {
      // The menu stopped resolving below the nesting limit. Treating the gap
      // as answered would let a silently-dropped question through.
      final unresolved = addon(id: 'a1', childGroupId: 'deep-group');
      final g = optionGroup(minSelect: 1, maxSelect: 1, options: [unresolved]);
      final p = product(groups: [g]);

      expect(unresolved.hasUnresolvedChild, isTrue);
      expect(
        selectionComplete(p, [SelectedOption(option: unresolved)]),
        isFalse,
      );
    });
  });

  group('default selections', () {
    test('pre-select the defaults', () {
      final small = addon(id: 'small', name: 'Small', isDefault: true);
      final large = addon(id: 'large', name: 'Large', priceDeltaCents: 800);
      final g = optionGroup(minSelect: 1, maxSelect: 1, options: [small, large]);
      final p = product(groups: [g]);

      final defaults = defaultSelections(p);
      expect(defaults, hasLength(1));
      expect(defaults.single.option.id, 'small');
    });

    test('a required group with NO default is left unanswered', () {
      // The rule the customer app depends on. Auto-selecting the first option
      // would quietly change what is charged, since options carry deltas.
      final small = addon(id: 'small', name: 'Small');
      final large = addon(id: 'large', name: 'Large', priceDeltaCents: 800);
      final g = optionGroup(minSelect: 1, maxSelect: 1, options: [small, large]);
      final p = product(groups: [g]);

      expect(defaultSelections(p), isEmpty);
      expect(selectionComplete(p, defaultSelections(p)), isFalse);
    });

    test('an unavailable default is not selected', () {
      final soldOut = addon(id: 'x', isDefault: true, isAvailable: false);
      final g = optionGroup(minSelect: 0, maxSelect: 1, options: [soldOut]);
      expect(defaultSelections(product(groups: [g])), isEmpty);
    });

    test('never take more defaults than the group allows', () {
      final a = addon(id: 'a', isDefault: true);
      final b = addon(id: 'b', isDefault: true);
      final g = optionGroup(minSelect: 0, maxSelect: 1, options: [a, b]);
      expect(defaultSelections(product(groups: [g])), hasLength(1));
    });
  });
}
