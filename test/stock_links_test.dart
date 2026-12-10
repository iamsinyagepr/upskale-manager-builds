// Counting an ingredient must not unlink it from the items that use it.
//
// Every endpoint except the list returns an ingredient with no `used_by` - the
// list runs a second query to fill it in, the others do not. The stock screen
// wrote the reply from a count straight into a list built by the list endpoint,
// which emptied the links: an ingredient appeared to unlink itself from every
// recipe the moment somebody adjusted its count.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/models/stock.dart';

void main() {
  test('a counted ingredient keeps the recipes that use it', () {
    final onScreen = _ingredient(stock: '5', uses: const ['Burger', 'Wrap']);

    // What the count endpoint hands back: the new quantity, no links.
    final fromServer = _ingredient(stock: '3', uses: const []);

    final merged = fromServer.keeping(onScreen.usedBy);

    expect(merged.stock.toString(), fromServer.stock.toString());
    expect(merged.usedBy.map((u) => u.name), ['Burger', 'Wrap']);
  });

  test('the reply still wins on everything it does carry', () {
    // The point is preserving what the server omitted, not overriding what it
    // said. A merge that kept the old count would be a worse bug than the one
    // it replaced: the screen would show a number the server disagrees with.
    final onScreen = _ingredient(stock: '5', uses: const ['Burger']);
    final fromServer = _ingredient(stock: '3', uses: const []);

    expect(fromServer.keeping(onScreen.usedBy).stock, fromServer.stock);
  });

  test('an ingredient nothing uses stays that way', () {
    final onScreen = _ingredient(stock: '5', uses: const []);
    final fromServer = _ingredient(stock: '9', uses: const []);

    expect(fromServer.keeping(onScreen.usedBy).usedBy, isEmpty);
  });
}

Ingredient _ingredient({required String stock, required List<String> uses}) =>
    Ingredient.fromJson({
      'id': 'i1',
      'store_id': 's1',
      'name': 'Chicken breast',
      'unit': 'g',
      'stock_quantity': stock,
      'is_tracked': true,
      'used_by': [
        for (final (i, name) in uses.indexed)
          {
            'id': 'r$i',
            'name': name,
            'quantity': '150',
            'product_id': 'p$i',
          },
      ],
    });
