import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../models/roles.dart';
import '../../widgets/app_button.dart';
import '../../widgets/confirm.dart';
import '../../widgets/info_note.dart';
import '../../widgets/live_pill.dart';
import '../../widgets/states.dart';
import 'store_status.dart';
import 'coordinator_drivers.dart';

/// What a coordinator can change about a shop: whether it is taking orders, and
/// what has run out.
///
/// **The two things somebody on a phone gets rung about.** A coordinator's day
/// is "the chicken is finished" and "we are slammed, stop the orders" - both
/// urgent, both currently requiring somebody at the shop's own tablet to press
/// something. Neither changes what the shop sells or what anything costs, which
/// is the line requireStoreOwner draws on the server and the line this screen
/// stays on: no prices, no names, no adding or removing items.
///
/// Not the menu editor with buttons hidden. A coordinator opening the editor
/// would be one tap from renaming a burger, and hiding that tap is decoration
/// rather than a rule - the server would still accept it from an owner's own
/// account signed in on the same phone. This screen offers only the two things
/// the role is for.
class CoordinatorShopsScreen extends ConsumerStatefulWidget {
  const CoordinatorShopsScreen({super.key});

  @override
  ConsumerState<CoordinatorShopsScreen> createState() =>
      _CoordinatorShopsScreenState();
}

class _CoordinatorShopsScreenState
    extends ConsumerState<CoordinatorShopsScreen> {
  /// Which shop's item list is open. Null for the list of shops.
  String? _openStore;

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

    final open = _openStore == null
        ? null
        : stores.where((s) => s.storeId == _openStore).firstOrNull;

    if (open != null) {
      return _Items(
        store: open,
        onBack: () => setState(() => _openStore = null),
      );
    }

    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(
            12,
            12,
            12,
            12 + LivePill.scrollInset(context),
          ),
          children: [
            // The same count as the queue screen, from the same provider, so
            // the two cannot show different numbers a tab apart.
            const Align(
              alignment: Alignment.centerLeft,
              child: CoordinatorDriverCount(),
            ),
            const InfoNote(
              id: 'coordinator.what-you-can-change',
              'You can stop and start orders, and mark items sold out. Prices '
              'and the menu itself stay with the shop.',
            ),
            for (final store in stores) ...[
              _ShopCard(
                store: store,
                onOpenItems: () => setState(() => _openStore = store.storeId),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ],
    );
  }
}

/// One shop: whether it is taking orders, and the way into its items.
class _ShopCard extends ConsumerWidget {
  const _ShopCard({required this.store, required this.onOpenItems});

