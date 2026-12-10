import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/backend/api_exception.dart';
import '../../core/providers.dart';
import '../../core/sync/sync_queue.dart';
import '../../models/cart.dart';
import '../../models/order.dart';
import '../../models/pos_order.dart';
import '../cashback/cash_service.dart';

const _uuid = Uuid();

/// Opened once and shared. Overridden in `main()` after the database opens.
final syncQueueProvider = Provider<SyncQueue>(
  (ref) => throw UnimplementedError('syncQueueProvider not overridden'),
);

/// How many sales are waiting to reach the server.
final pendingSalesProvider = FutureProvider<int>(
  (ref) => ref.watch(syncQueueProvider).pendingCount(),
);

/// What happened when a sale was rung up.
class SaleResult {
  const SaleResult({
    required this.localTotalCents,
    this.order,
    this.queued = false,
    this.error,
  });

  /// What the till calculated, and what it printed if it printed anything.
  final int localTotalCents;

  /// What the server made of it. Null while the sale is still queued.
  final Order? order;

  /// The sale is recorded locally and has not reached the server.
  final bool queued;

  final ApiException? error;

  bool get isQueued => queued && order == null;

  /// **The server recomputes every total from catalogue rows**, so a sale
  /// priced offline against a stale menu can come back different. That is not
  /// an error and must not be silently swallowed — the printed receipt already
  /// says one number.
  bool get totalChanged =>
      order != null && order!.totalCents != localTotalCents;

  int get differenceCents =>
      order == null ? 0 : order!.totalCents - localTotalCents;
}

/// Rings up a sale.
///
/// **Every sale is written to the local queue before any network call.** The
/// online path is not a separate path — it is the queue draining immediately.
/// That ordering is the whole design: a crash between "the server accepted it"
/// and "the screen said so" cannot lose a sale, and there is no second code
/// path that only runs when the network is down and is therefore only tested
/// when it is too late.
class CheckoutController {
  CheckoutController(this._ref);

  final Ref _ref;

  Future<SaleResult> ringUp({
    required String storeId,
    required TillBasket basket,
    required int localTotalCents,
    required Tender tender,
    DeliveryAddress? delivery,
    bool handedOver = false,
  }) async {
    final queue = _ref.read(syncQueueProvider);
    final backend = _ref.read(backendProvider);

    // Minted here, once, and reused on every retry for the life of this sale.
    final clientOrderId = _uuid.v4();
    final clientPaymentId = _uuid.v4();

    final request = PosOrderRequest(
      storeId: storeId,
      clientOrderId: clientOrderId,
      fulfilmentType: basket.fulfilmentType,
      lines: basket.lines,
      services: [for (final s in basket.services) s.toServiceLine()],
      deliveryAddressLine1: delivery?.line1,
      deliveryCity: delivery?.city,
      deliveryInstructions: delivery?.instructions,
      // When the TILL recorded it. The server's created_at will say when it
      // heard, which for a queued sale can be the next morning.
      placedOfflineAt: DateTime.now(),
      customerName: basket.customerName,
      customerPhone: basket.customerPhone,
      notes: basket.notes,
      paymentMethod: tender.dominantMethod,
      handedOver: handedOver,
      customChargeIds: basket.selectedCustomChargeIds,
    );

    await queue.enqueue(
      QueuedMutation(
        id: clientOrderId,
        kind: MutationKind.posOrder,
        body: request.toJson(),
        attempts: 0,
        status: MutationStatus.pending,
        createdAt: DateTime.now(),
        paymentIntent: {
          'client_payment_id': clientPaymentId,
          'payment_status': 'paid',
          'payment_method': tender.dominantMethod,
        },
      ),
    );

    _ref.invalidate(pendingSalesProvider);

    // Notes into the drawer.
    //
    // Recorded here rather than after the server answers, because the cash is
    // physically in the till the moment the customer hands it over — whether
    // the order has reached the server is a separate question, and a drawer
    // that only counts sales the network accepted would under-report every
    // time the wifi drops.
    if (tender.cashCents > 0) {
      await _ref
          .read(cashDrawerProvider.notifier)
          .record(tender.cashCents, 'Sale');
    }
    // Cash back leaves the drawer in the customer's hand, paid for by card.
    if (basket.cashbackCents > 0) {
      await _ref
          .read(cashDrawerProvider.notifier)
          .record(-basket.cashbackCents, 'Cash withdrawal');
    }

    final result = await queue.drain(backend);
    _ref.invalidate(pendingSalesProvider);

    final order = result.created[clientOrderId];
    if (order != null) {
      return SaleResult(localTotalCents: localTotalCents, order: order);
    }

    // Not sent. The sale exists and is safe; it will go when the network does.
    return SaleResult(
      localTotalCents: localTotalCents,
      queued: true,
      error: result.reason,
    );
  }

  /// Tries the queue again — on reconnect, or when somebody presses the badge.
  Future<DrainResult> retry() async {
    final result = await _ref
        .read(syncQueueProvider)
        .drain(_ref.read(backendProvider));
    _ref.invalidate(pendingSalesProvider);
    return result;
  }
}

final checkoutControllerProvider = Provider<CheckoutController>(
  CheckoutController.new,
);
