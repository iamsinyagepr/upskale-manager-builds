// Drivers apply; the business approves.
//
// A driver joins a business with its public code, makes their own account and
// applies. Until the application is approved they are a driver record and not
// a driver: nothing a role opens may treat them as one. These pin the parsing
// of the join code, the approval each identity carries, and the application
// the server is sent.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/control_plane/join_client.dart';
import 'package:upskale_manager/core/control_plane/pairing_client.dart';
import 'package:upskale_manager/features/shell/app_mode.dart';
import 'package:upskale_manager/core/edition.dart';
import 'package:upskale_manager/models/driver.dart';
import 'package:upskale_manager/models/roles.dart';

Roles _driverRoles(DriverApproval approval, {String? note}) => Roles(
  user: const UserProfile(id: 'u1', isAnonymous: false),
  driver: DriverIdentity(
    id: 'd1',
    name: 'Thabo',
    status: 'offline',
    approval: approval,
    reviewNote: note,
  ),
);

void main() {
  group('a join code', () {
    test('is the business slug, however it arrives', () {
      expect(extractJoinCode('tiptap'), 'tiptap');
      expect(extractJoinCode('  TipTap \n'), 'tiptap');
      expect(extractJoinCode('upskaledriver://join/tiptap'), 'tiptap');
      expect(extractJoinCode('tiptap/staging'), 'tiptap/staging');
      expect(
        extractJoinCode('upskaledriver://join/tiptap/staging'),
        'tiptap/staging',
      );
    });

    test('is nothing when there is nothing to send', () {
      expect(extractJoinCode(''), isNull);
      expect(extractJoinCode('   '), isNull);
      expect(extractJoinCode('upskaledriver://pair/ABCD1234'), isNull);
    });

    test("is not a till's pairing link, which only the manager app takes", () {
      expect(
        extractPairingCode('upskaledriver://pair/abcd1234'),
        isNot('ABCD1234'),
      );
      expect(extractPairingCode('upskalemanager://pair/abcd1234'), 'ABCD1234');
    });
  });

  group('an application', () {
    test('waiting is not a driver, and opens nothing', () {
      final roles = _driverRoles(DriverApproval.pending);
      expect(roles.driver, isNotNull);
      expect(roles.isDriver, isFalse);
      expect(roles.hasNoRole, isTrue);
      expect(
        AppMode.driver.availableTo(roles, edition: AppEdition.driver),
        isFalse,
      );
    });

    test('turned down carries the note, and is still not a driver', () {
      final roles = _driverRoles(DriverApproval.rejected, note: 'Fix the reg');
      expect(roles.isDriver, isFalse);
      expect(roles.driver!.reviewNote, 'Fix the reg');
    });

    test('approved is a driver', () {
      final roles = _driverRoles(DriverApproval.approved);
      expect(roles.isDriver, isTrue);
      expect(
        resolveMode(null, roles, edition: AppEdition.driver),
        AppMode.driver,
      );
    });

    test(
      'reads from the server, and a server without approval is approved',
      () {
        final pending = DriverIdentity.fromJson({
          'id': 'd1',
          'name': 'Thabo',
          'status': 'offline',
          'approval': 'pending',
        });
        expect(pending.isApproved, isFalse);

        final older = DriverIdentity.fromJson({
          'id': 'd1',
          'name': 'Thabo',
          'status': 'available',
        });
        expect(older.isApproved, isTrue);

        final driver = Driver.fromJson({
          'id': 'd1',
          'name': 'Thabo',
          'phone': '082',
          'status': 'offline',
          'approval': 'rejected',
          'review_note': 'Fix the reg',
          'rating': 0,
          'rating_count': 0,
        });
        expect(driver.approval, DriverApproval.rejected);
        expect(driver.reviewNote, 'Fix the reg');
      },
    );

    test('sends what was filled in, and leaves blanks out', () {
      const bike = DriverApplication(
        name: ' Thabo ',
        phone: '082 123 4567',
        vehicleType: 'motorcycle',
        vehicleRegistration: '  ',
      );
      expect(bike.toJson(), {
        'name': 'Thabo',
        'phone': '082 123 4567',
        'vehicle_type': 'motorcycle',
      });

      const car = DriverApplication(
        name: 'Thabo',
        phone: '082',
        vehicleType: 'car',
        vehicleRegistration: 'CA 123-456',
        vehicleMake: 'Toyota',
        vehicleModel: 'Corolla',
        vehicleColor: 'White',
      );
      expect(car.toJson()['vehicle_make'], 'Toyota');
      expect(car.toJson()['vehicle_registration'], 'CA 123-456');
    });
  });
}
