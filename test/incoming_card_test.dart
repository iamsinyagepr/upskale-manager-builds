// The card over the till is a question, and it has to come down when the
// question is answered - by anyone, anywhere.
//
// Reported as: the card keeps showing orders that have already been processed.
// It was retracted only when answered ON this device or when the queue was
// opened here, so an order accepted at another till, by a coordinator, or from
// the order sheet on this same device left its card parked over somebody's
// till. Pressing Accept on it then produced a 409 for a decision that had
// already been made.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/features/orders/incoming_order.dart';
import 'package:upskale_manager/models/order.dart';

Order order(String id, {required String status}) => Order.fromJson({
  'id': id,
  'order_number': 'A$id',
  'store_id': 's1',
  'customer_name': 'Customer $id',
  'status': status,
  'payment_status': 'paid',
  'fulfilment_type': 'delivery',
  'channel': 'app',
  'currency': 'ZAR',
  'subtotal_cents': 1000,
  'delivery_fee_cents': 0,
  'total_cents': 1000,
  'created_at': '2026-01-01T10:00:00Z',
});

void main() {
  group('retracting what has been answered', () {
    test('an order accepted elsewhere loses its card', () {
      final announce = IncomingOrders()
        ..announce(order('1', status: 'pending'));

      // The queue learns the truth - from the live feed, or from a reload
      // after this device was asleep. Either way it arrives as the order.
      announce.retractSettled([order('1', status: 'confirmed')]);

      expect(announce.state, isEmpty);
    });

    test('one still waiting stays up', () {
      final announce = IncomingOrders()
        ..announce(order('1', status: 'pending'))
        ..announce(order('2', status: 'pending'));

      announce.retractSettled([
        order('1', status: 'confirmed'),
        order('2', status: 'pending'),
      ]);

      expect(announce.state.map((o) => o.id), ['2']);
    });

    test('every ending counts as answered, not just acceptance', () {
      // Rejected, cancelled and delivered are all decisions somebody made.
      // None of them leaves a cashier anything to accept.
      for (final status in ['confirmed', 'preparing', 'cancelled', 'failed']) {
        final announce = IncomingOrders()
          ..announce(order('1', status: 'pending'));

        announce.retractSettled([order('1', status: status)]);

        expect(announce.state, isEmpty, reason: '$status is already answered');
      }
    });

    test('an order the queue does not mention is left alone', () {
      // A page of somebody else's orders says nothing about this one, and a
      // card must not vanish because an unrelated list arrived.
      final announce = IncomingOrders()
        ..announce(order('1', status: 'pending'));

      announce.retractSettled([order('9', status: 'confirmed')]);

      expect(announce.state.map((o) => o.id), ['1']);
    });
  });

  test('announcing the same order twice keeps one card', () {
    // The reconnect replays, and two cards for one order is two chances to
    // accept it - the second of which is the 409.
    final announce = IncomingOrders()
      ..announce(order('1', status: 'pending'))
      ..announce(order('1', status: 'pending'));

    expect(announce.state, hasLength(1));
  });
}
