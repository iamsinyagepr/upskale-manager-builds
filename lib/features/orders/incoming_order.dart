import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/order.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import 'order_alert.dart';
import 'orders_controller.dart';

/// Orders that have arrived and nobody has looked at yet.
///
/// The queue screen is not always the screen somebody is on. A cashier serving
/// a walk-in has no way of knowing an order came in beyond the sound, and "go
/// and look" is an instruction, not an interface — so it announces itself on
/// the till, with enough of itself on screen to be decided on there and then.
///
/// The list fills wherever the app is; only the till renders it (see
/// [IncomingOrderOverlay]'s caller), so an order that arrives while somebody is
/// on the menu is waiting on the card when they come back to serve.
///
/// A list rather than a single order: two can land while somebody is mid-sale,
/// and the second must not silently replace the first.
class IncomingOrders extends StateNotifier<List<Order>> {
  IncomingOrders() : super(const []);

  void announce(Order order) {
    if (state.any((o) => o.id == order.id)) return;
    state = [...state, order];
  }

  void dismiss(String orderId) {
    state = state.where((o) => o.id != orderId).toList();
  }

  /// Takes down the announcements for anything nobody is being asked about.
  ///
  /// **A card is a question, and the question can be answered elsewhere.** It
  /// asks a cashier to accept or reject, and it used to come down only when
  /// answered on this device or when the queue was opened. So an order accepted
  /// at another till, by a coordinator, or from the order sheet on this same
  /// device left its card sitting over the till — and pressing Accept on it
  /// then produced a 409 for a decision somebody had already made.
  ///
  /// Given the current orders rather than one id, because the caller is the
  /// queue and the queue is what knows: a device that was asleep or
  /// disconnected learns the truth in one list, and its card should not survive
  /// the reconnect that proves it stale.
  void retractSettled(Iterable<Order> orders) {
    final settled = {
      for (final o in orders)
        if (o.status != OrderStatus.pending) o.id,
    };
    if (settled.isEmpty) return;

    final kept = state.where((o) => !settled.contains(o.id)).toList();
    if (kept.length != state.length) state = kept;
  }

  void clear() => state = const [];
}

final incomingOrdersProvider =
    StateNotifierProvider<IncomingOrders, List<Order>>(
      (ref) => IncomingOrders(),
    );

/// The card an arriving order puts on screen.
///
/// It carries the **items**, not just a total: "accept or reject" is a question
/// about whether the kitchen can make that food right now, and a number cannot
/// answer it. Accepting moves the order to confirmed and gets out of the way;
/// rejecting asks why, because the customer is told and `order_rejected`
/// messages are shown to them verbatim.
class IncomingOrderCard extends ConsumerStatefulWidget {
  const IncomingOrderCard({
    super.key,
    required this.order,
    required this.storeId,
    required this.remaining,
  });

  final Order order;
  final String storeId;

  /// How many others are waiting behind this one.
  final int remaining;

  @override
  ConsumerState<IncomingOrderCard> createState() => _IncomingOrderCardState();
}

class _IncomingOrderCardState extends ConsumerState<IncomingOrderCard> {
  final _reason = TextEditingController();
  bool _rejecting = false;
  bool _working = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  /// Anything the operator does here means they have seen it. Silence first,
  /// answer second.
  void _seen() => ref.read(orderAlertProvider).stop();

