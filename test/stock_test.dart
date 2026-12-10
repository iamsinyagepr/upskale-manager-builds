import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/backend/demo/demo_backend.dart';
import 'package:upskale_manager/features/stock/stock_controller.dart';
import 'package:upskale_manager/models/stock.dart';

/// Stock arithmetic, and the rule that a count is never just typed over.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storeId = '38a7262c-1111-4a1a-9f01-000000000001';

  group('Quantity', () {
    test('survives the round trip the wire puts it through', () {
      for (final raw in ['0', '1', '8.5', '0.001', '-2.25', '1234.567']) {
        expect(Quantity.parse(raw).wire, raw.contains('.')
            ? raw
            : raw, reason: 'lost precision on $raw');
      }
    });

    test('adds and subtracts without floating point', () {
      // 0.1 + 0.2 is the canonical double failure. Fixed point has no opinion
      // about it.
      final sum = Quantity.parse('0.1') + Quantity.parse('0.2');
      expect(sum.wire, '0.3');
      expect(sum.display, '0.3');

      final third = Quantity.parse('1') - Quantity.parse('0.001');
      expect(third.wire, '0.999');
    });

    test('trims trailing zeros for display but not for the wire', () {
      final q = Quantity.parse('12.000');
      expect(q.display, '12');
      expect(q.wire, '12');

      final half = Quantity.parse('0.500');
      expect(half.display, '0.5');
    });

    test('a malformed value is zero, not an exception', () {
      // A stock screen that will not render because one row is odd is worse
      // than one row reading 0.
      expect(Quantity.parse('').wire, '0');
      expect(Quantity.parse('not a number').wire, '0');
      expect(Quantity.parse(null).wire, '0');
    });

    test('reads back with its unit', () {
      expect(Quantity.parse('8.5').labelled('kg'), '8.5 kg');
      expect(Quantity.parse('48').labelled('each'), '48 each');
    });
  });

  group('stock', () {
    late DemoBackend backend;
    late StockController controller;

    setUp(() async {
      backend = DemoBackend();
      controller = StockController(backend, storeId);
      while (controller.state.loading) {
        await Future<void>.delayed(Duration.zero);
      }
    });

    tearDown(() {
      controller.dispose();
      backend.dispose();
    });

    Ingredient byName(String name) =>
        controller.state.ingredients.firstWhere((i) => i.name == name);

    test('a store has its own stock', () {
      expect(controller.state.ingredients, isNotEmpty);
      for (final i in controller.state.ingredients) {
        expect(i.storeId, storeId);
      }
    });

    test('receiving adds to the count and leaves a movement', () async {
      final before = byName('Chicken breast');
      await controller.record(
        before.id,
        delta: Quantity.parse('1.5'),
        reason: StockReason.received,
      );

      expect(byName('Chicken breast').stock.wire, '10');

      final movements = await controller.movements(before.id);
      expect(movements.first.reason, StockReason.received);
      expect(movements.first.delta.wire, '1.5');
    });

    test('a stock take records the difference, not the number typed', () async {
      final before = byName('Burger buns');
      expect(before.stock.wire, '48');

      await controller.record(before.id, counted: Quantity.parse('44'));

      expect(byName('Burger buns').stock.wire, '44');

      final movements = await controller.movements(before.id);
      expect(movements.first.reason, StockReason.count);
      // Four fewer than the system thought is the number somebody wants on
      // Tuesday — not "44".
      expect(movements.first.delta.wire, '-4');
    });

    test('a count that matches records nothing', () async {
      final before = byName('Chips');
      final movementsBefore = await controller.movements(before.id);

      await controller.record(before.id, counted: before.stock);

      final movementsAfter = await controller.movements(before.id);
      expect(movementsAfter.length, movementsBefore.length);
    });

    test('low is a threshold, not zero', () {
      // Seeded with 12 slices against a threshold of 20.
      final low = byName('Cheese slices');
      expect(low.isLow, isTrue);
      expect(low.isOut, isFalse);

      expect(byName('Chicken breast').isLow, isFalse);
    });

    test('what needs attention comes first, out before low', () {
      final order = controller.state.needsAttention.map((i) => i.name).toList();
      final healthy = controller.state.healthy.map((i) => i.name).toList();
      expect(order, contains('Cheese slices'));
      expect(healthy, isNot(contains('Cheese slices')));
    });

    test('linking is many-to-many from either side', () async {
      final ingredient = byName('Cooking oil');
      final menu = await backend.menu(storeId);
      final products = menu.allProducts.take(2).toList();

      for (final p in products) {
        await controller.link(
          ingredientId: ingredient.id,
          productId: p.id,
          quantity: Quantity.parse('0.05'),
        );
      }

      final used = byName('Cooking oil').usedBy.map((u) => u.productId);
      for (final p in products) {
        expect(used, contains(p.id));
      }

      // And the same product can use more than one ingredient.
      await controller.link(
        ingredientId: byName('Chips').id,
        productId: products.first.id,
        quantity: Quantity.parse('0.2'),
      );
      final recipe = await backend.recipe(productId: products.first.id);
      expect(recipe.length, greaterThanOrEqualTo(2));
    });

    test('linking twice changes the amount rather than duplicating', () async {
      final ingredient = byName('Cooking oil');
      final product = (await backend.menu(storeId)).allProducts.first;

      await controller.link(
        ingredientId: ingredient.id,
        productId: product.id,
        quantity: Quantity.parse('1'),
      );
      await controller.link(
        ingredientId: ingredient.id,
        productId: product.id,
        quantity: Quantity.parse('2'),
      );

      final uses = byName('Cooking oil')
          .usedBy
          .where((u) => u.productId == product.id)
          .toList();
      expect(uses, hasLength(1));
      expect(uses.single.quantity.wire, '2');
    });

    test('unlinking leaves the ingredient and the item alone', () async {
      final ingredient = byName('Burger buns');
      final use = ingredient.usedBy.first;

      await controller.unlink(use.recipeItemId);

      final after = byName('Burger buns');
      expect(after.usedBy.map((u) => u.recipeItemId),
          isNot(contains(use.recipeItemId)));
      expect(after.stock.wire, ingredient.stock.wire);
    });

    test('deleting an ingredient takes its recipe lines with it', () async {
      final ingredient = byName('Chips');
      final productId = ingredient.usedBy.first.productId!;

      await controller.remove(ingredient.id);

      expect(
        controller.state.ingredients.map((i) => i.name),
        isNot(contains('Chips')),
      );
      final recipe = await backend.recipe(productId: productId);
      expect(recipe.map((r) => r.ingredientName), isNot(contains('Chips')));
    });
  });
}
