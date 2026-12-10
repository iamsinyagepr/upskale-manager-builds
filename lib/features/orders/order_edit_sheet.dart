import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/cart.dart';
import '../../models/catalogue.dart';
import '../../models/order.dart';
import '../../widgets/admin_confirm.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/states.dart';
import '../pos/item_sheet.dart';
import '../pos/product_search_drawer.dart';
import 'orders_controller.dart';

/// The one-time, admin-approved full re-edit of what an order contains —
/// NOTES.md's "allow editing orders but only once and require admin
/// password to do so".
///
/// **Not a diff.** Saving sends the whole line list to `PATCH
/// /orders/{id}/items`, which replaces every existing item wholesale — see
/// Orders.ReplaceItems on the backend. Restricted by the caller to a
/// `pending` order that has not been edited before; this sheet does not
/// re-check either, since the server is the actual authority and a stale
/// screen should fail the save with a clear error rather than guess.
///
/// Reuses the till's own product picker — [ProductSearchDrawer] and
/// [ItemSheet] — so adding a line here prices and validates options exactly
/// as ringing one up does, against the same live catalogue.
class OrderEditSheet extends ConsumerStatefulWidget {
  const OrderEditSheet({
    super.key,
    required this.order,
    required this.onDismiss,
    required this.onSaved,
  });

  final Order order;
  final VoidCallback onDismiss;
  final ValueChanged<Order> onSaved;

  @override
  ConsumerState<OrderEditSheet> createState() => _OrderEditSheetState();
}

class _OrderEditSheetState extends ConsumerState<OrderEditSheet> {
  Menu? _menu;
  Object? _loadError;
  List<CartLine> _lines = const [];

  /// Original lines whose product no longer resolves against the live
  /// catalogue — shown so the operator sees what is being dropped, never
  /// sent back: ReplaceItems reprices every line from the catalogue, and
  /// there is nothing left to price these against.
  List<OrderItem> _unavailable = const [];

  bool _searchOpen = false;
  Product? _choosing;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final menu = await ref.read(backendProvider).menu(widget.order.storeId);
      if (!mounted) return;

      final lines = <CartLine>[];
      final unavailable = <OrderItem>[];
      for (final item in widget.order.items) {
        // Custom-charge and service lines are cleared by an edit along with
        // everything else, not carried forward — the same "full replace, no
        // partial patch" ReplaceItems applies to the catalogue lines.
        if (item.service != null) continue;

        final product = item.productId == null
            ? null
            : menu.productById(item.productId!);
        if (product == null) {
          unavailable.add(item);
          continue;
        }

        lines.add(
          CartLine(
            id: item.id,
            product: product,
            quantity: item.quantity,
            note: item.notes,
            // The chosen options are a snapshot (names and prices as they
            // were at order time) and cannot be reliably matched back to
            // live Addon objects, so a carried-over line starts without
            // them — the operator re-adds anything that still applies. See
            // the notice this screen shows.
          ),
        );
      }

      setState(() {
        _menu = menu;
        _lines = lines;
        _unavailable = unavailable;
      });
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  void _setQuantity(String lineId, int quantity) {
    setState(() {
      if (quantity <= 0) {
        _lines = [for (final l in _lines) if (l.id != lineId) l];
        return;
      }
      _lines = [
        for (final l in _lines)
          if (l.id == lineId) l.copyWith(quantity: quantity) else l,
      ];
    });
  }

  void _remove(String lineId) {
    setState(() => _lines = [for (final l in _lines) if (l.id != lineId) l]);
  }

