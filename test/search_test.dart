// Searching escapes the open category, on the till and in the editor alike.
//
// A cashier with a queue is looking for one item and does not know which
// section it was filed under; somebody editing a menu is often looking for an
// item BECAUSE it is filed in the wrong section. A search confined to whatever
// category happened to be open would fail both, and would fail silently -
// returning nothing looks identical to the shop not selling the thing.
//
// The two surfaces reach that the opposite way round. The editor searches in
// place, replacing the list it is standing on. The till searches in a drawer
// over the grid, so the pane behind keeps the category somebody is mid-sale
// in - which is why the till has two lists here and the editor has one.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/features/catalogue/catalogue_controller.dart';
import 'package:upskale_manager/features/pos/pos_controller.dart';
import 'package:upskale_manager/features/stock/stock_controller.dart';
import 'package:upskale_manager/models/catalogue.dart';
import 'package:upskale_manager/models/stock.dart';

void main() {
  group('the till', () {
    // Search left the grid and became a drawer. The two lists are separate
    // now: openProducts is what the pane shows, searchResults is what the
    // drawer lists, and typing must not move the pane.
    test('the pane shows the open category', () {
      final state = PosState(menu: _menu, openCategoryId: 'sides');

      expect(state.openProducts.map((p) => p.name), ['Coleslaw', 'Chips']);
      expect(state.isSearching, isFalse);
    });

    test('typing does not move the pane out from under the cashier', () {
      // The regression this shape exists to prevent: search used to replace
      // openProducts, so looking something up slid the page, rewrote the
      // heading and lost the category somebody was mid-sale in.
      final state = PosState(
        menu: _menu,
        openCategoryId: 'sides',
        search: 'burger',
      );

      expect(state.openProducts.map((p) => p.name), ['Coleslaw', 'Chips']);
      expect(state.openTitle, 'Sides');
    });

    test('the drawer searches the whole menu, not the open category', () {
      final state = PosState(
        menu: _menu,
        openCategoryId: 'sides',
        search: 'burger',
      );

      // Burgers live in another category entirely. Finding them is the point.
      expect(state.searchResults.map((p) => p.name), ['Colonel Burger']);
    });

    test('matches anywhere in the name, not just the start', () {
      final state = PosState(menu: _menu, search: 'slaw');
      expect(state.searchResults.map((p) => p.name), ['Coleslaw']);
    });

    test('finds uncategorised items too', () {
      final state = PosState(menu: _menu, search: 'stray');
      expect(state.searchResults.map((p) => p.name), ['Stray Item']);
    });

    test('an empty box lists nothing', () {
      // A drawer opening onto the entire menu is a second menu, and not
      // scrolling one is the whole point of the drawer.
      final state = PosState(menu: _menu, openCategoryId: 'sides');
      expect(state.searchResults, isEmpty);
    });
  });

  group('the menu editor', () {
    test('searches the whole menu', () {
      final state = CatalogueState(
        menu: _menu,
        openCategoryId: 'sides',
        search: 'burger',
      );

      expect(state.openProducts.map((p) => p.name), ['Colonel Burger']);
    });

    test('calls a stray item uncategorised rather than nothing', () {
      final state = CatalogueState(menu: _menu, search: 'stray');
      expect(state.categoryNameOf(state.openProducts.single), 'Uncategorised');
    });
  });

  group('ingredients', () {
    final stock = StockState(
      ingredients: [
        _ingredient('Chicken breast', out: true),
        _ingredient('Coleslaw mix'),
        _ingredient('Chips'),
      ],
    );

    test('filters both lists', () {
      final searched = stock.copyWith(search: 'chi');

      // Chicken is out, so it stays in the attention list; chips are healthy.
      expect(searched.needsAttention.map((i) => i.name), ['Chicken breast']);
      expect(searched.healthy.map((i) => i.name), ['Chips']);
    });

    test('keeps out-of-stock first rather than flattening the list', () {
      // The ordering is what makes this screen worth reading. A search that
      // returned one flat list would bury the thing that has run out.
      final searched = stock.copyWith(search: 'c');
      expect(searched.needsAttention.first.name, 'Chicken breast');
    });

    test('tells an empty search apart from an empty store', () {
      expect(stock.copyWith(search: 'zzz').searchFoundNothing, isTrue);
      expect(stock.copyWith(search: 'chi').searchFoundNothing, isFalse);
      expect(
        const StockState(ingredients: [])
            .copyWith(search: 'zzz')
            .searchFoundNothing,
        isFalse,
        reason: 'a shop with no ingredients has not "found nothing"',
      );
    });
  });
}

final _menu = Menu.fromJson({
  'store': {'id': 's1', 'name': 'Shop', 'slug': 'shop', 'currency': 'ZAR'},
  'categories': [
    {
      'id': 'sides',
      'store_id': 's1',
      'name': 'Sides',
      'products': [_productJson('p1', 'Coleslaw'), _productJson('p2', 'Chips')],
    },
    {
      'id': 'burgers',
      'store_id': 's1',
      'name': 'Burgers',
      'products': [_productJson('p3', 'Colonel Burger')],
    },
  ],
  'uncategorised': [_productJson('p4', 'Stray Item')],
});

Map<String, dynamic> _productJson(String id, String name) => {
  'id': id,
  'store_id': 's1',
  'name': name,
  'price_cents': 1000,
  'is_available': true,
};

Ingredient _ingredient(String name, {bool out = false}) => Ingredient.fromJson({
  'id': name,
  'store_id': 's1',
  'name': name,
  'unit': 'g',
  'stock_quantity': out ? '0' : '500',
  'is_tracked': true,
  'used_by': <Map<String, dynamic>>[],
});
