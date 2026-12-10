import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/order.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/confirm.dart';
import '../../widgets/states.dart';
import 'order_alert.dart';
import 'order_detail.dart';
import 'orders_controller.dart';
import 'store_status.dart';
import 'status_colour.dart';
import '../../widgets/live_pill.dart';

/// The live order queue — the screen this app exists for.
///
/// `components/POS/OrdersView.tsx`, with the React app's Firestore list
/// replaced by a store feed and its five hardcoded status names replaced by the
/// server's actual machine.
class OrdersScreen extends ConsumerStatefulWidget {
  const OrdersScreen({super.key});

  @override
  ConsumerState<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends ConsumerState<OrdersScreen> {
  final _search = TextEditingController();
  String? _openOrderId;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final r = Responsive.of(context);
    final membership = ref.watch(activeStoreProvider);

    if (membership == null) {
      return const EmptyState(
        title: 'No store selected',
        detail: 'Pick a store from the account screen to see its queue.',
      );
    }

    final controller = ref.watch(
      ordersControllerProvider(membership.storeId).notifier,
    );
    final state = ref.watch(ordersControllerProvider(membership.storeId));

    return Stack(
      children: [
        Container(
          decoration: BoxDecoration(
            color: palette.bg,
            borderRadius: BorderRadius.circular(25),
          ),
          child: Column(
            children: [
              // The search box sits on the header line, in the room the store
              // name used to take. The name is not something anybody reads
              // twice a minute; the search is, and it was costing a whole row
              // of a screen that is mostly list.
              _Header(
                live: state.live,
                storeId: membership.storeId,
                search: AppInput(
                  controller: _search,
                  placeholder: 'Search customers, numbers',
                  fill: palette.card,
                  onChanged: controller.setSearch,
                ),
              ),
              // Left, like everything else in this column. A Column
              // centres its children by default, so the shop name sat in the
              // middle of a screen whose every other line starts at the
              // margin.
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Text(
                    membership.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                ),
              ),
              Expanded(
                child: state.loading && state.orders.isEmpty
                    ? const Loading()
                    : state.error != null && state.orders.isEmpty
                    ? ErrorState(error: state.error!, onRetry: controller.load)
                    : r.isPhone
                    ? Column(
                        children: [
                          StatusFilters(
                            counts: state.counts,
                            selected: state.filter,
                            horizontal: true,
                            onSelect: controller.setFilter,
                          ),
                          Expanded(child: _list(state, controller)),
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: StatusFilters(
                              counts: state.counts,
                              selected: state.filter,
                              horizontal: false,
                              onSelect: controller.setFilter,
                            ),
                          ),
                          Expanded(flex: 3, child: _list(state, controller)),
                        ],
                      ),
              ),
            ],
          ),
        ),
        LivePill(live: state.live),
        if (_openOrderId != null)
          OrderDetailDrawer(
            orderId: _openOrderId!,
            storeId: membership.storeId,
            onDismiss: () => setState(() => _openOrderId = null),
          ),
      ],
    );
  }

  Widget _list(OrdersState state, OrdersController controller) {
    final orders = state.visible;
    if (orders.isEmpty) {
      return EmptyState(
        title: state.filter == null
            ? 'Nothing cooking'
            : 'No ${state.filter!.label.toLowerCase()} orders',
        detail: state.filter == null && state.search.isEmpty
            ? 'New orders appear here on their own.'
            : null,
      );
    }

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: controller.load,
      child: ListView.separated(
        padding: EdgeInsets.fromLTRB(
          10,
          10,
          10,
          10 + LivePill.scrollInset(context),
        ),
        itemCount: orders.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final order = orders[index];
          return OrderRow(
            order: order,
            onTap: () => setState(() => _openOrderId = order.id),
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.live,
    required this.storeId,
    required this.search,
  });

  final bool live;
  final String storeId;
  final Widget search;

  @override
  Widget build(BuildContext context) {
    // No "Orders" heading. The rail already says which screen this is, and a
    // word repeated at the top of every screen is furniture.
    //
    // **On a phone the controls lose their words.** A search box and four
    // labelled controls is a tablet's worth of row; on a handset it overflowed.
    // The icons carry the same states — a scooter, shutters, a bell, a dot —
    // and each keeps its tooltip and its full-size tap target, so what goes is
    // the reading, not the reach.
    final compact = Responsive.of(context).isPhone;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 14, 8),
      child: Row(
        children: [
          Expanded(child: search),
          const SizedBox(width: 10),
          _DriverCount(storeId: storeId, compact: compact),
          _TakingOrders(storeId: storeId, compact: compact),
          // The bell and the dot float above the navigation on a phone - see
          // LivePill - so the header keeps only what acts on the queue.
          if (!compact) ...[
            const _AlertToggle(),
            const SizedBox(width: 6),
            _LiveDot(live: live),
          ],
        ],
      ),
    );
  }
}

