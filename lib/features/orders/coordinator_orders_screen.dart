import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/order.dart';
import '../../models/roles.dart';
import '../../widgets/states.dart';
import 'order_detail.dart';
import 'orders_controller.dart';
import '../../widgets/live_pill.dart';
import '../../core/responsive.dart';
import 'orders_screen.dart';
import '../../widgets/info_note.dart';
import 'coordinator_drivers.dart';

/// Several shops' order queues, in one list.
///
/// **For shops with no device of their own.** One person watches a handful of
/// queues and moves each order along - confirmed, preparing, ready - until a
/// driver takes it. After that the order is the driver's and this screen is
/// done with it.
///
/// There is no till here, no cash-up and no card machine. Somebody working five
/// queues is not standing at any of their counters, and a drawer nobody is at
/// cannot be reconciled - so offering the buttons would be offering questions
/// with no answer.
///
/// **One controller per store, not one query across stores.** Each shop's queue
/// already has a controller with its own live feed, and reusing them means a
/// coordinator sees exactly what the shop's own screen would, at the same
/// moment, with no second code path to keep in step. The cost is N streams,
/// which is the cost of watching N shops.
class CoordinatorOrdersScreen extends ConsumerStatefulWidget {
  const CoordinatorOrdersScreen({super.key});

  @override
  ConsumerState<CoordinatorOrdersScreen> createState() =>
      _CoordinatorOrdersScreenState();
}

class _CoordinatorOrdersScreenState
    extends ConsumerState<CoordinatorOrdersScreen> {
  String? _openOrderId;
  String? _openStoreId;

  /// Null for "every shop", otherwise the one being looked at.
  String? _onlyStore;

  /// The coordinator's own status filter, not any shop's - see
  /// [OrdersState.matching].
  OrderStatus? _status;

  @override
  Widget build(BuildContext context) {
    final roles = ref.watch(rolesProvider).valueOrNull;
    final stores = roles?.coordinated ?? const <StaffMembership>[];

    if (stores.isEmpty) {
      return const EmptyState(
        title: 'No stores assigned',
        detail: 'An administrator adds you to the stores you coordinate.',
      );
    }

    // Watched here, so a change in any of them rebuilds the merged list.
    final states = {
      for (final store in stores)
        store: ref.watch(ordersControllerProvider(store.storeId)),
    };

    final loading = states.values.every((s) => s.loading && s.orders.isEmpty);
    if (loading) return const Loading();

    final queues = {
      for (final entry in states.entries)
        entry.key: coordinatorQueue(entry.value, _status),
    };
    final counts = coordinatorCounts(states.values);

    final rows =
        <({StaffMembership store, Order order})>[
          for (final entry in queues.entries)
            if (_onlyStore == null || _onlyStore == entry.key.storeId)
              for (final order in entry.value) (store: entry.key, order: order),
        ]..sort((a, b) {
          // Oldest first: the queue is a queue, and the order that has been
          // waiting longest is the one somebody is asking about.
          return a.order.createdAt.compareTo(b.order.createdAt);
        });

    final phone = Responsive.of(context).isPhone;

    final filters = StatusFilters(
      counts: counts,
      selected: _status,
      horizontal: phone,
      onSelect: (s) => setState(() => _status = s),
    );

    final list = rows.isEmpty
        ? EmptyState(
            title: _status == null
                ? 'Nothing cooking'
                : 'No ${_status!.label.toLowerCase()} orders',
            detail: _status == null
                ? 'New orders appear here on their own.'
                : 'Nothing at that status in the shops you watch.',
          )
        : RefreshIndicator(
            color: AppColors.primary,
            onRefresh: () async {
              for (final store in stores) {
                await ref
                    .read(ordersControllerProvider(store.storeId).notifier)
                    .load();
              }
            },
            child: ListView.separated(
              padding: EdgeInsets.fromLTRB(
                10,
                10,
                10,
                10 + LivePill.scrollInset(context),
              ),
              itemCount: rows.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final row = rows[i];
                return OrderRow(
                  order: row.order,
                  storeName: row.store.name,
                  onTap: () => setState(() {
                    _openOrderId = row.order.id;
                    _openStoreId = row.store.storeId;
                  }),
                );
              },
            ),
          );

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The shop picker and the driver count on one row: "which of my
            // shops" and "can anyone carry it" are the two questions asked
            // before touching an order, and they belong together above the
            // queue rather than one of them buried in a header.
            Row(
              children: [
                Expanded(
                  child: _StoreFilter(
                    stores: stores,
                    counts: {
                      for (final entry in queues.entries)
                        entry.key.storeId: entry.value.length,
                    },
                    only: _onlyStore,
                    onSelect: (id) => setState(() => _onlyStore = id),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(0, 8, 10, 4),
                  child: CoordinatorDriverCount(),
                ),
              ],
            ),
            // Said as a note rather than only in the empty state, because
            // the surprising case is the busy one: a coordinator comparing
            // this against a shop's own screen sees two different numbers and
            // needs to know why. Dismissible, because it is only surprising
            // once.
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: InfoNote(
                id: 'coordinator.counter-sales-hidden',
                'Sales rung up at a till are not shown here - they are already '
                'paid for and have nothing to dispatch.',
              ),
            ),
            // Same shape as a shop's own queue: chips over the list on a
            // handset, a column beside it where there is width for one.
            Expanded(
              child: phone
                  ? Column(
                      children: [
                        filters,
                        Expanded(child: list),
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: filters),
                        Expanded(flex: 3, child: list),
                      ],
                    ),
            ),
          ],
        ),
        // Live when every shop's feed is: one queue that has silently
        // dropped is the case this is here to make visible, and reporting
        // "live" while one of five is not would hide exactly that.
        LivePill(live: states.values.every((s) => s.live)),
        if (_openOrderId != null && _openStoreId != null)
          OrderDetailDrawer(
            orderId: _openOrderId!,
            storeId: _openStoreId!,
            onDismiss: () => setState(() {
              _openOrderId = null;
              _openStoreId = null;
            }),
          ),
      ],
    );
  }
}

