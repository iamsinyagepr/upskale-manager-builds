import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../models/order.dart';
import '../../core/pricing.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import 'pos_controller.dart';

/// Finding one item by name, out of the way of the till.
///
/// **A list of names and prices, and nothing else.** Search used to happen in
/// the till's own grid: typing rewrote the products pane, slid the page and
/// changed the heading, so looking something up moved the screen out from
/// under whoever was mid-sale. A drawer leaves the till exactly where it was
/// and closes over it.
///
/// Tiles are wrong here. A grid of cards is for browsing a category you are
/// choosing FROM; a search is somebody who already knows the name and wants
/// the shortest path to it, which is one line each and as many on screen as
/// will fit.
///
/// **The price is on the line because two items share a name often enough.**
/// "Large" and "Large" are the same word twice; R20 and R35 are not.
///
/// Built to take a scanned code later: the field is the only way in, and
/// matching happens in [PosState.searchResults], so an item code becomes a
/// second clause there rather than another surface here.
class ProductSearchDrawer extends ConsumerStatefulWidget {
  const ProductSearchDrawer({
    super.key,
    required this.storeId,
    required this.onPick,
    required this.onDismiss,
  });

  final String storeId;

  /// Chosen: the drawer closes and the till opens its options, exactly as a
  /// tap on the grid would.
  final ValueChanged<Product> onPick;

  final VoidCallback onDismiss;

  @override
  ConsumerState<ProductSearchDrawer> createState() =>
      _ProductSearchDrawerState();
}

class _ProductSearchDrawerState extends ConsumerState<ProductSearchDrawer> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  /// Leaves no needle behind.
  ///
  /// The state lives on the controller so the drawer can be rebuilt without
  /// losing what was typed mid-scroll — which means closing has to clear it,
  /// or the next open shows the last search's results.
  void _close() {
    ref.read(posControllerProvider(widget.storeId).notifier).setSearch('');
    widget.onDismiss();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final state = ref.watch(posControllerProvider(widget.storeId));
    final controller = ref.watch(
      posControllerProvider(widget.storeId).notifier,
    );
    final results = state.searchResults;

    return AppDrawer(
      open: true,
      onDismiss: _close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BackButton2(
            onPressed: _close,
            child: Text(
              'Find an item',
              style: AppText.bodyStrong.copyWith(color: palette.text),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(15, 5, 15, 10),
            child: AppInput(
              controller: _field,
              // Opened deliberately, by somebody who is about to type. Asking
              // for one more tap on the field would be asking for it every
              // single time.
              autofocus: true,
              placeholder: 'Item name',
              fill: palette.card,
              onChanged: controller.setSearch,
            ),
          ),
          Expanded(
            child: !state.isSearching
                ? _Hint(text: 'Type a name to find it.')
                : results.isEmpty
                ? _Hint(text: 'Nothing on the menu matches that.')
                : ListView.separated(
                    padding: const EdgeInsets.only(bottom: 20),
                    itemCount: results.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: palette.bg2),
                    itemBuilder: (context, i) => _Result(
                      product: results[i],
                      currency: state.currency,
                      onTap: () {
                        final picked = results[i];
                        _close();
                        widget.onPick(picked);
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// One line: the name, and what it rings up as.
class _Result extends StatelessWidget {
  const _Result({
    required this.product,
    required this.currency,
    required this.onTap,
  });

  final Product product;
  final String currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return InkWell(
      onTap: onTap,
      child: Padding(
        // Tall rows on purpose: this is tapped with a thumb, at a counter,
        // often through a screen protector.
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                product.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.body.copyWith(color: palette.text),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              // **The till's price, not the menu's.** A counter sale is
              // zero-rated, and a drawer quoting the app price would send
              // somebody to the checkout expecting a different number.
              formatMoney(unitPriceCents(product, OrderChannel.pos), currency),
              style: AppText.bodyStrong.copyWith(color: AppColors.primary),
            ),
          ],
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 30, 20, 0),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: AppText.micro.copyWith(color: AppPalette.of(context).text2),
    ),
  );
}