/// The shape every control on the header line takes.
///
/// **A tap target, not a glyph.** These were an icon and a word inside an
/// InkResponse, which hit-tests the child — so the target was the size of the
/// text and missing it did nothing. On a counter, with one hand, that reads as
/// a button that needs pressing three times. Padding here is what makes them
/// reliably pressable, and `HitTestBehavior.opaque` means the gap between the
/// icon and its label is part of the button rather than a hole in it.
class _HeaderAction extends StatelessWidget {
  const _HeaderAction({required this.onTap, required this.child, this.tooltip});

  final VoidCallback? onTap;
  final Widget child;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        // Comfortably past the 48dp Material minimum in the direction that
        // matters, and wide enough that the label is part of the target.
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        child: child,
      ),
    );

    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// How many drivers this shop can reach, beside the queue that needs them.
///
/// A shop finds out that nobody is on shift by watching a delivery sit
/// unassigned for ten minutes. This is the same fact, ten minutes earlier.
///
/// Amber rather than red when the only drivers are busy: somebody IS working,
/// and the shop is deciding whether to wait, not whether to stop.
class _DriverCount extends ConsumerWidget {
  const _DriverCount({required this.storeId, this.compact = false});

  final String storeId;

  /// Icon only. The count is still in the tooltip.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final status = ref.watch(storeStatusProvider(storeId));
    final drivers = status.availability;

    // Hidden while loading, and hidden when the count could not be fetched at
    // all — "No drivers" is a claim, and this must not make it on the strength
    // of a failed request.
    if (status.loading || !status.driversKnown) return const SizedBox.shrink();

    // Amber, not red, and filled rather than a bare icon.
    //
    // **Nobody on shift is not a fault.** It is a fact a shop has to notice and
    // decide about — wait, or stop offering delivery — and red is the colour
    // this app uses for something being wrong. An alarm that fires on a normal
    // Tuesday evening is an alarm nobody reads by Friday.
    final (colour, label) = switch (drivers) {
      _ when drivers.isEmpty => (_amber, 'No drivers'),
      _ when drivers.available == 0 => (_amber, 'All ${drivers.busy} busy'),
      _ => (AppColors.primary, '${drivers.available} free'),
    };

    // Filled only when there is nobody free, so the one state worth acting on
    // is the one that carries weight.
    final wanted = drivers.available == 0;

