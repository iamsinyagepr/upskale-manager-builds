// A device that unlocks with a code cannot be signed out from under a shift.
//
// Signing out with a till open abandons a drawer: the cash was counted in, the
// sales are attributed, and nobody has said what was in it at the end. The
// shift stays open on the server, so the next person to arrive is told the till
// is taken by somebody who has gone home - and the only way out of that is a
// cash-up nobody is there to do.
//
// The way off a till is the cash-up, which ends the shift AND the session. This
// pins the three conditions that decide whether a plain sign-out is offered.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/config/app_config.dart';

void main() {
  group('which devices hold a till', () {
    test('a counter and a kitchen do', () {
      // Both are rooms rather than people, both unlock with a code, and the
      // shift lives on the device rather than in somebody's pocket.
      expect(DeviceRole.counter.usesAccessCode, isTrue);
      expect(DeviceRole.kitchen.usesAccessCode, isTrue);
    });

    test('a driver and a manager do not', () {
      // Their sign-out abandons nothing - they never took a drawer - and
      // blocking them would be blocking the wrong person.
      expect(DeviceRole.driver.usesAccessCode, isFalse);
      expect(DeviceRole.manager.usesAccessCode, isFalse);
    });
  });

  group('what a device needs before anybody signs in', () {
    test('the code devices need their shop', () {
      // The access-code routes are per store and there is no credential to
      // look the shop up from, so it has to be chosen at setup.
      expect(DeviceRole.counter.needsStoreUpFront, isTrue);
      expect(DeviceRole.kitchen.needsStoreUpFront, isTrue);
    });

    test('the personal devices learn it from the account', () {
      expect(DeviceRole.driver.needsStoreUpFront, isFalse);
      expect(DeviceRole.manager.needsStoreUpFront, isFalse);
    });

    test('the two rules move together', () {
      // needsStoreUpFront is defined AS usesAccessCode, and should stay that
      // way: a device that signs in with a code has no other way to learn its
      // shop, and one that signs in as a person does.
      for (final role in DeviceRole.values) {
        expect(role.needsStoreUpFront, role.usesAccessCode, reason: '$role');
      }
    });
  });

  group('when a device counts as set up', () {
    test('a counter is not ready without a shop', () {
      const config = AppConfig(
        baseUrl: 'https://example.test',
        deviceRole: DeviceRole.counter,
      );
      expect(config.isConfigured, isFalse);
    });

    test('a counter with a shop is', () {
      const config = AppConfig(
        baseUrl: 'https://example.test',
        deviceRole: DeviceRole.counter,
        storeId: 's1',
      );
      expect(config.isConfigured, isTrue);
    });

    test('a manager is ready as soon as the role is chosen', () {
      const config = AppConfig(
        baseUrl: 'https://example.test',
        deviceRole: DeviceRole.manager,
      );
      expect(config.isConfigured, isTrue);
    });

    test('nothing is ready before the question is answered', () {
      const config = AppConfig(baseUrl: 'https://example.test');
      expect(config.isConfigured, isFalse);
    });
  });

  test('changing what a device is drops the shop it was bound to', () {
    // A device changing job is a device being set up again. Keeping the shop
    // would leave a kitchen screen pointed at a till's shop by accident.
    const counter = AppConfig(
      baseUrl: 'https://example.test',
      deviceRole: DeviceRole.counter,
      storeId: 's1',
    );

    final cleared = counter.copyWith(clearDeviceRole: true, clearStore: true);

    expect(cleared.deviceRole, isNull);
    expect(cleared.storeId, isNull);
    expect(cleared.isConfigured, isFalse);
  });
}
