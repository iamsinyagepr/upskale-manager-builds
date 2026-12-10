import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/models/order.dart';

/// The status machine, asserted against the table in
/// `backend/internal/models/order.go`.
///
/// This is a copy of a rule that lives somewhere else, which is exactly why it
/// is tested: the app greys out moves it believes are impossible, and if this
/// table drifts from the server's, the app either hides a legal action or
/// offers one that comes back 409.
void main() {
  group('allowed transitions', () {
    test('match the server table exactly', () {
      const expected = {
        OrderStatus.awaitingPayment: [
          OrderStatus.cancelled,
          OrderStatus.failed,
        ],
        OrderStatus.pending: [
          OrderStatus.confirmed,
          OrderStatus.cancelled,
          OrderStatus.failed,
        ],
        OrderStatus.confirmed: [
          OrderStatus.preparing,
          OrderStatus.cancelled,
          OrderStatus.failed,
        ],
        OrderStatus.preparing: [
          OrderStatus.ready,
          OrderStatus.cancelled,
          OrderStatus.failed,
        ],
        OrderStatus.ready: [
          OrderStatus.outForDelivery,
          OrderStatus.delivered,
          OrderStatus.cancelled,
          OrderStatus.failed,
        ],
        OrderStatus.outForDelivery: [
          OrderStatus.delivered,
          OrderStatus.failed,
        ],
        OrderStatus.delivered: <OrderStatus>[],
        OrderStatus.cancelled: <OrderStatus>[],
        OrderStatus.failed: <OrderStatus>[],
      };

      for (final status in OrderStatus.values) {
        expect(
          status.allowedNext,
          expected[status],
          reason: '${status.name} has the wrong exits',
        );
      }
    });

    test('terminal statuses are dead ends', () {
      for (final status in OrderStatus.values.where((s) => s.isTerminal)) {
        expect(status.allowedNext, isEmpty);
        for (final next in OrderStatus.values) {
          expect(status.canTransitionTo(next), isFalse);
        }
      }
    });

    test('ready may go straight to delivered', () {
      // A pickup being collected, and also a vendor who forgot to mark
      // dispatch. Both are ordinary.
      expect(
        OrderStatus.ready.canTransitionTo(OrderStatus.delivered),
        isTrue,
      );
    });

    test('a dispatched order cannot be cancelled', () {
      // Calling off an order a driver is already carrying is a refund
      // conversation, not a status change.
      expect(
        OrderStatus.outForDelivery.canTransitionTo(OrderStatus.cancelled),
        isFalse,
      );
    });

    test('nothing skips a step forwards', () {
      expect(
        OrderStatus.pending.canTransitionTo(OrderStatus.preparing),
        isFalse,
      );
      expect(OrderStatus.confirmed.canTransitionTo(OrderStatus.ready), isFalse);
      expect(
        OrderStatus.preparing.canTransitionTo(OrderStatus.delivered),
        isFalse,
      );
    });

    test('nothing goes backwards', () {
      expect(
        OrderStatus.preparing.canTransitionTo(OrderStatus.confirmed),
        isFalse,
      );
      expect(OrderStatus.ready.canTransitionTo(OrderStatus.preparing), isFalse);
    });

    test('cancelled and failed are the only moves needing a reason', () {
      final needing =
          OrderStatus.values.where((s) => s.needsReason).toSet();
      expect(needing, {OrderStatus.cancelled, OrderStatus.failed});
    });
  });

  group('wire format', () {
    test('round-trips every status', () {
      for (final status in OrderStatus.values) {
        expect(OrderStatus.parse(status.wire), status);
      }
    });

    test('out_for_delivery is snake case on the wire', () {
      expect(OrderStatus.outForDelivery.wire, 'out_for_delivery');
    });

    test('an unknown status parses as pending rather than throwing', () {
      // A server that grows a status must not crash a till that has not been
      // updated. Landing on `pending` is the safest wrong answer: it is the
      // one status that shows up as needing attention.
      expect(OrderStatus.parse('teleported'), OrderStatus.pending);
    });
  });

  group('channel', () {
    test('anything that is not pos is an app order', () {
      expect(OrderChannel.parse('pos'), OrderChannel.pos);
      expect(OrderChannel.parse('app'), OrderChannel.app);
      expect(OrderChannel.parse(null), OrderChannel.app);
      expect(OrderChannel.parse('something_new'), OrderChannel.app);
    });
  });

  group('fulfilment', () {
    test('only a delivery needs an address', () {
      expect(FulfilmentType.needsAddress(FulfilmentType.delivery), isTrue);
      expect(FulfilmentType.needsAddress(FulfilmentType.pickup), isFalse);
      expect(FulfilmentType.needsAddress(FulfilmentType.dineIn), isFalse);
    });
  });
}
