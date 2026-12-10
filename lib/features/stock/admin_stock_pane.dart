import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/states.dart';
import 'stock_pane.dart';

/// Stock, where the person who owns it can see it.
///
/// **It used to be a tab in the menu editor**, which put it in front of every
/// cashier who can edit a menu. That is the wrong hand: an ingredient count is
/// the shop's money sitting on a shelf, and the way it goes wrong is not
/// malice but a busy person typing a plausible number to make a screen stop
/// complaining. Once it is wrong, nothing downstream can tell — a count has no
/// receipt to check it against, only the shelf.
///
/// So the whole surface is here and superuser only. Refilling, linking a
/// recipe and reading the usage are the same authority in three shapes: each
/// of them decides what the numbers mean, and the third is what would catch
/// the first two.
///
/// **The shop is chosen rather than assumed.** Ingredients belong to one shop,
/// and this screen is the one place in the app that is not standing in any of
/// them.
class AdminStockPane extends ConsumerStatefulWidget {
  const AdminStockPane({super.key, required this.stores});

  /// The shops this account administers.
  final List<Store> stores;

  @override
  ConsumerState<AdminStockPane> createState() => _AdminStockPaneState();
}

class _AdminStockPaneState extends ConsumerState<AdminStockPane> {
  String? _storeId;
  bool _pickerOpen = false;

  /// The chosen shop, or the only one there is.
  ///
  /// Asking somebody with one shop which of their one shop they mean is a
  /// question with no information in it.
  String? get _resolved {
    if (_storeId != null) return _storeId;
    return widget.stores.length == 1 ? widget.stores.first.id : null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.stores.isEmpty) {
      return const EmptyState(
        title: 'No shops yet',
        detail:
            'Stock belongs to a shop, so there is nothing to count until '
            'one exists.',
      );
    }

    final storeId = _resolved;

    // A single icon button, wherever it ends up: beside "Search ingredients"
    // once a shop is chosen (see StockPane.searchTrailing), or on its own
    // above "Pick a shop" before one is. Icon-only rather than a name-and-
    // caret button — the picker it opens already names every shop, so this
    // only ever needs to say "change shop", not repeat which one.
    //
    // **Uses the app's default fill, not the muted `secondary` grey the
    // dropdown used to.** AppButton.defaultFill is "black on light, green on
    // dark" specifically so a button is never lost against its own page —
    // secondary grey against the light theme's off-white background read as
    // flat, the same washed-out contrast problem the light theme's own
    // brand-colour fix addressed elsewhere.
    final storeButton = widget.stores.length > 1
        ? AppButton(
            onPressed: () => setState(() => _pickerOpen = true),
            icon: Icons.storefront_outlined,
            padding: const EdgeInsets.all(12),
          )
        : null;

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (storeId == null && storeButton != null) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [storeButton],
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: storeId == null
                  ? const EmptyState(
                      title: 'Pick a shop',
                      detail:
                          'Ingredients and their counts belong to one shop.',
                    )
                  // Keyed by shop, so switching rebuilds the pane rather than
                  // showing one shop's ingredients under another's name
                  // while the new count loads.
                  : StockPane(
                      key: ValueKey(storeId),
                      storeId: storeId,
                      searchTrailing: storeButton,
                    ),
            ),
          ],
        ),

        if (_pickerOpen)
          _StorePickerModal(
            stores: widget.stores,
            active: storeId,
            onPick: (id) => setState(() {
              _storeId = id;
              _pickerOpen = false;
            }),
            onDismiss: () => setState(() => _pickerOpen = false),
          ),
      ],
    );
  }
}

/// The store switcher — a button opens this rather than a dropdown, so the
/// full name of every shop is readable at once instead of truncated in a
/// menu the width of the button that opened it.
class _StorePickerModal extends StatelessWidget {
  const _StorePickerModal({
    required this.stores,
    required this.active,
    required this.onPick,
    required this.onDismiss,
  });

  final List<Store> stores;
  final String? active;
  final ValueChanged<String> onPick;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return AppModal(
      open: true,
      onDismiss: onDismiss,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          BackButton2(
            onPressed: onDismiss,
            child: Text(
              'Which shop',
              style: AppText.bodyStrong.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 10),
          const Rule(),
          const SizedBox(height: 10),
          for (final store in stores) ...[
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => onPick(store.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        store.name,
                        style: AppText.body.copyWith(color: palette.text),
                      ),
                    ),
                    if (store.id == active)
                      const Icon(Icons.check, color: AppColors.primary),
                  ],
                ),
              ),
            ),
            if (store != stores.last) const Rule(),
          ],
        ],
      ),
    );
  }
}
