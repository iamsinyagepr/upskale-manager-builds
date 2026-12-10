// Every till is shared, and cashing one up should not cost the wrong person
// their session.
//
// The shop used to answer "is this device shared?" with a switch on the account
// screen, off by default. Off, a till rang up sales against no shift at all -
// nothing to cash up, and a drawer attributable to nobody. On, it waited for a
// code. The honest answer was always "yes": a counter is a room rather than a
// person, and whoever is on shift works it.
//
// Removing the switch made the cash-up reachable from more places, which
// exposed the rule below - it had been unconditional, and the one person able
// to rescue a stranded till was signed out for doing it.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/config/app_config.dart';
import 'package:upskale_manager/features/shift/shift_controller.dart';

void main() {
  group('what a cash-up ends', () {
    test('on a counter it ends the session too', () {
      // The code that opens the drawer IS the credential there, so a cashier
      // left signed in after their own cash-up would have the next person's
      // sales rung up against them.
      expect(
        cashUpEndsSession(deviceRole: DeviceRole.counter, isMine: false),
        isTrue,
      );
    });

    test('an administrator keeps theirs', () {
      // Closing somebody else's drawer from a manager's device. This was the
      // defect: the only fix for a till whose cashier had gone home cost the
      // person applying it their session, on a device where the shift was
      // never theirs to begin with.
      expect(
        cashUpEndsSession(deviceRole: DeviceRole.manager, isMine: false),
        isFalse,
      );
    });

    test('taking a till on your own tablet still ends it', () {
      // Typing a code replaced whatever session the device held, so the
      // cash-up has to end that one - the same act as on a counter, just on
      // hardware that is normally somebody's own.
      expect(
        cashUpEndsSession(deviceRole: DeviceRole.manager, isMine: true),
        isTrue,
      );
    });

    test('an unconfigured device follows the shift it holds', () {
      expect(cashUpEndsSession(deviceRole: null, isMine: true), isTrue);
      expect(cashUpEndsSession(deviceRole: null, isMine: false), isFalse);
    });
  });

  test('a kitchen screen is not a till', () {
    // It unlocks with a code like a counter does, so it is tempting to treat
    // the two together - but a kitchen holds no drawer and opens no shift, and
    // signing a cook out because a till elsewhere was cashed up is unrelated.
    expect(
      cashUpEndsSession(deviceRole: DeviceRole.kitchen, isMine: false),
      isFalse,
    );
  });
}
