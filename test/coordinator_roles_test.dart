// A coordinator works several shops' order queues and none of their tills.
//
// That boundary is one boolean deep and was wrong once already: isStaff meant
// "is a member of any store", and a coordinator is a member of every store
// whose queue they watch - so the app offered them the till, the cash-up and
// the card machine, which is exactly what the role exists to withhold.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/features/shell/app_mode.dart';
import 'package:upskale_manager/features/shell/shell_destination.dart';
import 'package:upskale_manager/models/roles.dart';

void main() {
  group('somebody who only coordinates', () {
    final roles = rolesWith([membership('a', 'coordinator')]);

    test('is not counted as till staff', () {
      expect(roles.isStaff, isFalse);
      expect(roles.isCoordinator, isTrue);
    });

    test('is not offered the till mode', () {
      expect(AppMode.staff.availableTo(roles), isFalse);
      expect(AppMode.coordinator.grantedTo(roles), isTrue);
    });

    test('is not told that nothing has been granted to them', () {
      // hasNoRole gates a "nobody has given you anything" screen. Reading
      // isStaff alone showed it to somebody who coordinates two shops.
      expect(roles.hasNoRole, isFalse);
    });

    test('reaches the queue and nothing that takes money', () {
      final destinations = AppMode.coordinator.destinations(roles);

      expect(destinations, contains(ShellDestination.orders));
      expect(destinations, isNot(contains(ShellDestination.sell)));
      expect(destinations, isNot(contains(ShellDestination.cashback)));
      expect(destinations, isNot(contains(ShellDestination.flash)));
    });

    test('can reach availability but not the menu editor', () {
      // The line the role draws: stopping orders and marking things sold out
      // are operating a shop, which is theirs. Renaming a burger or changing
      // its price is editing what it sells, which is the owner's - and the
      // server agrees, so hiding it here is a rule rather than decoration.
      final destinations = AppMode.coordinator.destinations(roles);

      expect(destinations, contains(ShellDestination.shops));
      expect(destinations, isNot(contains(ShellDestination.menu)));
    });
  });

  group('somebody who staffs one till and coordinates another shop', () {
    // Both roles are real and both should work: the coordinator role withholds
    // the till of the shops they COORDINATE, not of a shop where they actually
    // stand at the counter.
    final roles = rolesWith([
      membership('a', 'staff'),
      membership('b', 'coordinator'),
    ]);

    test('keeps the till', () {
      expect(roles.isStaff, isTrue);
      expect(AppMode.staff.availableTo(roles), isTrue);
    });

    test('is also offered coordinating', () {
      expect(AppMode.coordinator.grantedTo(roles), isTrue);
      expect(roles.coordinated.map((s) => s.storeId), ['b']);
    });
  });

  group('somebody who only cooks', () {
    // The same shape of role as a coordinator, and the same trap: a kitchen
    // account is a member of the shop it cooks for, so anything that counts
    // memberships hands it the till.
    final roles = rolesWith([membership('a', 'kitchen')]);

    test('is not counted as till staff', () {
      expect(roles.isStaff, isFalse);
      expect(roles.isKitchen, isTrue);
    });

    test('is not offered the till mode', () {
      expect(AppMode.staff.availableTo(roles), isFalse);
      expect(AppMode.kitchen.grantedTo(roles), isTrue);
    });

    test('is not told that nothing has been granted to them', () {
      // The bug this file was written for, in its second form. hasNoRole reads
      // isStaff, so a role excluded from isStaff must be added to hasNoRole in
      // the same breath or somebody with a job is shown an empty-handed screen.
      expect(roles.hasNoRole, isFalse);
    });

    test('reaches the board and nothing that handles money or the menu', () {
      final destinations = AppMode.kitchen.destinations(roles);

      expect(destinations, contains(ShellDestination.kitchen));
      expect(destinations, isNot(contains(ShellDestination.sell)));
      expect(destinations, isNot(contains(ShellDestination.menu)));
      expect(destinations, isNot(contains(ShellDestination.cashback)));
      expect(destinations, isNot(contains(ShellDestination.admin)));
    });

    test('does not get the manager order queue either', () {
      // It shows customers, totals and dispatch. The board is the kitchen's
      // view of the same orders, without the parts a cook cannot act on.
      expect(
        AppMode.kitchen.destinations(roles),
        isNot(contains(ShellDestination.orders)),
      );
    });
  });

  test('cooking at one shop and staffing the till at another keeps both', () {
    // Not mutually exclusive: these are different rooms on different days, and
    // an `else` between them would silently drop one of the two jobs.
    final roles = rolesWith([
      membership('a', 'staff'),
      membership('b', 'kitchen'),
    ]);

    expect(roles.isStaff, isTrue);
    expect(roles.isKitchen, isTrue);
    expect(destinationsFor(roles), contains(ShellDestination.sell));
    expect(destinationsFor(roles), contains(ShellDestination.kitchen));
  });

  test('an owner is still till staff', () {
    final roles = rolesWith([membership('a', 'owner')]);

    expect(roles.isStaff, isTrue);
    expect(roles.isCoordinator, isFalse);
    expect(AppMode.coordinator.grantedTo(roles), isFalse);
  });
}

Roles rolesWith(List<StaffMembership> stores) => Roles(
      user: const UserProfile(id: 'u1', isAnonymous: false),
      stores: stores,
    );

StaffMembership membership(String id, String role) => StaffMembership(
      storeId: id,
      name: 'Store $id',
      slug: 'store-$id',
      role: role,
    );
