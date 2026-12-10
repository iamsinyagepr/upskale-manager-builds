import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';
import '../core/responsive.dart';

/// A row of tabs: text, with a rule under the current one.
///
/// **Not pills.** A filled lozenge is the app's language for a *choice* — how
/// many times the alert rings, which vehicle a driver has, staff or owner —
/// where every option is an answer to one question and the fill says which
/// answer is given. Navigation is not a question with an answer; it is a
/// statement about where you are, and dressing it as a choice makes a row of
/// destinations read as a row of settings.
///
/// It also scales. Three pills fit; six make a wall of green lozenges, which is
/// the same thing that pushed the nav rail to icons.
class TextTabs<T> extends StatelessWidget {
  const TextTabs({
    super.key,
    required this.tabs,
    required this.active,
    required this.label,
    required this.onSelect,
    this.badge,
    this.scrollable = false,
    this.trailing,
    this.collapseOnPhone = false,
  });

  final List<T> tabs;
  final T active;

  final String Function(T) label;

  /// A count beside the label — an open basket's items, a queue's depth. Null,
  /// or zero, shows nothing.
  final int? Function(T)? badge;

  final ValueChanged<T> onSelect;

  /// For rows that can outgrow the width: open baskets on a phone.
  final bool scrollable;

  /// Sits at the end of the row, outside the tabs. An "add" button, usually.
  final Widget? trailing;

  /// Collapse to a dropdown on a phone.
  ///
  /// Off for rows where the tabs ARE the content and reading them at a glance
  /// is the point - an open basket per tab, say. On for the ordinary case,
  /// where three or four destinations eat a third of a handset's width to say
  /// what one line of text and a chevron says.
  ///
  /// Never for the app's own navigation: that is a bottom bar, and a bottom bar
  /// hidden inside a menu is not navigation.
  final bool collapseOnPhone;

  @override
  Widget build(BuildContext context) {
    if (collapseOnPhone && Responsive.of(context).isPhone && tabs.length > 1) {
      return _Dropdown<T>(
        tabs: tabs,
        active: active,
        label: label,
        badge: badge,
        onSelect: onSelect,
        trailing: trailing,
      );
    }

    final children = [
      for (final tab in tabs)
        _Tab(
          label: label(tab),
          badge: badge?.call(tab),
          selected: tab == active,
          onTap: () => onSelect(tab),
        ),
    ];

    // **The tabs scroll, the trailing control does not.**
    //
    // A fixed Row of tabs plus a Spacer plus a button fits a tablet and
    // overflows a phone — four destinations and "Onboard a store" is wider
    // than a handset, and Flutter answers that with a yellow-and-black bar
    // across the header rather than by making anything smaller. Letting the
    // tab strip take the room that is left and scroll inside it means the
    // action stays reachable at every width, which is the half that must not
    // move: it is the only way to reach the form behind it.
    if (!scrollable) {
      return Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: children),
            ),
          ),
          ?trailing,
        ],
      );
    }

    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: children,
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({
    required this.label,
    required this.badge,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int? badge;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final count = badge ?? 0;

    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(2, 10, 2, 8),
        margin: const EdgeInsets.only(right: 18),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              // The rule is always drawn, transparent when inactive, so a tab
              // does not shift by two pixels as it is selected.
              color: selected ? AppColors.primary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: (selected ? AppText.bodyStrong : AppText.body).copyWith(
                color: selected ? palette.text : palette.text2,
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selected ? AppColors.primary : AppColors.secondary,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$count',
                  style: AppText.micro.copyWith(
                    // Two fills, so the ink follows whichever it is on.
                    color: AppColors.inkOn(
                      selected ? AppColors.primary : AppColors.secondary,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The phone form of [TextTabs]: the active tab as one line, and a menu.
///
/// A dropdown rather than a scrolling strip because the strip's cost is
/// permanent - it holds a row of the screen whether or not anybody is choosing
/// - while a menu costs a tap only when somebody wants one. The trailing action
/// keeps its place beside it, since it is the reason the row exists at all.
class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    required this.tabs,
    required this.active,
    required this.label,
    required this.badge,
    required this.onSelect,
    required this.trailing,
  });

  final List<T> tabs;
  final T active;
  final String Function(T) label;
  final int? Function(T)? badge;
  final ValueChanged<T> onSelect;
  final Widget? trailing;

  String _labelFor(T tab) {
    final count = badge?.call(tab) ?? 0;
    return count > 0 ? '${label(tab)} ($count)' : label(tab);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Row(
      children: [
        Expanded(
          child: PopupMenuButton<T>(
            initialValue: active,
            onSelected: onSelect,
            itemBuilder: (context) => [
              for (final tab in tabs)
                PopupMenuItem(value: tab, child: Text(_labelFor(tab))),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      _labelFor(active),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                  ),
                  Icon(Icons.arrow_drop_down, color: palette.text2),
                ],
              ),
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}