/// What a coordinator works, out of one shop's queue.
///
/// **Counter sales are not a coordinator's work.** A POS order was rung up by
/// somebody standing at that till with the customer in front of them. It is
/// already paid for, it has no delivery to dispatch, and it is marked ready by
/// the same person who took it - nobody remote touches it at any point in its
/// life. Listing it here pads a queue that exists to be worked through with
/// rows that can only be watched, and in a busy shop the counter out-numbers
/// the app several times over.
///
/// Filtered here rather than in the controller, because the controller is the
/// shop's own: the till screen must keep showing the sales it rang up, and one
/// filter serving both would take them off it.
@visibleForTesting
List<Order> coordinatorQueue(OrdersState state, OrderStatus? status) =>
    state.matching(status).where((o) => !o.isPos).toList(growable: false);

/// How many orders sit at each status, across every shop being watched.
///
/// A function beside [coordinatorQueue] rather than a fold over
/// OrdersState.counts, so the two cannot come to disagree about what a queue
/// contains: a chip reading 12 over a list of four rows is the screen arguing
/// with itself, and the reader has no way to tell which half is lying.
///
/// Counts ignore the store dropdown deliberately - narrowing to one shop should
/// not renumber the chips under your finger, and the totals are what say
/// whether looking elsewhere is worthwhile.
@visibleForTesting
Map<OrderStatus, int> coordinatorCounts(Iterable<OrdersState> states) {
  final counts = <OrderStatus, int>{};
  for (final state in states) {
    for (final order in state.orders) {
      if (order.isPos) continue;
      counts[order.status] = (counts[order.status] ?? 0) + 1;
    }
  }
  return counts;
}

/// Which shop is being looked at, and how many are waiting in each.
///
/// **A dropdown, not a row of chips.** The chips were a horizontal scroller
/// whose contents ran off the edge of a phone: a coordinator watching six
/// shops could not see which one was selected without dragging, and the shop
/// they wanted was as likely as not off-screen. A dropdown always shows the
/// current answer, and puts every shop in one list with its count beside it.
/// It also leaves the row above the status chips, which are the control that
/// genuinely wants to be one tap away.
class _StoreFilter extends StatelessWidget {
  const _StoreFilter({
    required this.stores,
    required this.counts,
    required this.only,
    required this.onSelect,
  });

  final List<StaffMembership> stores;
  final Map<String, int> counts;
  final String? only;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final total = counts.values.fold(0, (a, b) => a + b);

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(10),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String?>(
            value: only,
            isExpanded: true,
            borderRadius: BorderRadius.circular(10),
            dropdownColor: palette.card,
            icon: Icon(Icons.expand_more, color: palette.text2),
            style: AppText.bodyStrong.copyWith(color: palette.text),
            items: [
              _item(palette, null, 'All shops', total),
              for (final store in stores)
                _item(
                  palette,
                  store.storeId,
                  store.name,
                  counts[store.storeId] ?? 0,
                ),
            ],
            onChanged: onSelect,
          ),
        ),
      ),
    );
  }

  DropdownMenuItem<String?> _item(
    AppPalette palette,
    String? value,
    String label,
    int count,
  ) {
    return DropdownMenuItem<String?>(
      value: value,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.bodyStrong.copyWith(color: palette.text),
            ),
          ),
          // The count is why somebody opens this list at all - which of the
          // shops they watch has work waiting.
          if (count > 0)
            Text('$count', style: AppText.micro.copyWith(color: palette.text2)),
        ],
      ),
    );
  }
}
