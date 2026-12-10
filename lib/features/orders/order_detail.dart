import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/driver.dart';
import '../../models/order.dart';
import '../../models/pos_order.dart';
import '../../widgets/app_button.dart';
import '../../widgets/confirm.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/admin_confirm.dart';
import '../../widgets/avatar.dart';
import '../../widgets/states.dart';
import 'driver_tracker_map.dart';
import 'order_edit_sheet.dart';
import 'orders_controller.dart';
import 'status_colour.dart';

/// One order, in full — `pages/dashboard/Orders.tsx`'s right-hand drawer.
///
/// It is the only place line items exist: a list response deliberately carries
/// none, so opening an order is a second read.
class OrderDetailDrawer extends ConsumerStatefulWidget {
  const OrderDetailDrawer({
    super.key,
    required this.orderId,
    required this.storeId,
    required this.onDismiss,
  });

  final String orderId;
  final String storeId;
  final VoidCallback onDismiss;

  @override
  ConsumerState<OrderDetailDrawer> createState() => _OrderDetailDrawerState();
}

class _OrderDetailDrawerState extends ConsumerState<OrderDetailDrawer> {
  bool _statusOpen = false;
  bool _editOpen = false;
  bool _working = false;

  /// This order's status according to the store's live queue, or null when the
  /// queue has never heard of it.
  OrderStatus? _liveStatus(OrdersState state) {
    for (final o in state.orders) {
      if (o.id == widget.orderId) return o.status;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    // **An open drawer follows the shop, not just its own buttons.**
    //
    // The detail read is a snapshot, and it was refreshed only when somebody
    // pressed a button on THIS screen. So a counter watching an order while
    // the kitchen marked it ready went on saying "accepted" indefinitely --
    // the one screen somebody opens BECAUSE they want to know where an order
    // is, showing them where it was.
    //
    // The queue behind it is already live over SSE, so the change has arrived;
    // it just had no way in here. Re-read on it rather than patching the
    // status in place: the timestamps, the driver and the payment move with an
    // order too, and half a fresh order is its own kind of wrong.
    ref.listen<OrderStatus?>(
      ordersControllerProvider(widget.storeId).select(_liveStatus),
      (previous, next) {
        if (previous == next || next == null) return;
        ref.invalidate(orderDetailProvider(widget.orderId));
      },
    );

    final detail = ref.watch(orderDetailProvider(widget.orderId));

    return Stack(
      children: [
        AppDrawer(
          open: true,
          onDismiss: widget.onDismiss,
          child: detail.when(
            loading: () => const Loading(),
            error: (error, _) => ErrorState(
              error: error,
              onRetry: () =>
                  ref.invalidate(orderDetailProvider(widget.orderId)),
            ),
            data: (order) => Column(
              children: [
                BackButton2(
                  onPressed: widget.onDismiss,
                  child: Text(
                    order.orderNumber,
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                ),
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      color: palette.bg,
                      borderRadius: BorderRadius.circular(25),
                    ),
                    child: ListView(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      children: [
                        _section(context, 'Customer'),
                        _Card(
                          children: [
                            _Row(
                              label: 'Name',
                              value: order.customerName.isEmpty
                                  ? 'Counter'
                                  : order.customerName,
                            ),
                            _StatusRow(
                              order: order,
                              onTap: () => setState(() => _statusOpen = true),
                            ),
                            if (order.customerPhone != null)
                              _Row(label: 'Phone', value: order.customerPhone!),
                            _Row(
                              label: 'Type',
                              value:
                                  FulfilmentType.label(order.fulfilmentType) +
                                  (order.isPos ? ' · Till' : ''),
                            ),
                            _Row(
                              label: 'Placed',
                              value: DateFormat('d MMM, HH:mm')
                                  .format(order.placedAt ?? order.createdAt),
                            ),
                          ],
                        ),
                        if (order.isDelivery) ...[
                          _section(context, 'Delivery'),
                          _Card(
                            children: [
                              _Row(
                                label: 'Address',
                                value: order.deliverySummary.isEmpty
                                    ? 'Not given'
                                    : order.deliverySummary,
                              ),
                              if (order.deliveryInstructions != null)
                                _Row(
                                  label: 'Notes',
                                  value: order.deliveryInstructions!,
                                ),
                            ],
                          ),
                          _DispatchCard(order: order, storeId: widget.storeId),
                        ],
                        _section(context, 'Items'),
                        if (order.items.isEmpty)
                          _Card(
                            children: [
                              Text(
                                'No line items on this order.',
                                style: AppText.body.copyWith(
                                  color: palette.text2,
                                ),
                              ),
                            ],
                          )
                        else
                          for (final item in order.items)
                            _ItemCard(item: item, currency: order.currency),
                        _section(context, 'Payment'),
                        _Card(
                          children: [
                            _Row(
                              label: 'Method',
                              value: order.paymentMethod ?? 'Not recorded',
                            ),
                            _Row(
                              label: 'Status',
                              value: order.isPaid ? 'Paid' : 'Unpaid',
                              emphasis: !order.isPaid,
                            ),
                            _PaymentAction(
                              order: order,
                              onPaid: () => ref.invalidate(
                                orderDetailProvider(widget.orderId),
                              ),
                            ),
                            const Rule(),
                            _Row(
                              label: 'Subtotal',
                              value: formatMoney(
                                order.subtotalCents,
                                order.currency,
                              ),
                            ),
                            if (order.deliveryFeeCents > 0)
                              _Row(
                                label: 'Delivery',
                                value: formatMoney(
                                  order.deliveryFeeCents,
                                  order.currency,
                                ),
                              ),
                            if (order.tipCents > 0)
                              _Row(
                                label: 'Tip',
                                value: formatMoney(
                                  order.tipCents,
                                  order.currency,
                                ),
                              ),
                            if (order.discountCents > 0)
                              _Row(
                                label: 'Discount',
                                value:
                                    '−${formatMoney(order.discountCents, order.currency)}',
                              ),
                          ],
                        ),
                        // The store is owed the subtotal LESS the platform's
                        // share, which is already inside it. Showing the
                        // subtotal as takings overstates them on every app
                        // order — and this is the screen where somebody works
                        // out what they earned today.
                        if (order.markupCents > 0)
                          _Card(
                            children: [
                              _Row(
                                label: 'Platform fee',
                                value:
                                    '−${formatMoney(order.markupCents, order.currency)}',
                              ),
                              _Row(
                                label: 'You receive',
                                value: formatMoney(
                                  order.netCents,
                                  order.currency,
                                ),
                                emphasis: true,
                              ),
                            ],
                          ),
                        if (order.cancellationReason != null) ...[
                          _section(context, 'Cancelled'),
                          _Card(
                            children: [
                              Text(
                                order.cancellationReason!,
                                style: AppText.body.copyWith(
                                  color: palette.text,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.all(10),
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: palette.card,
                    border: palette.edge,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: _Row(
                    label: 'Total',
                    value: formatMoney(order.totalCents, order.currency),
                    emphasis: true,
                  ),
                ),
                // The one-time item re-edit — manager override, admin
                // password required. Only offered while the edit is still
                // possible at all: once an order has left pending, stock may
                // already be committed against its original items (see
                // Orders.ReplaceItems), and once it has been edited once,
                // the allowance is spent.
                if (order.status == OrderStatus.pending &&
                    order.editedAt == null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                    child: AppButton(
                      onPressed: () => setState(() => _editOpen = true),
                      expand: true,
                      color: AppColors.secondary,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.edit_outlined, color: palette.text),
                          const SizedBox(width: 15),
                          Text(
                            'Edit order (admin, one-time)',
                            style: AppText.bodyStrong.copyWith(
                              color: palette.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                  child: AppButton(
                    onPressed: () => showToast(
                      context,
                      'Printing arrives with the till. Pair a printer from Sell.',
                    ),
                    expand: true,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const AppIcon(AppIcons.print, size: 22),
                        const SizedBox(width: 15),
                        Text(
                          'Print order',
                          style: AppText.bodyStrong.copyWith(
                            color: palette.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_statusOpen)
          StatusSheet(
            order: detail.valueOrNull,
            working: _working,
            onDismiss: () => setState(() => _statusOpen = false),
            onPick: _move,
            onForceStatus: _forceMove,
          ),
        if (_editOpen && detail.valueOrNull != null)
          OrderEditSheet(
            order: detail.valueOrNull!,
            onDismiss: () => setState(() => _editOpen = false),
            onSaved: (_) => ref.invalidate(orderDetailProvider(widget.orderId)),
          ),
      ],
    );
  }

  Future<void> _move(
    OrderStatus status,
    String? reason,
    String? paymentMethod,
  ) async {
    setState(() => _working = true);
    final controller = ref.read(
      ordersControllerProvider(widget.storeId).notifier,
    );
    try {
      // **Payment first, status second.** If the payment fails the order stays
      // where it is and the error is about the thing that actually went wrong.
      // The other order would mark it delivered and then fail to record the
      // money, which is the exact state this whole step exists to prevent.
      if (paymentMethod != null) {
        await ref
            .read(backendProvider)
            .recordPayment(
              widget.orderId,
              PaymentRequest(
                // Minted per attempt and deduped server-side, so a tap that
                // times out and is repeated cannot record twice.
                clientPaymentId: const Uuid().v4(),
                paymentStatus: PaymentStatus.paid,
                paymentMethod: paymentMethod,
              ),
            );
      }
      await controller.setStatus(widget.orderId, status, reason: reason);
      ref.invalidate(orderDetailProvider(widget.orderId));
      if (!mounted) return;
      setState(() {
        _working = false;
        _statusOpen = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _working = false);
      // A 409 means the order moved under us — somebody else, or a driver, got
      // there first. Re-read rather than leaving a stale screen insisting the
      // move was possible.
      if (e.isConflict) ref.invalidate(orderDetailProvider(widget.orderId));
      // `order_rejected` messages are written for a human; show them verbatim.
      showToast(context, e.displayMessage, isError: true);
    }
  }

  /// Reverses or force-cancels an order — bypasses the normal forward-only
  /// walk, and only takes effect once an authorizer's code is verified
  /// server-side. See Backend.forceOrderStatus.
  ///
  /// A wrong code is shown inside the prompt, which stays open for another
  /// try. Only a refusal about the order itself lands here.
  Future<void> _forceMove(OrderStatus status, String? reason) async {
    final controller = ref.read(
      ordersControllerProvider(widget.storeId).notifier,
    );
    try {
      final moved = await promptAuthorization<Order>(
        context,
        selfApprove: ref.read(rolesProvider).valueOrNull?.isAdmin ?? false,
        title: 'Authorize status override',
        detail:
            'This moves the order straight to "${status.label}", bypassing '
            'the normal status flow. An authorizer enters their code to approve it.',
        run: (code) => controller.forceStatus(
          widget.orderId,
          status,
          reason: reason,
          authorizationCode: code,
        ),
      );
      if (moved == null) return;
      ref.invalidate(orderDetailProvider(widget.orderId));
      if (!mounted) return;
      setState(() {
        _working = false;
        _statusOpen = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _working = false);
      if (e.isConflict) ref.invalidate(orderDetailProvider(widget.orderId));
      showToast(context, e.displayMessage, isError: true);
    }
  }

  Widget _section(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(15, 10, 15, 0),
    child: Text(
      title,
      style: AppText.label.copyWith(color: AppPalette.of(context).text2),
    ),
  );
}

/// The status row, which is a button — the reference app makes exactly this one
/// row tappable and leaves the rest as text.
class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.order, required this.onTap});

  final Order order;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'Status',
            style: AppText.bodyStrong.copyWith(color: palette.text),
          ),
          AppButton(
            label: order.status.label,
            // Always tappable, terminal status included — a delivered or
            // cancelled order still needs the sheet open to reach "Force a
            // different status" below.
            onPressed: onTap,
            color: colourFor(order.status),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            labelStyle: AppText.bodyStrong,
          ),
        ],
      ),
    );
  }
}

/// Where an order can go next.
///
/// **Only the moves that exist.** This used to draw all eight statuses and grey
/// out the illegal ones - better than the reference app, which lets you press
/// any of them and discover the machine by collecting 409s, but still six dead
/// buttons on a sheet that offers two live ones. A disabled control teaches
/// nothing the second time you see it; it just makes the real action smaller
/// and harder to hit on a phone held in one hand over a counter.
///
/// So: the forward move, then the two ways an order ends badly.
///
/// **Usually one forward move, twice two.** `ready` is the exception - a ready
/// order either goes out with a driver or is handed across the counter, and
/// both are legitimate next steps for the same row. Collapsing to a single
/// "Promote" would have made one of them unreachable, so each forward move gets
/// its own button and the label says which.
class StatusSheet extends StatefulWidget {
  const StatusSheet({
    super.key,
    required this.order,
    required this.onDismiss,
    required this.onPick,
    required this.onForceStatus,
    this.working = false,
  });

  final Order? order;
  final VoidCallback onDismiss;

  /// [paymentMethod] is set only when this sheet collected one - delivering
  /// an order nobody has paid for. The caller records it BEFORE the status
  /// moves; see _move.
  final void Function(OrderStatus status, String? reason, String? paymentMethod)
  onPick;

  /// Manager override: bypasses the normal forward-only walk entirely. Any
  /// staff member may open this section and pick a status; the caller
  /// collects a DIFFERENT admin's password before it takes effect — see
  /// _forceMove. Offered for every status but the order's current one,
  /// including from a terminal one, which [onPick]'s ordinary moves never
  /// reach.
  final void Function(OrderStatus status, String? reason) onForceStatus;
  final bool working;

  @override
  State<StatusSheet> createState() => _StatusSheetState();
}

class _StatusSheetState extends State<StatusSheet> {
  final _reason = TextEditingController();
  OrderStatus? _needsReason;

  /// Set while asking how an unpaid order was settled, on the way to delivered.
  OrderStatus? _needsPayment;

  /// Whether the "force a different status" picker is expanded.
  bool _forceOpen = false;

  /// Set while collecting a reason for a forced move, on the way to the
  /// admin-credential prompt — see widget.onForceStatus.
  OrderStatus? _forcingTarget;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final order = widget.order;
    final allowed = order?.allowedTransitions ?? const <OrderStatus>[];

    // Split rather than filtered twice, so a status that is somehow both - or
    // neither - cannot fall through into both lists or out of the sheet.
    final forward = [
      for (final s in allowed)
        if (!s.isFailure) s,
    ];
    final failures = [
      for (final s in allowed)
        if (s.isFailure) s,
    ];

    return AppModal(
      open: true,
      onDismiss: widget.onDismiss,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          BackButton2(
            onPressed: widget.onDismiss,
            child: Text(
              'Order status',
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 10),
          const Rule(),
          const SizedBox(height: 20),
          if (_needsPayment != null) ...[
            Text(
              'This order has not been paid for. How was it settled?',
              style: AppText.body.copyWith(color: palette.text),
            ),
            const SizedBox(height: 4),
            Text(
              'Recording it here is what puts it in the day\'s takings.',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 15),
            for (final (method, label) in const [
              ('cash', 'Cash'),
              ('card', 'Card'),
              ('mobile_money', 'Transfer'),
            ]) ...[
              AppButton(
                label: label,
                color: AppColors.secondary,
                expand: true,
                onPressed: widget.working
                    ? null
                    : () => widget.onPick(_needsPayment!, null, method),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 4),
            AppButton(
              label: 'Back',
              color: AppColors.secondary,
              expand: true,
              onPressed: () => setState(() => _needsPayment = null),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ] else if (_needsReason != null) ...[
            Text(
              'Why is this order being '
              '${_needsReason!.label.toLowerCase()}?',
              style: AppText.body.copyWith(color: palette.text),
            ),
            const SizedBox(height: 10),
            AppInput(
              controller: _reason,
              placeholder: 'Reason',
              fill: palette.bg2,
              autofocus: true,
            ),
            const SizedBox(height: 15),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Back',
                    color: AppColors.secondary,
                    onPressed: () => setState(() => _needsReason = null),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppButton(
                    label: 'Confirm',
                    icon: Icons.check,
                    loading: widget.working,
                    destructive: true,
                    onPressed: () => widget.onPick(
                      _needsReason!,
                      _reason.text.trim().isEmpty ? null : _reason.text.trim(),
                      null,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ],
            ),
          ] else if (_forcingTarget != null) ...[
            // A different flow from _needsReason above: this one hands off
            // to widget.onForceStatus, which collects a different admin's
            // password before anything happens — see _forceMove. A reason
            // is offered, not required; a manager override does not need
            // the same justification an ordinary cancel does.
            Text(
              'Force this order to "${_forcingTarget!.label}"?',
              style: AppText.body.copyWith(color: palette.text),
            ),
            const SizedBox(height: 4),
            Text(
              'Bypasses the normal status flow entirely. You will be asked '
              'for a different admin\'s password to confirm.',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 10),
            AppInput(
              controller: _reason,
              placeholder: 'Reason (optional)',
              fill: palette.bg2,
              autofocus: true,
            ),
            const SizedBox(height: 15),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Back',
                    color: AppColors.secondary,
                    onPressed: () => setState(() => _forcingTarget = null),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppButton(
                    label: 'Continue',
                    icon: Icons.admin_panel_settings_outlined,
                    loading: widget.working,
                    destructive: true,
                    onPressed: () => widget.onForceStatus(
                      _forcingTarget!,
                      _reason.text.trim().isEmpty ? null : _reason.text.trim(),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ],
            ),
          ] else ...[
            // Full width, one per row: this is the button somebody reaches for
            // twenty times a service, and it should be the easiest thing on the
            // sheet to hit without looking.
            for (final status in forward) ...[
              AppButton(
                label: 'Promote to ${status.label.toLowerCase()}',
                icon: Icons.arrow_forward,
                color: colourFor(status),
                expand: true,
                onPressed: widget.working
                    ? null
                    : () {
                        // **Delivered means the money changed hands.**
                        //
                        // An order marked delivered while still unpaid is one
                        // nobody will ever chase: it leaves the queue, the
                        // cash-up does not know about it, and the difference
                        // turns up as a shortfall in the drawer with no order
                        // to attach it to. The driver took cash or a card at
                        // the door - this is the moment that gets recorded.
                        if (status == OrderStatus.delivered &&
                            order != null &&
                            !order.isPaid) {
                          setState(() => _needsPayment = status);
                        } else {
                          widget.onPick(status, null, null);
                        }
                      },
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
              const SizedBox(height: 10),
            ],

            // Below the promote button, and smaller, because they are the
            // rare answer - but still in their own colours. Both take a reason,
            // which is what makes them hard to hit by accident.
            if (failures.isNotEmpty)
              Row(
                children: [
                  for (final status in failures) ...[
                    Expanded(
                      child: AppButton(
                        // Their own colour, not a neutral one. These are the
                        // two buttons that end an order somebody is waiting
                        // for, and the colour is the warning - the reason
                        // prompt behind them is the second one.
                        label: status.label,
                        color: colourFor(status),
                        onPressed: widget.working
                            ? null
                            : () => setState(() => _needsReason = status),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                    if (status != failures.last) const SizedBox(width: 10),
                  ],
                ],
              ),

            if (order != null && allowed.isEmpty)
              Text(
                '${order.status.label} is final. This order cannot move again.',
                style: AppText.label.copyWith(color: palette.text2),
              ),

            // Manager override, reached from any status including a
            // terminal one — see widget.onForceStatus.
            if (order != null) ...[
              const SizedBox(height: 20),
              const Rule(),
              const SizedBox(height: 10),
              InkWell(
                onTap: () => setState(() => _forceOpen = !_forceOpen),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Force a different status',
                      style: AppText.label.copyWith(color: palette.text2),
                    ),
                    Icon(
                      _forceOpen
                          ? Icons.expand_less
                          : Icons.admin_panel_settings_outlined,
                      color: palette.text2,
                      size: 18,
                    ),
                  ],
                ),
              ),
              if (_forceOpen) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final status in OrderStatus.filterOrder)
                      if (status != order.status)
                        AppButton(
                          label: status.label,
                          color: AppColors.secondary,
                          onPressed: widget.working
                              ? null
                              : () => setState(() => _forcingTarget = status),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                  ],
                ),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

/// Offering the order to drivers, and seeing who said what.
class _DispatchCard extends ConsumerStatefulWidget {
  const _DispatchCard({required this.order, required this.storeId});

  final Order order;
  final String storeId;

  @override
  ConsumerState<_DispatchCard> createState() => _DispatchCardState();
}

class _DispatchCardState extends ConsumerState<_DispatchCard> {
  bool _working = false;
  List<OrderAssignment>? _assignments;

  /// Where the driver was last seen, from this order's live stream.
  DriverLocationEvent? _driverAt;
  StreamSubscription<OrderEvent>? _events;

  @override
  void initState() {
    super.initState();
    _load();
    _watch();
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  /// Opens the order's own feed, for as long as this card is on screen.
  ///
  /// Not the store-wide feed: that one carries status changes for the whole
  /// queue, and subscribing every open drawer to every driver's position would
  /// be most of the traffic and none of the use. This closes when the drawer
  /// does.
  void _watch() {
    if (widget.order.status.isTerminal) return;

    _events = ref
        .read(backendProvider)
        .orderEvents(widget.order.id)
        .listen(
          (event) {
            if (!mounted) return;
            switch (event) {
              case DriverLocationEvent():
                setState(() => _driverAt = event);
              case OrderStatusEvent():
                // The drawer already reloads the order on a status change through
                // its own path; duplicating that here would double every refresh.
                break;
              case DriverOfferEvent():
              case RideOfferEvent():
              case RideStatusEvent():
                // Only the driver's own feed carries any of these, and this
                // is a shop's view of one order. Listed because the union is
                // sealed: the compiler asks every consumer about a new frame,
                // which is the point of sealing it.
                break;
            }
          },
          // A dropped feed costs the map, not the card. The driver's name and
          // number are the part somebody actually rings, and they are already here.
          onError: (Object _) {},
          cancelOnError: false,
        );
  }

  /// Where this order is going, when it was placed with a pin.
  ({double lat, double lon})? get _destination {
    final lat = widget.order.deliveryLatitude;
    final lon = widget.order.deliveryLongitude;
    if (lat == null || lon == null) return null;
    return (lat: lat, lon: lon);
  }

  Future<void> _load() async {
    try {
      final list = await ref
          .read(backendProvider)
          .orderAssignments(widget.order.id);
      if (mounted) setState(() => _assignments = list);
    } on ApiException {
      if (mounted) setState(() => _assignments = const []);
    }
  }

  Future<void> _offer() async {
    setState(() => _working = true);
    try {
      final made = await ref.read(backendProvider).offerOrder(widget.order.id);
      if (!mounted) return;
      setState(() => _working = false);
      // An empty list means nobody is on shift. That is a fact about the
      // moment, not a failure — the server's sweeper keeps trying — so it
      // reads as information rather than as an error.
      showToast(
        context,
        made.isEmpty
            ? 'No drivers on shift. It will keep trying.'
            : 'Offered to ${made.length} driver${made.length == 1 ? '' : 's'}.',
      );
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _working = false);
      showToast(context, e.displayMessage, isError: true);
    }
  }

  Future<void> _release() async {
    setState(() => _working = true);
    try {
      await ref.read(backendProvider).releaseOrder(widget.order.id);
      ref.invalidate(orderDetailProvider(widget.order.id));
      if (!mounted) return;
      setState(() => _working = false);
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _working = false);
      showToast(context, e.displayMessage, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final order = widget.order;
    final assignments = _assignments ?? const <OrderAssignment>[];

    return _Card(
      children: [
        if (order.driverName != null) ...[
          // A face, because the person this identifies is about to walk in and
          // ask for the bag. A name in a list does not help whoever is at the
          // counter pick them out of three people at the door.
          Row(
            children: [
              PersonAvatar(name: order.driverName!, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      order.driverName!,
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    if (order.driverPhone != null)
                      Text(
                        order.driverPhone!,
                        style: AppText.label.copyWith(color: palette.text2),
                      ),
                  ],
                ),
              ),
            ],
          ),
          // Only once somebody is actually on the way. Before that a driver's
          // last position is wherever they finished their previous delivery,
          // and drawing it would have the counter watching an unrelated pin.
          if (order.status == OrderStatus.outForDelivery) ...[
            const SizedBox(height: 12),
            DriverTrackerMap(
              driverAt: _driverAt,
              destination: _destination,
              driverName: order.driverName,
            ),
          ],
        ] else
          Text(
            order.isPos
                ? 'A till sale has nothing to dispatch.'
                : 'Nobody is carrying this yet.',
            style: AppText.body.copyWith(color: palette.text2),
          ),
        if (assignments.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Rule(),
          const SizedBox(height: 8),
          for (final a in assignments)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      a.driverName ?? a.driverId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.label.copyWith(color: palette.text),
                    ),
                  ),
                  Text(
                    a.status.label,
                    style: AppText.label.copyWith(color: palette.text2),
                  ),
                ],
              ),
            ),
        ],
        if (!order.isPos && !order.status.isTerminal) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              if (order.driverId == null)
                Expanded(
                  child: AppButton(
                    label: 'Offer to drivers',
                    icon: Icons.delivery_dining,
                    loading: _working,
                    onPressed: _offer,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                )
              else
                Expanded(
                  child: AppButton(
                    label: 'Take it back',
                    icon: Icons.undo,
                    destructive: true,
                    loading: _working,
                    onPressed: _release,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({required this.item, required this.currency});

  final OrderItem item;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return _Card(
      children: [
        _Row(
          label: '${item.quantity} × ${item.productName}',
          value: formatMoney(item.lineTotalCents, currency),
        ),
        if (item.options.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            item.optionsSummary,
            style: AppText.label.copyWith(color: palette.text2),
          ),
        ],
        if (item.notes != null) ...[
          const SizedBox(height: 4),
          Text(
            item.notes!,
            style: AppText.label.copyWith(color: AppColors.primary),
          ),
        ],
      ],
    );
  }
}

/// Settling up on an order that was not paid at the till.
///
/// **Why an order can be unpaid at all.** A counter sale takes the money as it
/// is rung up, so it is paid before it exists. Everything else is not: an app
/// order that arrives to be paid on delivery, a phone order somebody collects,
/// a delivery where the card machine failed at the door and the driver took
/// cash. Until now the queue could show "Unpaid" and offer nothing to do about
/// it, so the shop's own records said an order it had been paid for was owed.
///
/// Recording it takes a method, because "paid" without one is useless to a
/// cash-up: the drawer either has the notes in it or it does not.
class _PaymentAction extends ConsumerStatefulWidget {
  const _PaymentAction({required this.order, required this.onPaid});

  final Order order;

  /// Reloads the order behind this sheet, so the row it came from stops
  /// saying "Unpaid" the moment it is not.
  final VoidCallback onPaid;

  @override
  ConsumerState<_PaymentAction> createState() => _PaymentActionState();
}

class _PaymentActionState extends ConsumerState<_PaymentAction> {
  bool _busy = false;
  String? _problem;

  @override
  Widget build(BuildContext context) {
    // Nothing to do for an order that is already settled. A refund is a
    // different act with different consequences and is not this button.
    if (widget.order.isPaid) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              for (final method in const ['cash', 'card'])
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: method == 'cash' ? 8 : 0),
                    child: AppButton(
                      label: method == 'cash' ? 'Paid cash' : 'Paid card',
                      icon: method == 'cash'
                          ? Icons.payments_outlined
                          : Icons.credit_card,
                      loading: _busy,
                      color: AppColors.secondary,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      onPressed: () => _record(method),
                    ),
                  ),
                ),
            ],
          ),
          if (_problem != null) ...[
            const SizedBox(height: 8),
            Text(
              _problem!,
              style: AppText.micro.copyWith(color: AppColors.error),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _record(String method) async {
    if (_busy) return;

    final go = await confirmAction(
      context,
      title: 'Mark as paid by ${method == 'cash' ? 'cash' : 'card'}?',
      detail:
          'This records the payment against the order. It is what the '
          'cash-up and the day\'s takings will show.',
      confirmLabel: 'Record it',
      destructive: false,
    );
    if (!go || !mounted) return;

    setState(() {
      _busy = true;
      _problem = null;
    });

    try {
      await ref
          .read(backendProvider)
          .recordPayment(
            widget.order.id,
            PaymentRequest(
              // Minted here and never reused: the server dedupes on it, so a
              // tap that times out and is repeated cannot record twice.
              clientPaymentId: const Uuid().v4(),
              paymentStatus: PaymentStatus.paid,
              paymentMethod: method,
            ),
          );
      if (!mounted) return;
      // The detail reads from the order it was given, so the queue behind it
      // has to be the thing that refreshes.
      ref.invalidate(rolesProvider);
      setState(() => _busy = false);
      widget.onPaid();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = e.displayMessage;
      });
    }
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 5, 10, 5),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, this.emphasis = false});

  final String label;
  final String value;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: AppText.bodyStrong.copyWith(color: palette.text),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: (emphasis ? AppText.bodyStrong : AppText.body).copyWith(
                color: palette.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