  final StaffMembership store;
  final VoidCallback onOpenItems;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final status = ref.watch(storeStatusProvider(store.storeId));
    final controller = ref.read(storeStatusProvider(store.storeId).notifier);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  store.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
              ),
              if (status.loading && status.store == null)
                const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Switch(
                  value: status.isOpen,
                  activeThumbColor: AppColors.primary,
                  onChanged: status.busy ? null : (v) => controller.setOpen(v),
                ),
            ],
          ),
          Text(
            status.isOpen ? 'Taking orders' : 'Not taking orders',
            style: AppText.label.copyWith(
              color: status.isOpen ? AppColors.primary : palette.text2,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Items',
                  icon: Icons.restaurant_menu,
                  color: AppColors.secondary,
                  onPressed: onOpenItems,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _OpenEverythingButton(
                  store: store,
                  status: status,
                  controller: controller,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Takes the shop online and puts everything back on sale, in one press.
///
/// **The morning action, which was two screens.** Opening up meant switching
/// the shop on here and then walking the item list turning yesterday's sold-out
/// flags off one at a time - and the ones nobody remembered stayed off, so a
/// shop opened missing four things it had in the fridge. This is the pair,
/// together, because they are one decision: we are open and we have food.
///
/// Confirmed rather than instant. Marking everything available is a claim about
/// stock, and a coordinator is not the person standing in front of the fridge -
/// so the press has to be deliberate, and the sentence says what it will do.
class _OpenEverythingButton extends ConsumerStatefulWidget {
  const _OpenEverythingButton({
    required this.store,
    required this.status,
    required this.controller,
  });

  final StaffMembership store;
  final StoreStatus status;
  final StoreStatusController controller;

  @override
  ConsumerState<_OpenEverythingButton> createState() =>
      _OpenEverythingButtonState();
}

class _OpenEverythingButtonState extends ConsumerState<_OpenEverythingButton> {
  bool _busy = false;
  String? _notice;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AppButton(
          label: 'Open up',
          icon: Icons.play_circle_outline,
          loading: _busy,
          onPressed: _busy ? null : _openUp,
        ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _notice!,
              style: AppText.micro.copyWith(
                color: AppPalette.of(context).text2,
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _openUp() async {
    final backend = ref.read(backendProvider);

    // includeUnlisted, so an item hidden from customers but still on the menu
    // is counted: putting it back on sale is exactly what this is for.
    final menu = await backend.menu(
      widget.store.storeId,
      includeUnlisted: true,
    );
    final soldOut = [
      for (final p in allProducts(menu))
        if (!p.isAvailable) p,
    ];

    if (!mounted) return;

    final ok = await confirmAction(
      context,
      title: 'Open ${widget.store.name}?',
      // Says the count rather than "some items": a coordinator authorising
      // this from somewhere else needs to know whether it is two things or
      // forty before they claim the shop has them.
      detail: soldOut.isEmpty
          ? 'It will start taking orders. Nothing is marked sold out.'
          : 'It will start taking orders, and ${soldOut.length} sold-out '
                '${soldOut.length == 1 ? 'item goes' : 'items go'} back on '
                'sale.',
      confirmLabel: 'Open up',
      // Not destructive: this puts a shop into service rather than taking
      // something away, and the red button is reserved for the other kind.
      destructive: false,
    );
    if (!ok || !mounted) return;

    setState(() {
      _busy = true;
      _notice = null;
    });

    var failed = 0;
    for (final product in soldOut) {
      try {
        await backend.setProductAvailability(product.id, true);
      } catch (_) {
        // One item refusing must not abandon the rest: the shop is half
        // opened either way, and stopping here would leave that half
        // unexplained.
        failed++;
      }
    }

    if (!widget.status.isOpen) await widget.controller.setOpen(true);

    if (!mounted) return;
    setState(() {
      _busy = false;
      _notice = failed == 0 ? null : '$failed could not be put back on sale.';
    });
  }
}

/// One shop's items, with nothing but the sold-out switch.
class _Items extends ConsumerStatefulWidget {
  const _Items({required this.store, required this.onBack});

  final StaffMembership store;
  final VoidCallback onBack;

  @override
  ConsumerState<_Items> createState() => _ItemsState();
}

class _ItemsState extends ConsumerState<_Items> {
  List<Product>? _products;
  Object? _error;
  String? _busyId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final menu = await ref
          .read(backendProvider)
          .menu(widget.store.storeId, includeUnlisted: true);
      if (mounted) setState(() => _products = allProducts(menu));
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _toggle(Product product) async {
    setState(() => _busyId = product.id);
    try {
      await ref
          .read(backendProvider)
          .setProductAvailability(product.id, !product.isAvailable);
      await _load();
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final products = _products;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
          child: Row(
            children: [
              BackButton2(onPressed: widget.onBack),
              Expanded(
                child: Text(
                  widget.store.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _error != null
              ? ErrorState(error: _error!, onRetry: _load)
              : products == null
              ? const Loading()
              : products.isEmpty
              ? const EmptyState(
                  title: 'No items',
                  detail: 'This shop has nothing on its menu yet.',
                )
              : RefreshIndicator(
                  color: AppColors.primary,
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      4,
                      12,
                      12 + LivePill.scrollInset(context),
                    ),
                    itemCount: products.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) => _ItemRow(
                      product: products[i],
                      busy: _busyId == products[i].id,
                      onToggle: () => _toggle(products[i]),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Every item on a menu, categories and strays alike, in menu order.
///
/// Flattened rather than shown by category: this screen is "what has run out",
/// which is a question about a shop and not about a section of its menu, and
/// somebody hunting for the chicken should not have to know which category it
/// was filed under.
@visibleForTesting
List<Product> allProducts(Menu menu) => [
  for (final category in menu.categories) ...category.products,
  ...menu.uncategorised,
];

class _ItemRow extends StatelessWidget {
  const _ItemRow({
    required this.product,
    required this.busy,
    required this.onToggle,
  });

  final Product product;
  final bool busy;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: product.isAvailable
            ? palette.edge
            : Border.all(color: AppColors.error, width: 2),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              product.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppText.body.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(width: 10),
          // The same control as the shop's own menu screen, on purpose: on is
          // available, off is sold out, and somebody who has used one knows
          // this one.
          busy
              ? const SizedBox(
                  width: 40,
                  height: 24,
                  child: Center(
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              : Switch(
                  value: product.isAvailable,
                  activeThumbColor: AppColors.primary,
                  onChanged: (_) => onToggle(),
                ),
        ],
      ),
    );
  }
}
