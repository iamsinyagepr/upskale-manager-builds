import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/stock.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/states.dart';
import '../cashback/cashback_screen.dart';
import 'stock_controller.dart';
import '../../widgets/pane_fab.dart';

/// What is in the back, and what it is for.
///
/// Ordered by what needs doing rather than alphabetically: out of stock first,
/// then low, then everything that is fine. A list of forty ingredients sorted
/// by name buries the two rows somebody has to act on.
///
/// **Counts are never edited directly.** Every change goes through a movement
/// with a reason on it — received, wastage, or a stock-take — because the only
/// question anybody asks about stock is "where did it go", and a number you can
/// type over cannot answer it.
///
/// **Adjusting only.** Tapping an ingredient opens the adjust sheet. Adding an
/// ingredient, linking it to what uses it, its history and deleting it live in
/// the console (the store editor's Stock panel), where the shop is set up.
class StockPane extends ConsumerStatefulWidget {
  const StockPane({super.key, required this.storeId, this.searchTrailing});

  final String storeId;

  /// Sits beside the search box, in the same pinned row — the admin
  /// screen's own store-switcher icon button, so switching shops is
  /// reachable without scrolling back to the top first. Null wherever
  /// [StockPane] is shown for a shop already fixed and nothing to switch
  /// between.
  final Widget? searchTrailing;

  @override
  ConsumerState<StockPane> createState() => StockPaneState();
}

class StockPaneState extends ConsumerState<StockPane> {
  final _search = TextEditingController();
  Ingredient? _moving;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  StockController get _controller =>
      ref.read(stockControllerProvider(widget.storeId).notifier);

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final state = ref.watch(stockControllerProvider(widget.storeId));

    if (state.loading && state.ingredients.isEmpty) return const Loading();
    if (state.error != null && state.ingredients.isEmpty) {
      return ErrorState(error: state.error!, onRetry: _controller.load);
    }

    final attention = state.needsAttention;
    final healthy = state.healthy;

    // Only once there is enough to hunt through. A search box over four
    // ingredients is a control that costs a row and saves nothing; a
    // kitchen with sixty of them cannot work without one.
    final showSearch = state.ingredients.length > 8;
    final showHeaderRow = showSearch || widget.searchTrailing != null;

    return Stack(
      children: [
        CustomScrollView(
          slivers: [
            if (state.notice != null)
              SliverToBoxAdapter(
                child: _Notice(
                  message: state.notice!,
                  onDismiss: _controller.dismissNotice,
                ),
              ),

            // Pinned, so the search box (and the store switcher beside it)
            // stay reachable while the list underneath scrolls — searching
            // sixty ingredients, or switching shops, should not mean
            // scrolling back to the top first.
            if (showHeaderRow)
              SliverPersistentHeader(
                pinned: true,
                delegate: _StickyHeaderDelegate(
                  height: 60,
                  child: Container(
                    color: palette.bg,
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        if (showSearch)
                          Expanded(
                            child: AppInput(
                              controller: _search,
                              placeholder: 'Search ingredients',
                              fill: palette.bg2,
                              onChanged: _controller.setSearch,
                            ),
                          )
                        else
                          const Spacer(),
                        if (widget.searchTrailing != null) ...[
                          const SizedBox(width: 8),
                          widget.searchTrailing!,
                        ],
                      ],
                    ),
                  ),
                ),
              ),

            SliverPadding(
              // 24 was the gap at the end of a list with nothing over it. A
              // floating action needs its own height on top of that.
              padding: EdgeInsets.only(
                bottom: 24 + PaneFab.scrollInset(context),
              ),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  if (state.searchFoundNothing)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 30),
                      child: Column(
                        children: [
                          Text(
                            'Nothing matches that.',
                            style: AppText.bodyStrong.copyWith(
                              color: palette.text,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            // Distinct from "Nothing counted yet" below: an empty
                            // search and an empty store are different facts and must
                            // not read the same.
                            'No ingredient here is called that.',
                            textAlign: TextAlign.center,
                            style: AppText.label.copyWith(color: palette.text2),
                          ),
                        ],
                      ),
                    ),

                  if (state.ingredients.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 30),
                      child: Column(
                        children: [
                          Text(
                            'Nothing counted yet.',
                            style: AppText.bodyStrong.copyWith(
                              color: palette.text,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Ingredients are added, and linked to the items that use '
                            'them, in Tillset. Selling those items takes them off '
                            'the count.',
                            textAlign: TextAlign.center,
                            style: AppText.label.copyWith(color: palette.text2),
                          ),
                        ],
                      ),
                    ),

                  if (attention.isNotEmpty) ...[
                    _SectionTitle('Needs attention'),
                    for (final i in attention)
                      _IngredientRow(
                        ingredient: i,
                        busy: state.busyId == i.id,
                        onMove: () => setState(() => _moving = i),
                      ),
                    const SizedBox(height: 14),
                  ],

                  if (healthy.isNotEmpty) ...[
                    _SectionTitle(
                      attention.isEmpty ? 'Stock' : 'Everything else',
                    ),
                    for (final i in healthy)
                      _IngredientRow(
                        ingredient: i,
                        busy: state.busyId == i.id,
                        onMove: () => setState(() => _moving = i),
                      ),
                  ],
                ]),
              ),
            ),
          ],
        ),

        if (_moving != null)
          _MovementSheet(
            ingredient: _moving!,
            onDismiss: () => setState(() => _moving = null),
            onRecord: (delta, counted, reason, note) async {
              final ok = await _controller.record(
                _moving!.id,
                delta: delta,
                counted: counted,
                reason: reason,
                note: note,
              );
              if (ok && mounted) setState(() => _moving = null);
              return ok;
            },
          ),
      ],
    );
  }
}

