// Stock is the owner's, not the counter's.
//
// It was a third tab in the menu editor, which put an ingredient count in
// front of every cashier who can edit a menu. A count is the shop's money
// sitting on a shelf, and the way it goes wrong is not malice - it is a busy
// person typing a plausible number to make a screen stop complaining. Once it
// is wrong nothing downstream can tell: a count has no receipt to check it
// against, only the shelf.
//
// So refilling, linking a recipe and reading the usage all moved behind the
// superuser grant. They are one authority in three shapes, and the third is
// what would have caught the first two.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/features/admin/admin_controller.dart';
import 'package:upskale_manager/features/catalogue/catalogue_screen.dart';

void main() {
  test('the menu editor no longer carries stock', () {
    // The regression this replaces: MenuTab.stock, reachable by anybody the
    // shop lets edit a burger.
    expect(MenuTab.values.map((t) => t.label), ['Items', 'Options']);
  });

  test('admin carries it instead', () {
    expect(AdminPane.values, contains(AdminPane.stock));
    expect(AdminPane.stock.label, 'Stock');
  });

  test('and only a superuser is offered it', () {
    expect(AdminPane.stock.isSuperuserOnly, isTrue);
  });

  test('nothing else is restricted, so the flag stays meaningful', () {
    // If this ever fails it is because a pane was hidden from ordinary
    // administrators without anybody saying why - which is worth a sentence in
    // the enum rather than a silent second exception.
    final restricted = [
      for (final pane in AdminPane.values)
        if (pane.isSuperuserOnly) pane,
    ];

    expect(restricted, [AdminPane.stock]);
  });
}
