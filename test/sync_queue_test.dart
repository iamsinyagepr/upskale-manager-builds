import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/backend/api_exception.dart';
import 'package:upskale_manager/core/backend/backend.dart';
import 'package:upskale_manager/core/backend/demo/demo_backend.dart';
import 'package:upskale_manager/core/sync/sync_queue.dart';
import 'package:upskale_manager/models/order.dart';
import 'package:upskale_manager/models/pos_order.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The rules that separate an offline till from an optimistic one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  const storeId = '38a7262c-1111-4a1a-9f01-000000000001';

  late SyncQueue queue;
  late DemoBackend backend;

  setUp(() async {
    // In memory, so each test starts with an empty till.
    queue = await SyncQueue.open(path: inMemoryDatabasePath);
    backend = DemoBackend();
  });

  tearDown(() async {
    await queue.close();
    backend.dispose();
  });

  QueuedMutation sale(String id, {Map<String, dynamic>? payment}) =>
      QueuedMutation(
        id: id,
        kind: MutationKind.posOrder,
        body: PosOrderRequest(
          storeId: storeId,
          clientOrderId: id,
          fulfilmentType: FulfilmentType.pickup,
          lines: const [],
          placedOfflineAt: DateTime.now(),
        ).toJson(),
        attempts: 0,
        status: MutationStatus.pending,
        createdAt: DateTime.now(),
        paymentIntent: payment,
      );

  test('a queued sale survives being written and read back', () async {
    await queue.enqueue(sale('a1'));

    expect(await queue.pendingCount(), 1);
    final pending = await queue.pending();
    expect(pending.single.id, 'a1');
    expect(pending.single.kind, MutationKind.posOrder);
  });

  test('draining sends what is waiting', () async {
    await queue.enqueue(sale('a1'));

    final result = await queue.drain(backend);

    expect(result.sent, 1);
    expect(result.isComplete, isTrue);
    expect(await queue.pendingCount(), 0);
    expect(result.created['a1'], isNotNull);
  });

  test('the created order comes back keyed by its client id', () async {
    // The checkout looks its own sale up by the id it minted, because the
    // server is authoritative on money and the receipt must say what came
    // back rather than what the till calculated.
    await queue.enqueue(sale('a1'));
    final result = await queue.drain(backend);

    final order = result.created['a1']!;
    expect(order.channel, OrderChannel.pos);
    // Zero-rated: a walk-in was brokered by nobody.
    expect(order.markupCents, 0);
  });

  test('replaying the same client id does not create a second order',
      () async {
    await queue.enqueue(sale('a1'));
    await queue.drain(backend);

    // The same sale, queued again — what a till does when it cannot tell
    // whether the first attempt landed.
    await queue.enqueue(sale('a1'));
    final second = await queue.drain(backend);

    expect(second.created['a1']!.id, isNotNull);
    // The demo backend keys POS orders on the client id, exactly as the
    // partial unique index does.
    final orders = await backend.storeOrders(storeId, activeOnly: false);
    final posOrders =
        orders.data.where((o) => o.id == 'pos-a1').toList();
    expect(posOrders, hasLength(1));
  });

  test('order first, then its payment', () async {
    // The settlement rides with the sale rather than as a second entry: a
    // payment names the order it settles, and an offline sale has no order id
    // until the server issues one.
    await queue.enqueue(sale('a1', payment: {
      'client_payment_id': 'p1',
      'payment_status': 'paid',
      'payment_method': 'cash',
    }));

    final result = await queue.drain(backend);
    expect(result.sent, 1);

    final order = result.created['a1']!;
    final settled = await backend.order(order.id);
    expect(settled.paymentStatus, 'paid');
  });

  group('failure handling', () {
    test('a transient failure leaves the sale pending and stops', () async {
      final offline = _Failing(backend, ApiException.offline());
      await queue.enqueue(sale('a1'));
      await queue.enqueue(sale('a2'));

      final result = await queue.drain(offline);

      expect(result.sent, 0);
      expect(result.stoppedOn?.id, 'a1');
      expect(result.needsAttention, isFalse);
      // Still there, and still first: sending a later sale before an earlier
      // one would put the day's takings out of order.
      expect(await queue.pendingCount(), 2);
      expect((await queue.pending()).first.id, 'a1');
    });

    test('a hard refusal blocks that entry and stops the queue', () async {
      final refused = _Failing(
        backend,
        ApiException(422, 'order_rejected', 'an item is no longer available',
            const {}),
      );
      await queue.enqueue(sale('a1'));
      await queue.enqueue(sale('a2'));

      final result = await queue.drain(refused);

      expect(result.sent, 0);
      expect(result.needsAttention, isTrue);

      // Blocked, not pending: a 422 will not succeed on the tenth attempt any
      // more than the first, and retrying it forever is how a queue spins.
      final blocked = await queue.blocked();
      expect(blocked.single.id, 'a1');
      expect(blocked.single.error, contains('no longer available'));

      // And everything behind it is untouched rather than skipped — sending
      // a payment for an order that was rejected is the failure this prevents.
      expect(await queue.pendingCount(), 1);
    });

    test('a blocked entry is not retried by the next drain', () async {
      final refused = _Failing(
        backend,
        ApiException(409, 'conflict', 'already exists', const {}),
      );
      await queue.enqueue(sale('a1'));
      await queue.drain(refused);

      // Now the network is fine again. The blocked sale still does not go:
      // somebody has to look at it.
      final second = await queue.drain(backend);
      expect(second.sent, 0);
      expect((await queue.blocked()).single.id, 'a1');
    });

    test('discarding a blocked entry clears it', () async {
      final refused = _Failing(
        backend,
        ApiException(422, 'validation_failed', 'nope', const {}),
      );
      await queue.enqueue(sale('a1'));
      await queue.drain(refused);

      await queue.discard('a1');
      expect(await queue.blocked(), isEmpty);
    });

    test('attempts are counted, so a stuck sale can say how stuck', () async {
      final offline = _Failing(backend, ApiException.offline());
      await queue.enqueue(sale('a1'));

      await queue.drain(offline);
      await queue.drain(offline);
      await queue.drain(offline);

      expect((await queue.pending()).single.attempts, 3);
    });
  });

  test('replay order is the order sales were rung up in', () async {
    for (final id in ['a1', 'a2', 'a3']) {
      await queue.enqueue(sale(id));
      // Distinct created_at values; the queue orders on them.
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    final pending = await queue.pending();
    expect(pending.map((e) => e.id), ['a1', 'a2', 'a3']);
  });
}

/// A backend that fails every write with one chosen error, and reads through.
class _Failing implements Backend {
  _Failing(this._inner, this._error);

  final Backend _inner;
  final ApiException _error;

  @override
  Future<Order> createPosOrder(PosOrderRequest request) async => throw _error;

  @override
  Future<Order> recordPayment(String orderId, PaymentRequest request) async =>
      throw _error;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      reflectOnto(_inner, invocation);

  static dynamic reflectOnto(Backend inner, Invocation invocation) {
    throw UnimplementedError(
      'the failing backend only stands in for the two write calls the queue '
      'makes; ${invocation.memberName} is not one of them',
    );
  }
}
