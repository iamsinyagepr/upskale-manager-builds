import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/backend/api_exception.dart';
import 'package:upskale_manager/core/backend/demo/demo_backend.dart';
import 'package:upskale_manager/features/catalogue/catalogue_controller.dart';
import 'package:upskale_manager/models/catalogue.dart';
import 'package:upskale_manager/features/catalogue/menu_source.dart';

/// Option groups belong to the store, not to the product.
///
/// Everything worth testing here follows from that one sentence: a group edited
/// once changes every product that asks it, deleting one removes it everywhere,
/// and attaching is a whole-list write because the order of the questions is
/// part of the answer.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storeId = '38a7262c-1111-4a1a-9f01-000000000001';

  late DemoBackend backend;
  late CatalogueController controller;

  setUp(() async {
    backend = DemoBackend();
    controller = CatalogueController(StoreMenuSource(backend, storeId, ''));
    while (controller.state.loading) {
      await Future<void>.delayed(Duration.zero);
    }
  });

  tearDown(() {
    controller.dispose();
    backend.dispose();
  });

  Product firstWithGroups() {
    for (final p in controller.state.menu!.allProducts) {
      if (p.addonGroups.isNotEmpty) return p;
    }
    fail('the fixture has no product with option groups');
  }

  Product byId(String id) {
    for (final p in controller.state.menu!.allProducts) {
      if (p.id == id) return p;
    }
    fail('product $id is gone');
  }

  test('the library lists the store own groups', () async {
    final groups = await controller.addonGroups();
    expect(groups, isNotEmpty);
    for (final g in groups) {
      expect(g.storeId, storeId);
    }
  });

  test('one group with its options resolves by id', () async {
    final attached = firstWithGroups().addonGroups.first;
    final resolved = await controller.addonGroup(attached.id);
    expect(resolved.id, attached.id);
    expect(resolved.name, attached.name);
  });

  test('renaming a group renames it on every product that asks it', () async {
    final product = firstWithGroups();
    final group = product.addonGroups.first;

    // How many products share this group before the edit. If the fixture only
    // ever attaches a group to one product this still passes, but the count is
    // what makes the claim meaningful.
    final sharers = [
      for (final p in controller.state.menu!.allProducts)
        if (p.addonGroups.any((g) => g.id == group.id)) p.id,
    ];

    await controller.updateAddonGroup(group.id, {'name': 'Renamed'});

    for (final id in sharers) {
      final groups = byId(id).addonGroups;
      expect(
        groups.firstWhere((g) => g.id == group.id).name,
        'Renamed',
        reason: 'product $id still shows the old name',
      );
    }
  });

  test('a new group starts optional, so it cannot gate a cart', () async {
    final group = await controller.createAddonGroup({
      'name': 'Sauce',
      'min_select': 0,
      'max_select': 1,
      'is_active': true,
    });

    expect(group.minSelect, 0);
    expect(group.isRequired, isFalse);
    expect(group.options, isEmpty);

    final library = await controller.addonGroups();
    expect(library.map((g) => g.id), contains(group.id));
  });

  test('an option keeps a negative delta', () async {
    final group = await controller.createAddonGroup({
      'name': 'Leave out',
      'min_select': 0,
      'max_select': 1,
    });

    // "No pepper, −R5" is a real record. Clamping this to zero silently
    // overcharges for a thing the customer asked to have removed.
    final addon = await controller.createAddon(group.id, {
      'name': 'No cheese',
      'price_delta_cents': -500,
    });

    expect(addon.priceDeltaCents, -500);
    final resolved = await controller.addonGroup(group.id);
    expect(resolved.options.single.priceDeltaCents, -500);
  });

  test('marking an option sold out does not remove it', () async {
    final group = await controller.createAddonGroup({'name': 'Size'});
    await controller.createAddon(group.id, {'name': 'Large'});
    final large = (await controller.addonGroup(group.id)).options.single;

    await controller.updateAddon(large.id, {'is_available': false});

    final after = await controller.addonGroup(group.id);
    expect(after.options, hasLength(1));
    expect(after.options.single.isAvailable, isFalse);
  });

  test('attaching replaces the whole list, in order', () async {
    final product = firstWithGroups();
    final a = await controller.createAddonGroup({'name': 'First'});
    final b = await controller.createAddonGroup({'name': 'Second'});

    await controller.setProductAddonGroups(product.id, [b.id, a.id]);

    expect(
      byId(product.id).addonGroups.map((g) => g.id),
      [b.id, a.id],
      reason: 'the order questions are asked in is the order they were set',
    );
  });

  test('deleting a group detaches it from every product', () async {
    final product = firstWithGroups();
    final group = await controller.createAddonGroup({'name': 'Doomed'});
    await controller.setProductAddonGroups(product.id, [group.id]);
    expect(byId(product.id).addonGroups, hasLength(1));

    await controller.deleteAddonGroup(group.id);

    expect(byId(product.id).addonGroups, isEmpty);
    expect(
      (await controller.addonGroups()).map((g) => g.id),
      isNot(contains(group.id)),
    );
  });

  test('a group that is not there is a 404, not an empty group', () async {
    await expectLater(
      controller.addonGroup('00000000-0000-0000-0000-000000000000'),
      throwsA(isA<ApiException>().having((e) => e.isNotFound, 'isNotFound', true)),
    );
  });
}