/// Keeps the search box pinned at a fixed height while the list scrolls
/// underneath it — see the `SliverPersistentHeader` above.
class _StickyHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _StickyHeaderDelegate({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => child;

  @override
  bool shouldRebuild(covariant _StickyHeaderDelegate oldDelegate) =>
      height != oldDelegate.height || child != oldDelegate.child;
}

/// One ingredient. The whole card is the button: tapping it opens the adjust
/// sheet.
class _IngredientRow extends StatelessWidget {
  const _IngredientRow({
    required this.ingredient,
    required this.busy,
    required this.onMove,
  });

  final Ingredient ingredient;
  final bool busy;
  final VoidCallback onMove;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final i = ingredient;

    final colour = !i.isTracked
        ? palette.text2
        : i.isOut
        ? AppColors.error
        : i.isLow
        ? const Color(0xFFE08B2E)
        : palette.text;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: palette.card,
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
          onTap: busy ? null : onMove,
          borderRadius: BorderRadius.circular(15),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            decoration: BoxDecoration(
              border: palette.edge,
              borderRadius: BorderRadius.circular(15),
            ),
            child: _rowContent(palette, i, colour),
          ),
        ),
      ),
    );
  }

  Widget _rowContent(AppPalette palette, Ingredient i, Color colour) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      i.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    i.isTracked ? i.stock.labelled(i.unit) : 'Not counted',
                    style: AppText.bodyStrong.copyWith(color: colour),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                [
                  if (i.isTracked && i.isOut)
                    'Out'
                  else if (i.isTracked && i.isLow)
                    'Low — under ${i.lowStockThreshold!.labelled(i.unit)}',
                  // What breaks if it runs out, which is the question the
                  // count is being read to answer.
                  if (i.usedBy.isEmpty)
                    'Not linked to anything'
                  else
                    i.usedBy.map((u) => u.name).take(3).join(', ') +
                        (i.usedBy.length > 3 ? ' +${i.usedBy.length - 3}' : ''),
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.micro.copyWith(
                  color: i.isTracked && (i.isOut || i.isLow)
                      ? colour
                      : palette.text2,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        // The card is the button; this says so.
        busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(Icons.tune, size: 20, color: palette.text2),
      ],
    );
  }
}

/// Recording a delivery, a breakage, or a count.
class _MovementSheet extends StatefulWidget {
  const _MovementSheet({
    required this.ingredient,
    required this.onDismiss,
    required this.onRecord,
  });

