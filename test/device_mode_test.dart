// The device's job decides the mode, and everything asks the same way.
//
// The gate resolved the mode through the device's role while the account screen
// resolved it from the stored choice alone. On a till that choice is null -
// nobody is ever asked - so for anybody with a single role the two agreed by
// accident and the bug stayed hidden. For a cashier who also cooks, or an
// owner standing at their own counter, the gate said `staff` and showed the
// till while Account said "not set" and hid the block behind it. The cash-up
// lives in that block, and a cash-up is the only way a shift ends, so the
// effect was a till nobody could hand over.
//
// These pin the resolution itself, which is now the one thing both call.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/config/app_config.dart';
import 'package:upskale_manager/features/shell/app_mode.dart';
import 'package:upskale_manager/models/roles.dart';

Roles _roles(List<String> roles, {bool admin = false}) => Roles(
  user: const UserProfile(id: 'u1', isAnonymous: false),
  admin: admin ? const AdminGrant(level: 'superuser') : null,
  stores: [
    for (final (i, role) in roles.indexed)
      StaffMembership(
        storeId: 's$i',
        name: 'Shop $i',
        slug: 'shop-$i',
        role: role,
      ),
  ],
);

void main() {
  group('what a device implies', () {
    test('the rooms imply their surface', () {
      expect(DeviceRole.counter.impliedMode, AppMode.staff);
      expect(DeviceRole.kitchen.impliedMode, AppMode.kitchen);
      expect(DeviceRole.driver.impliedMode, AppMode.driver);
    });

    test("a manager's device implies nothing", () {
      // One person really is often a cashier and a cook and the owner, and a
      // manager's device is theirs rather than a room's, so the choice stays.
      expect(DeviceRole.manager.impliedMode, isNull);
    });
  });

  group('resolving against the account', () {
    test('one role needs no choice', () {
      expect(resolveMode(null, _roles(['staff'])), AppMode.staff);
    });

    test('several roles and no choice is unresolved', () {
      // The state the account screen used to land in on a till: the stored
      // choice is null there, because a till never asks the question. (Within
      // one app: the till and the owner's screens are both Upskale Manager's.)
      expect(resolveMode(null, _roles(['staff'], admin: true)), isNull);
    });

    test('the till resolves an account that a bare choice cannot', () {
      // The regression, stated. Same person, same device: the implied mode is
      // the whole difference between a usable Account page and an empty one.
      final many = _roles(['staff'], admin: true);

      expect(resolveMode(null, many), isNull);
      expect(resolveMode(DeviceRole.counter.impliedMode, many), AppMode.staff);
    });

    test('an implied mode the account cannot use falls through', () {
      // A kitchen screen somebody signs into with a till-only account should
      // not strand them on a surface they have no permission for.
      expect(
        resolveMode(DeviceRole.kitchen.impliedMode, _roles(['staff'])),
        AppMode.staff,
      );
    });

    test('a choice is only honoured when the account allows it', () {
      expect(resolveMode(AppMode.driver, _roles(['staff'])), AppMode.staff);
    });
  });
}
