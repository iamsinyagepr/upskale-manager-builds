import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../core/pricing.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/cart.dart';
import '../../models/catalogue.dart';
import '../../models/order.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';

/// Choose the options, then add it — `pages/dashboard/Service.tsx`.
///
/// The reference rolls its own rules: `optionsLimit`, an `indexOf("no ")` test
/// that makes any option starting with "No " exclusive, and a fixed twenty
/// numbered groups. This uses the server's, which are simpler and already
/// enforced at the other end: `min_select` and `max_select` are the whole
/// rule, and `is_required` is just `min_select > 0` computed server-side.
class ItemSheet extends StatefulWidget {
  const ItemSheet({
    super.key,
    required this.product,
    required this.currency,
    required this.onDismiss,
    required this.onAdd,
  });

  final Product product;
  final String currency;
  final VoidCallback onDismiss;
  final void Function(int quantity, List<SelectedOption> selected, String? note)
  onAdd;

  @override
  State<ItemSheet> createState() => _ItemSheetState();
}

class _ItemSheetState extends State<ItemSheet> {
  late List<SelectedOption> _selected;
  final _note = TextEditingController();
  int _quantity = 1;

  @override
  void initState() {
    super.initState();
    // Every `is_default` option, capped at its group's maximum. A required
    // group with NO default gets nothing, which leaves it unanswered and gates
    // the button — auto-selecting a first option to get past that would
    // quietly change what is charged, since options carry price deltas.
    _selected = defaultSelections(widget.product);
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// One unit, options included, priced for a till.
  int get _unit => unitTotal(widget.product, _selected, OrderChannel.pos);

  bool get _complete => selectionComplete(widget.product, _selected);

  List<String> get _blocking =>
      unsatisfiedGroupNames(widget.product, _selected);

  /// Toggles an option within its group, respecting min and max.
  ///
  /// [parent] is null for a top-level group and the option that revealed the
  /// group otherwise, which is how a nested choice gets attached to the branch
  /// it belongs to rather than to the root.
  void _toggle(AddonGroup group, Addon option, {SelectedOption? parent}) {
    setState(() {
      _selected = _toggleIn(_selected, group, option, parent);
    });
  }

  List<SelectedOption> _toggleIn(
    List<SelectedOption> list,
    AddonGroup group,
    Addon option,
    SelectedOption? parent,
  ) {
    if (parent != null) {
      // Descend to the branch that owns this group and toggle inside it.
      return [
        for (final s in list)
          if (identical(s.option, parent.option) &&
              s.option.id == parent.option.id)
            s.copyWith(children: _toggleIn(s.children, group, option, null))
          else
            s.copyWith(children: _toggleIn(s.children, group, option, parent)),
      ];
    }

    final inGroup = list
        .where((s) => s.option.addonGroupId == group.id)
        .toList();
    final already = inGroup.any((s) => s.option.id == option.id);

    if (already) {
      // Deselecting below the minimum is refused rather than allowed and then
      // reported: a required group cannot be emptied by tapping.
      if (inGroup.length <= group.minSelect) return list;
      return list.where((s) => s.option.id != option.id).toList();
    }

    if (group.maxSelect == 1) {
      // Single-select replaces, which is what a radio does — and what somebody
      // tapping a second size means.
      return [
        ...list.where((s) => s.option.addonGroupId != group.id),
        SelectedOption(option: option),
      ];
    }

    if (inGroup.length >= group.maxSelect) return list;
    return [...list, SelectedOption(option: option)];
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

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
              widget.product.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),

          for (final group in widget.product.addonGroups)
            ..._group(group, parent: null),

          if (widget.product.addonGroups.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Rule(),
            const SizedBox(height: 15),
          ],

          AppInput(
            controller: _note,
            placeholder: 'Note for the kitchen',
            fill: palette.bg,
          ),
          const SizedBox(height: 20),

          Row(
            children: [
              SizedBox(
                width: 190,
                child: Row(
                  children: [
                    Expanded(
                      child: AppButton(
                        label: '−',
                        color: AppColors.secondary,
                        radius: 10,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        labelStyle: AppText.title,
                        onPressed: _quantity > 1
                            ? () => setState(() => _quantity--)
                            : null,
                      ),
                    ),
                    Container(
                      width: 56,
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: palette.text,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$_quantity',
                        style: AppText.title.copyWith(color: palette.bg),
                      ),
                    ),
                    Expanded(
                      child: AppButton(
                        label: '+',
                        color: AppColors.secondary,
                        radius: 10,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        labelStyle: AppText.title,
                        onPressed: () => setState(() => _quantity++),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          if (!_complete && _blocking.isNotEmpty) ...[
            const SizedBox(height: 12),
            // Naming the group is the difference between a disabled button and
            // a disabled button somebody can do something about.
            Text(
              'Choose ${_blocking.join(' and ')} first.',
              style: AppText.label.copyWith(color: AppColors.error),
            ),
          ],

          const SizedBox(height: 12),
          AppButton(
            icon: Icons.add_shopping_cart,
            onPressed: _complete
                ? () => widget.onAdd(
                    _quantity,
                    _selected,
                    _note.text.trim().isEmpty ? null : _note.text.trim(),
                  )
                : null,
            expand: true,
            radius: 10,
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Add item',
                  style: AppText.bodyStrong.copyWith(color: AppColors.darkBg2),
                ),
                Text(
                  formatMoney(_unit * _quantity, widget.currency),
                  style: AppText.bodyStrong.copyWith(color: AppColors.darkBg2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// One group and, beneath any chosen option that reveals one, its child.
  List<Widget> _group(AddonGroup group, {required SelectedOption? parent}) {
    final palette = AppPalette.of(context);
    final scope = parent == null ? _selected : parent.children;
    final inGroup = scope
        .where((s) => s.option.addonGroupId == group.id)
        .toList();

    return [
      Padding(
        padding: EdgeInsets.only(bottom: 8, left: parent == null ? 0 : 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                group.name,
                style: AppText.body.copyWith(color: palette.text),
              ),
            ),
            Text(
              _rule(group),
              style: AppText.micro.copyWith(
                color: groupSatisfied(group, inGroup)
                    ? palette.text2
                    : AppColors.error,
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: EdgeInsets.only(bottom: 12, left: parent == null ? 0 : 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in group.options)
              _OptionPill(
                option: option,
                currency: widget.currency,
                selected: inGroup.any((s) => s.option.id == option.id),
                onTap: option.isAvailable
                    ? () => _toggle(group, option, parent: parent)
                    : null,
              ),
          ],
        ),
      ),
      // A follow-up question only exists once the option that asks it is
      // chosen. Rendering it before that would be asking about a drink nobody
      // has said they want.
      for (final chosen in inGroup)
        if (chosen.option.childGroup != null)
          ..._group(chosen.option.childGroup!, parent: chosen),
    ];
  }

  static String _rule(AddonGroup group) {
    if (group.minSelect == 0 && group.maxSelect == 1) return 'optional';
    if (group.minSelect == group.maxSelect) return 'choose ${group.minSelect}';
    if (group.minSelect == 0) return 'up to ${group.maxSelect}';
    return '${group.minSelect}–${group.maxSelect}';
  }
}

class _OptionPill extends StatelessWidget {
  const _OptionPill({
    required this.option,
    required this.currency,
    required this.selected,
    required this.onTap,
  });

  final Addon option;
  final String currency;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Opacity(
      // Sold out renders disabled and struck through, never hidden: an option
      // that vanishes looks like a menu that changed, and the customer asking
      // for it gets told it does not exist rather than that it has run out.
      opacity: option.isAvailable ? 1 : 0.4,
      child: HighlightTile(
        onTap: onTap,
        radius: AppButton.defaultRadius,
        color: selected ? AppColors.primary : AppColors.secondary,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              option.name,
              style: AppText.bodyStrong.copyWith(
                color: selected ? AppColors.darkBg : palette.text,
                decoration: option.isAvailable
                    ? null
                    : TextDecoration.lineThrough,
              ),
            ),
            if (option.priceDeltaCents != 0) ...[
              const SizedBox(width: 8),
              Text(
                formatDelta(option.priceDeltaCents, currency),
                style: AppText.micro.copyWith(
                  color: selected ? AppColors.darkBg : palette.text2,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