    return _HeaderAction(
      // Nothing to press: this reports, it does not act. It still takes the
      // same padding so the row of controls lines up.
      onTap: null,
      tooltip: drivers.located
          ? 'Drivers within ${drivers.radiusKm.round()}km · '
                '${drivers.available} free, ${drivers.busy} on a job'
          : 'This shop has no map location, so this is every driver: '
                '${drivers.available} free, ${drivers.busy} on a job',
      child: Container(
        padding: wanted
            ? const EdgeInsets.symmetric(horizontal: 9, vertical: 5)
            : EdgeInsets.zero,
        decoration: wanted
            ? BoxDecoration(
                color: _amber.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(8),
              )
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.delivery_dining_outlined, size: 19, color: colour),
            if (!compact) ...[
              const SizedBox(width: 6),
              Text(
                label,
                style: AppText.label.copyWith(
                  color: wanted ? colour : palette.text2,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Not on the palette: this is the one place the app says "worth noticing"
/// rather than "wrong", and neither primary nor error means that.
const _amber = Color(0xFFE0A33A);

/// The shop's own shutters.
///
/// Here rather than only in the store settings because closing is a decision
/// made at the counter, in the middle of service, by whoever can see that the
/// kitchen is thirty minutes behind — and asking them to find it three screens
/// away means the orders keep arriving while they look.
class _TakingOrders extends ConsumerWidget {
  const _TakingOrders({required this.storeId, this.compact = false});

  final String storeId;

  /// Icon only, as on the driver count.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final status = ref.watch(storeStatusProvider(storeId));

    // Needs the store itself; without it there is nothing to toggle and no
    // honest state to render.
    if (status.loading || status.store == null) return const SizedBox.shrink();

    final open = status.isOpen;

    return _HeaderAction(
      tooltip: open
          ? 'Taking orders. Tap to stop.'
          : 'Not taking orders. Tap to start.',
      onTap: status.busy ? null : () => _toggle(context, ref, open),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            open ? Icons.storefront : Icons.block,
            size: 19,
            color: open ? AppColors.primary : AppColors.error,
          ),
          if (!compact) ...[
            const SizedBox(width: 6),
            Text(
              open ? 'Taking orders' : 'Closed',
              style: AppText.label.copyWith(
                color: status.busy ? palette.hint : palette.text2,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Asks first.
  ///
  /// **Both directions, and that is deliberate.** Closing turns away every
  /// customer until somebody notices, and opening a shop that is not ready
  /// starts a queue nobody is cooking for — this is not a preference toggle
  /// sitting in a settings screen, it is the shutters, one tap from the
  /// order list somebody is already tapping at.
  Future<void> _toggle(BuildContext context, WidgetRef ref, bool open) async {
    final confirmed = await confirmAction(
      context,
      title: open ? 'Stop taking orders?' : 'Start taking orders?',
      detail: open
          ? 'Customers will not be able to order from this shop until you '
                'turn it back on. Orders already in the queue are unaffected.'
          : 'This shop will start appearing to customers again, and new '
                'orders will arrive in this queue.',
      confirmLabel: open ? 'Stop' : 'Start',
      destructive: open,
    );
    if (!confirmed) return;

    await ref.read(storeStatusProvider(storeId).notifier).setOpen(!open);
  }
}

/// Turns the incoming-order sound on and off.
///
/// Here rather than buried in settings: the person who needs it silenced is
/// the person standing in front of it when it goes off, and they should not
/// have to go looking. A bell with a line through it says the state without a
/// label.
class _AlertToggle extends ConsumerStatefulWidget {
  const _AlertToggle();

  @override
  ConsumerState<_AlertToggle> createState() => _AlertToggleState();
}

class _AlertToggleState extends ConsumerState<_AlertToggle> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final alert = ref.watch(orderAlertProvider);

    return _HeaderAction(
      tooltip: alert.enabled ? 'Sound on' : 'Sound off',
      onTap: () async {
        await alert.setEnabled(!alert.enabled);
        // Ring once when switching it back on, so it is obvious what the
        // control does and how loud the device currently is.
        if (alert.enabled) await alert.ring();
        if (mounted) setState(() {});
      },
      child: Icon(
        alert.enabled
            ? Icons.notifications_active_outlined
            : Icons.notifications_off_outlined,
        size: 22,
        color: alert.enabled ? AppColors.primary : palette.text2,
      ),
    );
  }
}

/// Whether the feed is connected.
///
/// A queue that has silently lost its stream looks exactly like a quiet
/// service, and the difference is whether the next order will appear without
/// somebody pulling to refresh. Worth eight pixels.
class _LiveDot extends StatelessWidget {
  const _LiveDot({required this.live});

  final bool live;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 8,
          width: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: live ? AppColors.primary : AppColors.error,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          live ? 'Live' : 'Reconnecting',
          style: AppText.label.copyWith(color: palette.text2),
        ),
      ],
    );
  }
}

/// The status chips - Working, then one per status, each with its count.
///
/// Takes counts rather than an OrdersState so the coordinator screen can pass
/// the sum across the shops it watches. Public for that reason and no other.
class StatusFilters extends StatelessWidget {
  const StatusFilters({
    required this.counts,
    required this.selected,
    required this.horizontal,
    required this.onSelect,
    super.key,
  });

  final Map<OrderStatus, int> counts;
  final OrderStatus? selected;
  final bool horizontal;
  final ValueChanged<OrderStatus?> onSelect;

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[
      _FilterChip(
        label: 'Working',
        colour: AppColors.primary,
        count: OrderStatus.active.fold(0, (n, s) => n + (counts[s] ?? 0)),
        selected: selected == null,
        onTap: () => onSelect(null),
      ),
      for (final status in OrderStatus.filterOrder)
        _FilterChip(
          label: status.label,
          colour: colourFor(status),
          count: counts[status] ?? 0,
          selected: selected == status,
          onTap: () => onSelect(status),
        ),
    ];

    if (horizontal) {
      return SizedBox(
        height: 46,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          itemCount: chips.length,
          separatorBuilder: (_, _) => const SizedBox(width: 5),
          itemBuilder: (_, i) => chips[i],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in chips) ...[c, const SizedBox(height: 4)],
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.colour,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color colour;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    // **A bar, not a fill.** These are tab navigation, and the rest of the app
    // marks the current tab with a rule rather than a filled lozenge — a
    // lozenge is this app's language for a CHOICE, where each option answers a
    // question. Vertically an underline has nowhere to go, so the rule turns
    // on its side and becomes a bar down the leading edge.
    final marker = Container(
      width: 3,
      height: 22,
      decoration: BoxDecoration(
        color: selected ? AppColors.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(2),
      ),
    );

    return HighlightTile(
      onTap: onTap,
      radius: 10,
      padding: const EdgeInsets.fromLTRB(0, 8, 10, 8),
      color: Colors.transparent,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          marker,
          const SizedBox(width: 10),
          Container(
            height: 10,
            width: 10,
            decoration: BoxDecoration(shape: BoxShape.circle, color: colour),
          ),
          const SizedBox(width: 10),
          Text(
            label,
            style: (selected ? AppText.bodyStrong : AppText.body).copyWith(
              color: selected ? palette.text : palette.text2,
            ),
          ),
          const SizedBox(width: 8),
          Text('$count', style: AppText.label.copyWith(color: palette.text2)),
        ],
      ),
    );
  }
}