  Future<void> _move(OrderStatus status, {String? reason}) async {
    _seen();
    setState(() {
      _working = true;
      _error = null;
    });

    try {
      await ref
          .read(ordersControllerProvider(widget.storeId).notifier)
          .setStatus(widget.order.id, status, reason: reason);
      ref.read(incomingOrdersProvider.notifier).dismiss(widget.order.id);
    } on ApiException catch (e) {
      // A 409 says the order has already moved - somebody answered this at
      // another till, or from the queue on this one. There is nothing left to
      // ask, so the card goes rather than standing there with an error on a
      // button that cannot work again.
      if (e.isConflict) {
        ref.read(incomingOrdersProvider.notifier).dismiss(widget.order.id);
        return;
      }
      if (!mounted) return;
      setState(() {
        _working = false;
        _error = e.displayMessage;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final order = widget.order;

    return Container(
      // Narrow on purpose. This sits over somebody's open till while they are
      // serving — it has to be readable at a glance and small enough that the
      // basket behind it is still usable, which rules out anything that reads
      // like a second screen.
      constraints: const BoxConstraints(maxWidth: 320),
      margin: const EdgeInsets.all(10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primary, width: 2),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 14,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.notifications_active,
                color: AppColors.primary,
                size: 16,
              ),
              const SizedBox(width: 6),
              // The order number, not "New order". The border, the bell and
              // the sound have all already said it is new; what the card has
              // to say next is *which* order, because that is the thing
              // shouted across a kitchen and read off a ticket.
              Expanded(
                child: Text(
                  order.orderNumber,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.labelStrong.copyWith(color: palette.text),
                ),
              ),
              if (widget.remaining > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.secondary,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '+${widget.remaining}',
                    style: AppText.micro.copyWith(color: palette.text),
                  ),
                ),
              // No dismiss button. Waving the card away without answering was
              // the one action here that leaves the order exactly as it was —
              // still pending, still unaccepted, and now off the screen of the
              // only person looking at it. Accept or reject; both are one tap.
            ],
          ),
          const SizedBox(height: 6),

          // No customer name. It answers none of the two questions this card
          // exists to ask — can the kitchen make this, and is it going out or
          // being collected — and it was the widest thing on the card.
          Row(
            children: [
              Expanded(
                child: Text(
                  FulfilmentType.label(order.fulfilmentType),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                formatMoney(order.totalCents, order.currency),
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
            ],
          ),

          const SizedBox(height: 8),

          // The items. The whole reason this card exists rather than a toast.
          if (order.items.isEmpty)
            Text(
              'No line items on this order.',
              style: AppText.micro.copyWith(color: palette.text2),
            )
          else
            ConstrainedBox(
              // Long orders scroll inside the card rather than growing it off
              // the screen.
              constraints: const BoxConstraints(maxHeight: 104),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final item in order.items)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${item.quantity} × ${item.productName}',
                              style: AppText.label.copyWith(
                                color: palette.text,
                              ),
                            ),
                            if (item.options.isNotEmpty)
                              Text(
                                item.optionsSummary,
                                style: AppText.micro.copyWith(
                                  color: palette.text2,
                                ),
                              ),
                            if (item.notes != null)
                              Text(
                                item.notes!,
                                style: AppText.micro.copyWith(
                                  color: AppColors.primary,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),

          if (order.deliveryInstructions != null) ...[
            const SizedBox(height: 6),
            Text(
              order.deliveryInstructions!,
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          ],

          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: AppText.micro.copyWith(color: AppColors.error),
            ),
          ],

          const SizedBox(height: 10),

          if (_rejecting) ...[
            AppInput(
              controller: _reason,
              placeholder: 'Why? The customer is told',
              fill: palette.bg,
              autofocus: true,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Back',
                    color: AppColors.secondary,
                    onPressed: () => setState(() => _rejecting = false),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppButton(
                    label: 'Reject',
                    icon: Icons.close,
                    destructive: true,
                    loading: _working,
                    onPressed: () => _move(
                      OrderStatus.cancelled,
                      reason: _reason.text.trim().isEmpty
                          ? null
                          : _reason.text.trim(),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ],
            ),
          ] else
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Reject',
                    icon: Icons.close,
                    destructive: true,
                    onPressed: _working
                        ? null
                        : () {
                            _seen();
                            setState(() => _rejecting = true);
                          },
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: AppButton(
                    label: 'Accept',
                    icon: Icons.check,
                    loading: _working,
                    onPressed: () => _move(OrderStatus.confirmed),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                ),
              ],
            ),

          // No "open the queue" link. The rail is already one tap away and it
          // is where somebody goes for the queue anyway; a second route to it
          // was a row of height on a card whose whole point is to stay small.
        ],
      ),
    );
  }
}

/// Shows the oldest waiting announcement, over the till.
class IncomingOrderOverlay extends ConsumerWidget {
  const IncomingOrderOverlay({super.key, required this.storeId});

  final String storeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waiting = ref.watch(incomingOrdersProvider);
    if (waiting.isEmpty) return const SizedBox.shrink();

    // **Bottom right, not top right.** The till puts its category chips and
    // its basket controls along the top, and a card parked over those hides the
    // row somebody needs to keep serving while they decide. Down here it covers
    // the tail of the grid instead, which is the cheapest thing to cover.
    return Align(
      alignment: Alignment.bottomRight,
      child: SafeArea(
        child: IncomingOrderCard(
          // **Keyed by the order.** Without this, answering one order and
          // having the next take its place reuses the same State — and with it
          // the `_working` flag, the half-typed rejection reason and the error
          // from the last one. The second order arrives with a spinner already
          // running on a button nobody has pressed.
          key: ValueKey(waiting.first.id),
          // Oldest first: the one that has been waiting longest is the one
          // somebody is closest to being late on.
          order: waiting.first,
          storeId: storeId,
          remaining: waiting.length - 1,
        ),
      ),
    );
  }
}

/// Silences a still-ringing alert as soon as the queue itself is opened.
///
/// Somebody looking at the order list has, by definition, noticed.
void acknowledgeOnQueue(WidgetRef ref) {
  ref.read(orderAlertProvider).stop();
  ref.read(incomingOrdersProvider.notifier).clear();
}
