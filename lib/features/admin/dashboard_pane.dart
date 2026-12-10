import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/order.dart';
import '../../models/order_stats.dart';
import '../../widgets/app_input.dart';
import '../../widgets/states.dart';
import '../orders/status_colour.dart';
import 'admin_controller.dart';

/// Every store's trade, in numbers.
///
/// **One request answers the whole screen.** The figures are aggregated
/// server-side over everything the filter selects, not summed from the page of
/// orders below them — a dashboard that adds up whatever it happens to have
/// loaded reports a total that changes when somebody scrolls, which is worse
/// than no total.
///
/// Every breakdown row is a filter. Tapping "delivery · 41" narrows the whole
/// screen to delivery, figures and list together, because the question after
/// "41 deliveries" is always "which ones".
class DashboardPane extends ConsumerWidget {
  const DashboardPane({super.key, required this.state});

  final AdminState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final controller = ref.read(adminControllerProvider.notifier);
    final stats = state.stats;
    final currency = state.currency;

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        // One box for whatever an operator has: a number, an address, a name.
        // Separate from the store search on the next tab, which narrows a
        // different list entirely.
        _CustomerSearch(
          initial: state.query.customer,
          onSubmit: controller.filterCustomer,
        ),
        if (state.query.isFiltered) ...[
          const SizedBox(height: 10),
          _ActiveFilters(
            query: state.query,
            stores: {for (final s in state.stores) s.id: s.name},
            onClear: controller.clearFilters,
            onDrop: controller.dropFilter,
          ),
        ],
        const SizedBox(height: 14),

        if (stats == null)
          const Loading()
        else if (stats.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Column(
              children: [
                Text(
                  'No orders in this window.',
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
                const SizedBox(height: 6),
                Text(
                  state.query.isFiltered
                      ? 'Widen the filters, or pick a longer range.'
                      : 'Nothing has been ordered yet.',
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              ],
            ),
          )
        else ...[
          _Figures(stats: stats, currency: currency),
          const SizedBox(height: 10),

          // The breakdowns below are all tappable and nothing about a row of
          // numbers says so. Shown only until somebody has used it once —
          // a permanent instruction is furniture.
          if (!state.query.isFiltered)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Icon(
                    Icons.touch_app_outlined,
                    size: 15,
                    color: palette.text2,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Tap any row below to narrow everything on this screen '
                      'to it.',
                      style: AppText.micro.copyWith(color: palette.text2),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),

          if (stats.byDay.length > 1) ...[
            _Trend(stats: stats, currency: currency),
            const SizedBox(height: 16),
          ],

          _Breakdown(
            title: 'Fulfilment',
            buckets: stats.byFulfilment,
            currency: currency,
            selected: state.query.fulfilmentType,
            onTap: controller.filterFulfilment,
          ),
          _Breakdown(
            title: 'Payment',
            buckets: stats.byPayment,
            currency: currency,
            selected: state.query.paymentMethod,
            onTap: controller.filterPayment,
          ),
          _Breakdown(
            title: 'Status',
            buckets: stats.byStatus,
            currency: currency,
            selected: state.query.status?.wire,
            onTap: controller.filterStatus,
            colourFor: (key) => colourFor(OrderStatus.parse(key)),
          ),
          _Breakdown(
            title: 'Channel',
            buckets: stats.byChannel,
            currency: currency,
            selected: state.query.channel,
            onTap: controller.filterChannel,
          ),
          if (stats.byStore.length > 1)
            _Breakdown(
              title: 'Store',
              buckets: stats.byStore,
              currency: currency,
              selected: state.query.storeId,
              onTap: controller.filterStore,
            ),
        ],
      ],
    );
  }
}

/// The four numbers, and the one that is easy to read wrong.
class _Figures extends StatelessWidget {
  const _Figures({required this.stats, required this.currency});

