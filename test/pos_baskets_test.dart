import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/backend/backend.dart';
import 'package:upskale_manager/features/pos/pos_controller.dart';
import 'package:upskale_manager/models/cart.dart';
import 'package:upskale_manager/models/catalogue.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

/// Parked baskets are how one till serves two people at once: somebody is sent
/// away to find their card while the next customer is rung up. Finishing a sale
/// must therefore touch exactly one basket — the one that was sold — and leave
/// every other park exactly as it was, lines and all.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  PosController build() => PosController(_OfflineBackend(), prefs, 'store-1');

  /// Opens a park and returns its (generated) name.
  String park(PosController pos) {
    pos.newBasket();
    return pos.state.activeName;
  }

  test('closing a park removes only that one', () {
    final pos = build();
    final first = park(pos);
    pos.addLine(product(id: 'chips', priceCents: 2000), 1, const []);
    final second = park(pos);
    pos.addLine(product(id: 'wings', priceCents: 5000), 2, const []);

    // `names` is the tab strip the cashier sees. The default is synthesised
    // into it rather than stored, so it is the honest thing to assert on.
    expect(
      pos.state.names,
      containsAll(<String>[TillBasket.defaultName, first, second]),
    );
    expect(pos.state.activeName, second);

    pos.closeActive();

    // Sold one is gone; the other park is untouched, and the till has fallen
    // back to somewhere the next sale can go.
    expect(pos.state.names, isNot(contains(second)));
    expect(pos.state.names, contains(first));
    expect(pos.state.baskets[first]!.lines, hasLength(1));
    expect(pos.state.activeName, TillBasket.defaultName);
  });

  test('closing the default empties it and keeps the parks', () {
    final pos = build();
    final parked = park(pos);
    pos.addLine(product(id: 'chips', priceCents: 2000), 1, const []);

    pos.switchBasket(TillBasket.defaultName);
    pos.addLine(product(id: 'coke', priceCents: 1500), 1, const []);

    pos.closeActive();

    // Emptied rather than removed: there has to be somewhere for the next sale
    // to go.
    expect(pos.state.names, contains(TillBasket.defaultName));
    expect(pos.state.active.lines, isEmpty);
    expect(pos.state.baskets[parked]!.lines, hasLength(1));
  });

  test('the surviving parks are what a restart reads back', () {
    final first = build();
    final kept = park(first);
    first.addLine(product(id: 'chips', priceCents: 2000), 1, const []);
    final sold = park(first);
    first.addLine(product(id: 'wings', priceCents: 5000), 2, const []);
    first.closeActive();

    // A fresh controller over the same storage, as a restart would build.
    final second = build();

    expect(second.state.names, contains(kept));
    expect(second.state.baskets[kept]!.lines, hasLength(1));
    expect(second.state.names, isNot(contains(sold)));
  });
}

/// A backend that reaches nothing.
///
/// The till falls back to its cached catalogue when the menu cannot be loaded,
/// and there is no cache here — which is fine: none of these tests need a menu,
/// only the baskets, and this keeps them off the network.
class _OfflineBackend implements Backend {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());

  // PosController subscribes to this in its constructor, unconditionally -
  // noSuchMethod would otherwise throw before `build()` ever returns. Empty
  // rather than a real stream: these tests are entirely offline, and nothing
  // here ever needs the till to notice a menu change.
  @override
  Stream<MenuChangedEvent> menuEvents(String storeId) =>
      const Stream<MenuChangedEvent>.empty();
}
