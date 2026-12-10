// An order does not hold still, so a read of one must not be kept.
//
// Reported as: update the status at the kitchen and the detail drawer goes on
// saying "accepted" when the order is ready. Two separate caches produced that
// one experience.
//
// This pins the half that is a property of the provider. The other half - an
// already-open drawer re-reading when the store's live queue reports a move -
// is wiring inside OrderDetailDrawer, and needs the whole provider stack plus
// an SSE feed to exercise.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/features/orders/orders_controller.dart';
import 'package:upskale_manager/models/order.dart';

void main() {
  test('the detail read is dropped when nothing is watching it', () {
    // Without autoDispose the first read was held for the life of the app:
    // open an order, close it, let the kitchen mark it ready, open it again,
    // and the drawer showed the status from the first read because nothing
    // had asked the server since.
    expect(
      orderDetailProvider('order-1'),
      isA<AutoDisposeFutureProvider<Order>>(),
    );
  });

  test('the store queue is kept, because it is the live one', () {
    // The opposite property, and deliberately so: the queue holds an SSE
    // connection and a backoff ladder, and dropping it the moment a screen
    // looks away would take the shop's ears with it - the app shell watches it
    // for exactly that reason.
    expect(
      ordersControllerProvider('store-1'),
      isA<StateNotifierProvider<OrdersController, OrdersState>>(),
    );
  });
}