  final OrderStats stats;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // **Four equal columns, not a Wrap.**
          //
          // Wrap spaces items by a fixed gap, so four figures of different
          // widths — "7" against "R1 009,50" — end up unevenly distributed
          // across the row and read as if they were grouped. Equal shares put
          // each label on a predictable spot, which is what makes a row of
          // numbers scannable rather than merely present.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _Figure(label: 'Orders', value: '${stats.orders}'),
              ),
              Expanded(
                child: _Figure(
                  label: 'Taken',
                  value: formatMoney(stats.revenueCents, currency),
                ),
              ),
              Expanded(
                child: _Figure(
                  label: 'Average',
                  value: formatMoney(stats.averageOrderCents, currency),
                ),
              ),
              Expanded(
                child: _Figure(
                  label: 'Customers',
                  value: '${stats.customers}',
                  detail: 'app orders only',
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Drawn in the recessed colour, not in card: this rule sits ON a
          // card now, and a card-coloured hairline on a card is invisible.
          Container(height: 1, color: palette.bg2),
          const SizedBox(height: 12),

          // **The line that stops the fee being counted twice.**
          //
          // markup_cents is already inside the totals above. Showing "taken"
          // and "platform fee" as two figures side by side invites somebody to
          // add them; showing what the stores are owed as the difference says
          // what the split actually is.
          _Split(
            label: 'Stores are owed',
            value: formatMoney(stats.storeEarningsCents, currency),
            emphasis: true,
          ),
          _Split(
            label: 'Platform fee (inside the total)',
            value: formatMoney(stats.markupCents, currency),
          ),
          if (stats.deliveryFeeCents > 0)
            _Split(
              label: 'Delivery fees',
              value: formatMoney(stats.deliveryFeeCents, currency),
            ),
          if (stats.tipCents > 0)
            _Split(label: 'Tips', value: formatMoney(stats.tipCents, currency)),
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, this.detail});

  final String label;
  final String value;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: AppText.micro.copyWith(color: palette.text2)),
        const SizedBox(height: 2),
        Text(value, style: AppText.title.copyWith(color: palette.text)),
        if (detail != null)
          Text(detail!, style: AppText.micro.copyWith(color: palette.text2)),
      ],
    );
  }
}

class _Split extends StatelessWidget {
  const _Split({
    required this.label,
    required this.value,
    this.emphasis = false,
  });

  final String label;
  final String value;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: AppText.label.copyWith(
                color: emphasis ? palette.text : palette.text2,
              ),
            ),
          ),
          Text(
            value,
            style: (emphasis ? AppText.bodyStrong : AppText.label).copyWith(
              color: emphasis ? AppColors.primary : palette.text2,
            ),
          ),
        ],
      ),
    );
  }
}

/// Orders per day, as bars.
///
/// Drawn from the same buckets rather than a charting library: this is one
/// series of at most thirty values, and a dependency to render thirty
/// rectangles is a dependency to keep working for thirty rectangles.
class _Trend extends StatelessWidget {
  const _Trend({required this.stats, required this.currency});