  final Ingredient ingredient;
  final VoidCallback onDismiss;
  final Future<bool> Function(
    Quantity? delta,
    Quantity? counted,
    StockReason reason,
    String? note,
  )
  onRecord;

  @override
  State<_MovementSheet> createState() => _MovementSheetState();
}

class _MovementSheetState extends State<_MovementSheet> {
  /// What has been keyed, exactly as it was keyed.
  ///
  /// **A keypad rather than the device keyboard.** This is done standing at a
  /// shelf holding a box, on a tablet, often one-handed - and the software
  /// keyboard put a full QWERTY over the sheet to collect four digits, with
  /// the number row the smallest target on it. The same keypad the till uses
  /// for cash is nine large buttons and no ambiguity about what is expected.
  String _typed = '';

  final _note = TextEditingController();
  StockReason _reason = StockReason.received;
  bool _saving = false;

  void _key(String key) {
    setState(() {
      if (key == 'x') {
        _typed = _typed.isEmpty ? '' : _typed.substring(0, _typed.length - 1);
      } else if (key == '.') {
        // One point only. "1.2.5" is not a quantity, and refusing the second
        // is quieter than showing an error for it.
        if (!_typed.contains('.')) _typed += '.';
      } else {
        _typed += key;
      }
    });
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// A stock-take sets the number; everything else moves it.
  bool get _isCount => _reason == StockReason.count;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final i = widget.ingredient;

    return AppSheet(
      open: true,
      onDismiss: widget.onDismiss,
      // A bottom sheet sized to its content, capped at 90% of the screen and
      // scrolling only past that: within a thumb's reach at the shelf, with no
      // dead space under a short form.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          BackButton2(
            onPressed: widget.onDismiss,
            child: Text(
              i.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'On the count: ${i.stock.labelled(i.unit)}',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 14),

          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final r in [...StockReason.settable, StockReason.count])
                InkWell(
                  onTap: () => setState(() => _reason = r),
                  borderRadius: BorderRadius.circular(100),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: _reason == r ? AppColors.primary : palette.bg,
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Text(
                      r.label,
                      style: AppText.micro.copyWith(
                        color: _reason == r
                            ? AppColors.inkOn(AppColors.primary)
                            : palette.text2,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),

          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: palette.bg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _typed.isEmpty
                  ? (_isCount ? 'What is actually there' : 'How much')
                  : '$_typed ${i.unit}',
              style: AppText.title.copyWith(
                color: _typed.isEmpty ? palette.text2 : palette.text,
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(height: 240, child: CashKeypad(onKey: _key)),
          const SizedBox(height: 6),
          Text(switch (_reason) {
            StockReason.received => 'Added to the count.',
            StockReason.wastage => 'Taken off the count.',
            StockReason.count =>
              'Sets the count to this. The difference is recorded as what '
                  'the stock-take found.',
            _ => 'Added to the count. Use a minus for a correction downward.',
          }, style: AppText.micro.copyWith(color: palette.text2)),
          const SizedBox(height: 12),

          AppInput(
            controller: _note,
            placeholder: 'Note (optional)',
            fill: palette.bg,
          ),
          const SizedBox(height: 15),

          AppButton(
            label: 'Record',
            loading: _saving,
            expand: true,
            padding: const EdgeInsets.symmetric(vertical: 14),
            onPressed: _typed.trim().isEmpty
                ? null
                : () async {
                    final amount = Quantity.parse(_typed.trim());
                    setState(() => _saving = true);
                    final ok = await widget.onRecord(
                      _isCount
                          ? null
                          // Wastage is a subtraction however it is typed. Asking
                          // somebody to enter "-3" for three dropped burgers is
                          // an invitation to get the sign wrong.
                          : _reason == StockReason.wastage
                          ? Quantity(-amount.thousandths)
                          : amount,
                      _isCount ? amount : null,
                      _reason,
                      _note.text.trim().isEmpty ? null : _note.text.trim(),
                    );
                    if (!ok && mounted) setState(() => _saving = false);
                  },
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: AppText.label.copyWith(color: AppPalette.of(context).text2),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: AppText.label.copyWith(color: palette.text),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: Icon(Icons.close, size: 18, color: palette.text2),
          ),
        ],
      ),
    );
  }
}
