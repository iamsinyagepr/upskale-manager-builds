// What the kitchen board offers, and what it refuses to.
//
// The board must not invent a move the server will reject: a button that
// produces a 409 and nothing else is worse than no button, because a cook taps
// it twice and then stops trusting the screen. Every action it offers is read
// off the same `allowedNext` machine the status sheet obeys, and these pin that
// the two agree.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/features/kitchen/kitchen_screen.dart';
import 'package:upskale_manager/models/order.dart';

void main() {
  group('the move a ticket offers', () {
    test('walks the chain a kitchen actually works', () {
      expect(advanceTo(OrderStatus.confirmed), OrderStatus.preparing);
      expect(advanceTo(OrderStatus.preparing), OrderStatus.ready);
    });

    test('nothing at all until the counter has accepted it', () {
      // The board showed unaccepted orders and offered to accept them, so a
      // kitchen could start cooking food the shop had not agreed to make -
      // and an order refused a moment later was already on the pass. Whether
      // to take an order is the counter's call; the kitchen gets a ticket
      // once it is made.
      //
      // Null here is what keeps it off the board: _wanted decides membership
      // as well as the button, so an absent status is not shown rather than
      // shown without an action.
      expect(advanceTo(OrderStatus.pending), isNull);
    });

    test('ready is sent off the pass: to the customer, or to the driver', () {
      // The pass is where food leaves. Collection and dine-in go to the
      // customer and are done; a delivery goes to its driver, who marks it
      // delivered. Either way it leaves the board.
      expect(advanceTo(OrderStatus.ready), OrderStatus.delivered);
      expect(
        advanceTo(OrderStatus.ready, delivery: true),
        OrderStatus.outForDelivery,
      );
      expect(columnFor(OrderStatus.delivered), isNull);
      expect(columnFor(OrderStatus.outForDelivery), isNull);
    });

    test('offers nothing on an order that is over', () {
      for (final status in [
        OrderStatus.delivered,
        OrderStatus.cancelled,
        OrderStatus.failed,
        OrderStatus.outForDelivery,
      ]) {
        expect(
          advanceTo(status),
          isNull,
          reason: '$status is not the kitchen\'s to move',
        );
      }
    });
  });

  test('every move it offers is one the status machine permits', () {
    // The invariant. If allowedNext ever changes - a shop that must confirm
    // before preparing, say - this fails rather than letting the board keep
    // offering a button the server refuses.
    for (final status in OrderStatus.values) {
      final next = advanceTo(status);
      if (next == null) continue;

      expect(
        status.allowedNext,
        contains(next),
        reason: 'the board offers $status -> $next, which the machine refuses',
      );
    }
  });

  test('the label says what pressing it does', () {
    expect(advanceLabel(OrderStatus.confirmed), 'Start cooking');
    expect(advanceLabel(OrderStatus.preparing), 'Ready');
    expect(advanceLabel(OrderStatus.ready), 'Handed over');
    expect(advanceLabel(OrderStatus.ready, delivery: true), 'Hand to driver');
  });

  group('the lane a ticket sits in', () {
    test('the three stages a cook works in', () {
      expect(columnFor(OrderStatus.confirmed), KitchenLane.waiting);
      expect(columnFor(OrderStatus.preparing), KitchenLane.preparing);
      expect(columnFor(OrderStatus.ready), KitchenLane.ready);
    });

    test('ready stays on the board now, in its own lane', () {
      // It used to leave the moment it was made. A pass is a place food sits
      // waiting to be carried out, and a board with no pass makes the cook
      // remember what they have already finished.
      expect(columnFor(OrderStatus.ready), isNotNull);
    });

    test('nothing outside the kitchen has a lane', () {
      for (final status in [
        OrderStatus.pending,
        OrderStatus.outForDelivery,
        OrderStatus.delivered,
        OrderStatus.cancelled,
        OrderStatus.failed,
      ]) {
        expect(columnFor(status), isNull, reason: '$status is not on the pass');
      }
    });

    test('a lane exists for every status that offers a move', () {
      // The board draws itself from columnFor and acts from advanceTo. A
      // status in one and not the other is either a ticket with a button that
      // is never rendered, or a lane with a move nobody can reach.
      for (final status in OrderStatus.values) {
        if (advanceTo(status) == null) continue;
        expect(
          columnFor(status),
          isNotNull,
          reason: '$status can be moved but has nowhere to be shown',
        );
      }
    });
  });
}