  final OrderStats stats;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final days = stats.byDay;
    final peak = days.fold<int>(1, (m, d) => d.orders > m ? d.orders : m);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'By day',
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              ),
              Text(
                'peak $peak',
                style: AppText.micro.copyWith(color: palette.text2),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 90,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final day in days)
                  Expanded(
                    child: Tooltip(
                      message:
                          '${day.label}: ${day.orders} · '
                          '${formatMoney(day.revenueCents, currency)}',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Container(
                              // A day with one order must not be invisible:
                              // "almost nothing" and "nothing" are different
                              // answers, and a zero-height bar shows neither.
                              height: 6 + 78 * (day.orders / peak),
                              decoration: BoxDecoration(
                                color: AppColors.primary,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                days.first.label.substring(5),
                style: AppText.micro.copyWith(color: palette.text2),
              ),
              const Spacer(),
              Text(
                days.last.label.substring(5),
                style: AppText.micro.copyWith(color: palette.text2),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One breakdown, every row a filter.
class _Breakdown extends StatelessWidget {
  const _Breakdown({
    required this.title,
    required this.buckets,
    required this.currency,
    required this.selected,
    required this.onTap,
    this.colourFor,
  });

  final String title;
  final List<StatBucket> buckets;
  final String currency;
  final String? selected;
  final ValueChanged<String?> onTap;
  final Color Function(String key)? colourFor;

  @override
  Widget build(BuildContext context) {
    if (buckets.isEmpty) return const SizedBox.shrink();
    final palette = AppPalette.of(context);
    final total = buckets.fold<int>(0, (sum, b) => sum + b.orders);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: AppText.label.copyWith(color: palette.text2)),
            const SizedBox(height: 8),
            for (final b in buckets)
              InkWell(
                // Tapping the row that is already the filter clears it, so the
                // way out is the way in.
                onTap: () => onTap(selected == b.key ? null : b.key),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          color: colourFor?.call(b.key) ?? AppColors.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          b.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              (selected == b.key
                                      ? AppText.bodyStrong
                                      : AppText.label)
                                  .copyWith(color: palette.text),
                        ),
                      ),
                      // The share, because "41" means nothing without "of what".
                      Text(
                        '${(100 * b.orders / total).round()}%',
                        style: AppText.micro.copyWith(color: palette.text2),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 40,
                        child: Text(
                          '${b.orders}',
                          textAlign: TextAlign.right,
                          style: AppText.label.copyWith(color: palette.text),
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 92,
                        child: Text(
                          formatMoney(b.revenueCents, currency),
                          textAlign: TextAlign.right,
                          style: AppText.label.copyWith(color: palette.text2),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What is currently narrowing the screen, and how to stop it.
class _ActiveFilters extends StatelessWidget {
  const _ActiveFilters({
    required this.query,
    required this.stores,
    required this.onClear,
    required this.onDrop,
  });

  final OrderQuery query;
  final Map<String, String> stores;
  final VoidCallback onClear;
  final ValueChanged<String> onDrop;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    final chips = <(String, String)>[
      if (query.storeId != null)
        ('store', stores[query.storeId] ?? 'One store'),
      if (query.status != null) ('status', query.status!.label),
      if (query.fulfilmentType != null)
        ('fulfilment', FulfilmentType.label(query.fulfilmentType!)),
      if (query.paymentMethod != null) ('payment', query.paymentMethod!),
      if (query.channel != null) ('channel', query.channel!),
      if (query.customer != null) ('customer', query.customer!),
    ];

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (kind, label) in chips)
          InkWell(
            onTap: () => onDrop(kind),
            borderRadius: BorderRadius.circular(100),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
              decoration: BoxDecoration(
                color: AppColors.secondary,
                borderRadius: BorderRadius.circular(100),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: AppText.micro.copyWith(color: palette.text),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.close, size: 13, color: palette.text),
                ],
              ),
            ),
          ),
        if (chips.length > 1)
          TextButton(
            onPressed: onClear,
            child: Text(
              'Clear all',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          ),
      ],
    );
  }
}

/// Find every order from one person.
class _CustomerSearch extends StatefulWidget {
  const _CustomerSearch({required this.initial, required this.onSubmit});

  final String? initial;
  final ValueChanged<String?> onSubmit;

  @override
  State<_CustomerSearch> createState() => _CustomerSearchState();
}

class _CustomerSearchState extends State<_CustomerSearch> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial ?? '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return AppInput(
      controller: _controller,
      placeholder: 'Customer number, email or name',
      fill: palette.card,
      // On submit rather than on every keystroke: this reaches the server
      // twice — the figures and the list — and a request per character would
      // be twenty round trips for one phone number.
      onSubmitted: widget.onSubmit,
    );
  }
}
