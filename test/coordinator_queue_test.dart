// What a coordinator sees, and what they are spared.
//
// A coordinator works several shops' queues from somewhere that is not any of
// their counters. A sale rung up at a till is therefore none of their business:
// it is already paid for, has nothing to dispatch, and is marked ready by the
// person who took it. It can only be watched, and on a Saturday the counter
// out-numbers the app several times over.
//
// The two functions here have to agree. The list and the chips above it are
// built by different code from the same orders, and a chip reading 12 over a
// list of four is the screen arguing with itself - with no way for the reader
// to tell which half is lying.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/features/orders/coordinator_orders_screen.dart';
import 'package:upskale_manager/features/orders/orders_controller.dart';
import 'package:upskale_manager/models/order.dart';

void main() {
  group('one shop with a busy counter', () {
    final state = stateWith([
      order('1', status: 'preparing', channel: 'app'),
      order('2', status: 'preparing', channel: 'pos'),
      order('3', status: 'ready', channel: 'pos'),
      order('4', status: 'ready', channel: 'app'),
    ]);

    test('the queue holds only what came from the app', () {
      final queue = coordinatorQueue(state, null);

      expect(queue.map((o) => o.id), ['1', '4']);
    });

    test('the counts leave counter sales out too', () {
      final counts = coordinatorCounts([state]);

      expect(counts[OrderStatus.preparing], 1);
      expect(counts[OrderStatus.ready], 1);
    });

    test('the chips add up to the list they sit above', () {
      // The invariant that matters. Filtering one and not the other is the
      // failure this whole pair exists to prevent.
      final counts = coordinatorCounts([state]);
      final total = counts.values.fold(0, (a, b) => a + b);

      expect(coordinatorQueue(state, null).length, total);
    });

    test('a status filter narrows the queue', () {
      expect(
        coordinatorQueue(state, OrderStatus.ready).map((o) => o.id),
        ['4'],
      );
    });

    test('filtering to a status a counter sale sits at still excludes it', () {
      // Asking for `preparing` must not be a way back in for order 2.
      expect(
        coordinatorQueue(state, OrderStatus.preparing).map((o) => o.id),
        ['1'],
      );
    });
  });

  test('finished orders are out of the queue but still counted', () {
    // matching() hides terminal orders from an unfiltered queue, because a
    // delivered order is not work. The chip still has to offer them, or there
    // is no way to look at what happened earlier.
    final state = stateWith([
      order('1', status: 'preparing', channel: 'app'),
      order('2', status: 'delivered', channel: 'app'),
    ]);

    expect(coordinatorQueue(state, null).map((o) => o.id), ['1']);
    expect(coordinatorCounts([state])[OrderStatus.delivered], 1);
    expect(
      coordinatorQueue(state, OrderStatus.delivered).map((o) => o.id),
      ['2'],
    );
  });

  test('counts add up across every shop being watched', () {
    final a = stateWith([
      order('1', status: 'ready', channel: 'app'),
      order('2', status: 'ready', channel: 'pos'),
    ]);
    final b = stateWith([order('3', status: 'ready', channel: 'app')]);

    expect(coordinatorCounts([a, b])[OrderStatus.ready], 2);
  });

  test('a shop selling only over the counter looks empty, correctly', () {
    // Not a bug: a kitchen can be flat out with walk-ins while there is
    // genuinely nothing here for somebody working remotely.
    final state = stateWith([
      order('1', status: 'preparing', channel: 'pos'),
      order('2', status: 'ready', channel: 'pos'),
    ]);

    expect(coordinatorQueue(state, null), isEmpty);
    expect(coordinatorCounts([state]), isEmpty);
  });
}

OrdersState stateWith(List<Order> orders) => OrdersState(orders: orders);

Order order(String id, {required String status, required String channel}) =>
    Order.fromJson({
      'id': id,
      'order_number': 'A$id',
      'store_id': 's1',
      'customer_name': 'Customer $id',
      'status': status,
      'payment_status': 'paid',
      'fulfilment_type': 'delivery',
      'channel': channel,
      'currency': 'ZAR',
      'subtotal_cents': 1000,
      'delivery_fee_cents': 0,
      'total_cents': 1000,
      'created_at': '2026-09-02T10:0$id:00Z',
    });