  Future<void> _save() async {
    if (_lines.isEmpty) return;

    final controller = ref.read(
      ordersControllerProvider(widget.order.storeId).notifier,
    );
    setState(() => _saving = true);
    try {
      final updated = await promptAuthorization<Order>(
        context,
        selfApprove: ref.read(rolesProvider).valueOrNull?.isAdmin ?? false,
        title: 'Authorize order edit',
        detail:
            'This replaces every item on ${widget.order.orderNumber}. It can '
            'only be done once. An authorizer enters their code to approve it.',
        run: (code) => controller.editItems(
          widget.order.id,
          _lines,
          authorizationCode: code,
        ),
      );
      if (!mounted) return;
      if (updated == null) {
        setState(() => _saving = false);
        return;
      }
      widget.onSaved(updated);
      widget.onDismiss();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(context, e.displayMessage, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final menu = _menu;

    return Stack(
      children: [
        AppDrawer(
          open: true,
          onDismiss: widget.onDismiss,
          child: Column(
            children: [
              BackButton2(
                onPressed: widget.onDismiss,
                child: Text(
                  'Edit ${widget.order.orderNumber}',
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
              ),
              Expanded(
                child: _loadError != null
                    ? ErrorState(error: _loadError!, onRetry: _load)
                    : menu == null
                    ? const Loading()
                    : Container(
                        margin: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          color: palette.bg,
                          borderRadius: BorderRadius.circular(25),
                        ),
                        child: ListView(
                          padding: const EdgeInsets.all(15),
                          children: [
                            Text(
                              'This replaces every item on the order — it is '
                              'a one-time re-edit, not a running patch. '
                              'Previous options are not carried over; re-add '
                              'any that still apply.',
                              style: AppText.micro.copyWith(
                                color: palette.text2,
                              ),
                            ),
                            const SizedBox(height: 15),
                            if (_unavailable.isNotEmpty) ...[
                              Text(
                                'No longer on the menu — will be removed',
                                style: AppText.label.copyWith(
                                  color: AppColors.error,
                                ),
                              ),
                              const SizedBox(height: 6),
                              for (final item in _unavailable)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text(
                                    '${item.quantity}x ${item.productName}',
                                    style: AppText.body.copyWith(
                                      color: palette.text2,
                                      decoration: TextDecoration.lineThrough,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 10),
                            ],
                            for (final line in _lines)
                              _EditLineRow(
                                line: line,
                                currency: widget.order.currency,
                                onQuantity: (q) => _setQuantity(line.id, q),
                                onRemove: () => _remove(line.id),
                              ),
                            if (_lines.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 20,
                                ),
                                child: Text(
                                  'No items. Add at least one to save.',
                                  style: AppText.body.copyWith(
                                    color: palette.text2,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 10),
                            AppButton(
                              label: 'Add item',
                              icon: Icons.add,
                              color: AppColors.secondary,
                              expand: true,
                              onPressed: () =>
                                  setState(() => _searchOpen = true),
                              padding: const EdgeInsets.symmetric(
                                vertical: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: AppButton(
                  label: 'Save (one-time edit)',
                  icon: Icons.check_circle_outline,
                  color: AppColors.primary,
                  loading: _saving,
                  expand: true,
                  onPressed: _lines.isEmpty ? null : _save,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ],
          ),
        ),

        if (_searchOpen)
          ProductSearchDrawer(
            storeId: widget.order.storeId,
            onDismiss: () => setState(() => _searchOpen = false),
            onPick: (product) => setState(() {
              _searchOpen = false;
              _choosing = product;
            }),
          ),

        if (_choosing != null)
          ItemSheet(
            product: _choosing!,
            currency: widget.order.currency,
            onDismiss: () => setState(() => _choosing = null),
            onAdd: (quantity, selected, note) {
              setState(() {
                _lines = [
                  ..._lines,
                  CartLine(
                    id: '${_choosing!.id}-${DateTime.now().microsecondsSinceEpoch}',
                    product: _choosing!,
                    quantity: quantity,
                    selected: selected,
                    note: note,
                  ),
                ];
                _choosing = null;
              });
            },
          ),
      ],
    );
  }
}

class _EditLineRow extends StatelessWidget {
  const _EditLineRow({
    required this.line,
    required this.currency,
    required this.onQuantity,
    required this.onRemove,
  });

  final CartLine line;
  final String currency;
  final ValueChanged<int> onQuantity;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final unit = line.product.priceCents;
    final addons = line.selected
        .expand((s) => s.flattened)
        .fold<int>(0, (sum, s) => sum + s.option.priceDeltaCents * s.quantity);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.product.name,
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
                if (line.optionsSummary.isNotEmpty)
                  Text(
                    line.optionsSummary,
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                Text(
                  formatMoney((unit + addons) * line.quantity, currency),
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.remove),
            onPressed: () => onQuantity(line.quantity - 1),
          ),
          Text('${line.quantity}', style: AppText.bodyStrong),
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () => onQuantity(line.quantity + 1),
          ),
          IconButton(
            icon: Icon(Icons.delete_outline, color: AppColors.error),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
