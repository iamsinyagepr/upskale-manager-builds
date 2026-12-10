import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/backend/api_exception.dart';
import 'package:upskale_manager/core/backend/demo/demo_backend.dart';
import 'package:upskale_manager/features/catalogue/catalogue_controller.dart';
import 'package:upskale_manager/models/catalogue.dart';
import 'package:upskale_manager/features/catalogue/menu_source.dart';

/// Exercised against [DemoBackend] rather than a hand-written stub, so the
/// fixture parsing and the menu tree walking are under test alongside the
/// controller. A stub that returns exactly what the controller expects tests
/// only that the controller agrees with itself.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storeId = '38a7262c-1111-4a1a-9f01-000000000001';

  late DemoBackend backend;
  late CatalogueController controller;

  setUp(() async {
    backend = DemoBackend();
    controller = CatalogueController(StoreMenuSource(backend, storeId, ''));
    // The constructor kicks off the load; wait for it to land.
    while (controller.state.loading) {
      await Future<void>.delayed(Duration.zero);
    }
  });

  tearDown(() {
    controller.dispose();
    backend.dispose();
  });

  test('loads the whole catalogue in one call', () {
    final menu = controller.state.menu;
    expect(menu, isNotNull);
    expect(menu!.categories, isNotEmpty);
    expect(controller.state.error, isNull);
  });

  test('an empty category is still listed', () {
    // The customer app hides these — an empty heading is not worth a scroll —
    // but this is the screen where somebody fills them, so hiding them here
    // would hide the work.
    final menu = controller.state.menu!;
    expect(
      menu.categories.any((c) => c.products.isEmpty),
      isTrue,
      reason: 'the fixture has a deliberately empty category',
    );
    expect(menu.visibleCategories.length, lessThan(menu.categories.length));
  });

  test('the uncategorised bucket is reachable', () {
    // Absent from the JSON when empty, and invisible to anything that only
    // walks `categories`.
    expect(controller.state.menu!.uncategorised, isNotEmpty);

    controller.openCategory(CatalogueState.uncategorisedId);
    expect(controller.state.showingUncategorised, isTrue);
    expect(controller.state.openProducts, isNotEmpty);
    expect(controller.state.openTitle, 'Uncategorised');
  });

  group('availability', () {
    test('toggles and comes back changed', () async {
      final product = _firstAvailable(controller.state.menu!);
      await controller.toggleAvailability(product);

      expect(_find(controller.state.menu!, product.id).isAvailable, isFalse);

      await controller.toggleAvailability(
        _find(controller.state.menu!, product.id),
      );
      expect(_find(controller.state.menu!, product.id).isAvailable, isTrue);
    });

    test('applies before the round trip finishes', () async {
      final product = _firstAvailable(controller.state.menu!);

      final pending = controller.toggleAvailability(product);
      // Not awaited yet: the tile must already show the new state, because a
      // tile that waits for a round trip gets tapped a second time.
      expect(_find(controller.state.menu!, product.id).isAvailable, isFalse);

      await pending;
      expect(_find(controller.state.menu!, product.id).isAvailable, isFalse);
    });

    test('a second tap while one is in flight is ignored', () async {
      final product = _firstAvailable(controller.state.menu!);

      final first = controller.toggleAvailability(product);
      // Same product, same instance: without the busy guard this would flip it
      // back and leave the tile disagreeing with the server.
      await controller.toggleAvailability(product);
      await first;

      expect(_find(controller.state.menu!, product.id).isAvailable, isFalse);
    });

    test('puts it back when the server refuses', () async {
      final missing = Product.fromJson({
        'id': 'no-such-product',
        'store_id': storeId,
        'name': 'Ghost',
        'price_cents': 1000,
        'is_available': true,
      });

      await expectLater(
        controller.toggleAvailability(missing),
        throwsA(isA<ApiException>()),
      );
      // Nothing was optimistically left behind in the tree.
      expect(
        () => _find(controller.state.menu!, 'no-such-product'),
        throwsStateError,
      );
    });
  });

  group('lifecycle', () {
    // A backgrounded phone's SSE connection can die silently — no onError,
    // no onDone, just nothing arriving — so resuming has to force a reload
    // itself rather than trust the feed to notice on its own.
    test('resuming reloads the menu', () {
      expect(controller.state.loading, isFalse);

      controller.didChangeAppLifecycleState(AppLifecycleState.resumed);

      // load() flips this synchronously before its first await, so a
      // resume has to trigger it eagerly, not merely schedule it for later.
      expect(controller.state.loading, isTrue);
    });

    test('other lifecycle changes do not reload', () {
      controller.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(controller.state.loading, isFalse);

      controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect(controller.state.loading, isFalse);
    });
  });

  group('edits', () {
    test('a price change moves the app price with it', () async {
      final product = _firstAvailable(controller.state.menu!);
      await controller.updateProduct(product.id, {'price_cents': 10000});

      final updated = _find(controller.state.menu!, product.id);
      expect(updated.priceCents, 10000);
      // The markup is applied server-side; the client never re-applies it.
      expect(updated.displayPriceCents, greaterThan(updated.priceCents));
    });

    test('an empty change set is not sent at all', () async {
      final product = _firstAvailable(controller.state.menu!);
      await controller.updateProduct(product.id, const {});
      expect(_find(controller.state.menu!, product.id).name, product.name);
    });

    test('option groups survive a round trip through a patch', () async {
      // The write payloads carry no addon groups, so a naive re-parse drops
      // them and the item sheet loses its questions.
      final withGroups = controller.state.menu!.allProducts
          .firstWhere((p) => p.addonGroups.isNotEmpty);

      await controller.updateProduct(withGroups.id, {'name': 'Renamed'});

      final updated = _find(controller.state.menu!, withGroups.id);
      expect(updated.name, 'Renamed');
      expect(updated.addonGroups, hasLength(withGroups.addonGroups.length));
    });

    test('adding a category makes it appear', () async {
      final before = controller.state.menu!.categories.length;
      await controller.createCategory('Puddings');

      final categories = controller.state.menu!.categories;
      expect(categories, hasLength(before + 1));
      expect(categories.map((c) => c.category.name), contains('Puddings'));
    });

    test('deleting the open category closes the pane', () async {
      final category = controller.state.menu!.categories.first.category;
      controller.openCategory(category.id);
      expect(controller.state.openCategoryId, category.id);

      await controller.deleteCategory(category.id);
      expect(controller.state.openCategoryId, isNull);
    });
  });
}

Product _firstAvailable(Menu menu) =>
    menu.allProducts.firstWhere((p) => p.isAvailable);

Product _find(Menu menu, String id) =>
    menu.allProducts.firstWhere((p) => p.id == id);
