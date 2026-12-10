// Upskale Manager, Kitchen, Coordinator and Driver are one codebase built four
// times.
//
// The split is only a split if each app shows its own job and nothing else -
// and a device set up for a job before the split must not open the manager
// app on a surface it no longer has. These pin every edition, without
// touching what the server grants.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/config/app_config.dart';
import 'package:upskale_manager/core/edition.dart';
import 'package:upskale_manager/features/shell/app_mode.dart';
import 'package:upskale_manager/models/roles.dart';

Roles _roles({List<String> stores = const [], bool driver = false}) => Roles(
  user: const UserProfile(id: 'u1', isAnonymous: false),
  stores: [
    for (final (i, role) in stores.indexed)
      StaffMembership(
        storeId: 's$i',
        name: 'Shop $i',
        slug: 'shop-$i',
        role: role,
      ),
  ],
  driver: driver
      ? const DriverIdentity(id: 'd1', name: 'Thabo', status: 'available')
      : null,
);

void main() {
  test('the flavor names the edition, and no flavor is the manager app', () {
    expect(AppEdition.fromFlavor('driver'), AppEdition.driver);
    expect(AppEdition.fromFlavor('kitchen'), AppEdition.kitchen);
    expect(AppEdition.fromFlavor('coordinator'), AppEdition.coordinator);
    expect(AppEdition.fromFlavor('manager'), AppEdition.manager);
    expect(AppEdition.fromFlavor(null), AppEdition.manager);
  });

  group('the manager app', () {
    const edition = AppEdition.manager;

    test('never offers driving, even to a driver', () {
      final both = _roles(stores: ['staff'], driver: true);
      expect(AppMode.driver.availableTo(both, edition: edition), isFalse);
      expect(resolveMode(null, both, edition: edition), AppMode.staff);
    });

    test('offers a counter or a manager device at setup, nothing else', () {
      expect(DeviceRole.offeredIn(edition), [
        DeviceRole.counter,
        DeviceRole.manager,
      ]);
    });

    test('never offers the kitchen or coordinating, even to those roles', () {
      final all = _roles(stores: ['staff', 'kitchen', 'coordinator']);
      expect(AppMode.kitchen.availableTo(all, edition: edition), isFalse);
      expect(AppMode.coordinator.availableTo(all, edition: edition), isFalse);
      expect(resolveMode(null, all, edition: edition), AppMode.staff);
    });

    test('sends a pre-split kitchen screen back to the setup question', () {
      const old = AppConfig(
        baseUrl: 'https://example.test',
        deviceRole: DeviceRole.kitchen,
        storeId: 's1',
      );
      expect(old.forEdition(edition).deviceRole, isNull);
      expect(old.forEdition(edition).storeId, isNull);
    });

    test('sends a pre-split driver phone back to the setup question', () {
      const old = AppConfig(
        baseUrl: 'https://example.test',
        deviceRole: DeviceRole.driver,
      );
      expect(old.forEdition(edition).deviceRole, isNull);
    });

    test('leaves every other device alone', () {
      const till = AppConfig(
        baseUrl: 'https://example.test',
        deviceRole: DeviceRole.counter,
        storeId: 's1',
      );
      expect(till.forEdition(edition).deviceRole, DeviceRole.counter);
      expect(till.forEdition(edition).storeId, 's1');
    });
  });

  group('the driver app', () {
    const edition = AppEdition.driver;

    test('offers driving and nothing else', () {
      final both = _roles(stores: ['staff', 'kitchen'], driver: true);
      for (final mode in AppMode.values) {
        expect(
          mode.availableTo(both, edition: edition),
          mode == AppMode.driver,
          reason: '$mode',
        );
      }
      // One mode is not a question, so the chooser never shows.
      expect(resolveMode(null, both, edition: edition), AppMode.driver);
    });

    test('is always a driver phone, and so never asks', () {
      const fresh = AppConfig(baseUrl: 'https://example.test');
      final pinned = fresh.forEdition(edition);
      expect(pinned.deviceRole, DeviceRole.driver);
      expect(pinned.isConfigured, isTrue);
      expect(DeviceRole.offeredIn(edition), [DeviceRole.driver]);
    });

    test('has nothing for a till-only account, which belongs elsewhere', () {
      final till = _roles(stores: ['staff']);
      expect(resolveMode(null, till, edition: edition), isNull);
      expect(AppMode.staff.grantedTo(till), isTrue);
      expect(AppMode.staff.inEdition(edition), isFalse);
    });
  });

  for (final (edition, role, mode, storeRole) in [
    (AppEdition.kitchen, DeviceRole.kitchen, AppMode.kitchen, 'kitchen'),
    (
      AppEdition.coordinator,
      DeviceRole.coordinator,
      AppMode.coordinator,
      'coordinator',
    ),
  ]) {
    group(edition.title, () {
      test('offers its own job and nothing else', () {
        final all = _roles(
          stores: ['staff', 'kitchen', 'coordinator'],
          driver: true,
        );
        for (final other in AppMode.values) {
          expect(
            other.availableTo(all, edition: edition),
            other == mode,
            reason: '$other',
          );
        }
        expect(resolveMode(null, all, edition: edition), mode);
      });

      test('is pinned to its job, and so never asks what the device is', () {
        const fresh = AppConfig(baseUrl: 'https://example.test');
        expect(fresh.forEdition(edition).deviceRole, role);
        expect(DeviceRole.offeredIn(edition), [role]);
      });

      test('keeps a device already set up for it', () {
        final set = AppConfig(
          baseUrl: 'https://example.test',
          deviceRole: role,
          storeId: 's1',
        );
        expect(set.forEdition(edition).storeId, 's1');
      });

      test('has nothing for a till-only account, which belongs elsewhere', () {
        final till = _roles(stores: ['staff']);
        expect(resolveMode(null, till, edition: edition), isNull);
        expect(AppMode.staff.edition, AppEdition.manager);
        expect(_roles(stores: [storeRole]).stores.single.role, storeRole);
      });
    });
  }
}