/// One order in a queue.
///
/// Public because the coordinator screen shows the same thing: somebody moving
/// between a shop's own queue and a merged one across five shops is looking at
/// the same orders, and two card designs for that would mean learning where the
/// total is twice. The only difference is [storeName], which a shop's own
/// screen has no use for.
class OrderRow extends StatelessWidget {
  const OrderRow({
    required this.order,
    required this.onTap,
    this.storeName,
    super.key,
  });

  final Order order;
  final VoidCallback onTap;

  /// Whose kitchen is cooking it, for a screen watching several.
  ///
  /// Above the customer's name rather than beside it: a number and a name mean
  /// nothing across five queues if you cannot see which shop they belong to,
  /// and it has to be readable before the eye reaches the row's content.
  final String? storeName;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return HighlightTile(
      onTap: onTap,
      radius: 20,
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (storeName != null) ...[
            Text(
              storeName!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.micro.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 2),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  order.customerName.isEmpty ? 'Counter' : order.customerName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
              ),
              Text(
                formatMoney(order.totalCents, order.currency),
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _StatusPill(status: order.status),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${order.orderNumber} · '
                  '${FulfilmentType.label(order.fulfilmentType)}'
                  '${order.isPos ? ' · Till' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              ),
              Text(
                DateFormat.Hm().format(order.createdAt),
                style: AppText.label.copyWith(color: palette.text2),
              ),
            ],
          ),
          if (order.driverName != null) ...[
            const SizedBox(height: 6),
            Text(
              'Driver: ${order.driverName}',
              style: AppText.label.copyWith(color: palette.text2),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colourFor(status),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        status.label,
        style: AppText.micro.copyWith(color: onColourFor(status)),
      ),
    );
  }
}
