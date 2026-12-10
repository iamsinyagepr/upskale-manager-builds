import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../core/pricing.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/cart.dart';
import '../../models/order.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/states.dart';

/// What is in the basket — `pages/dashboard/CurrentCart.tsx`.
class CartDrawer extends StatelessWidget {
  const CartDrawer({
    super.key,
    required this.open,
    required this.basket,
    required this.currency,
    required this.chargesCents,
    required this.onDismiss,
    required this.onQuantity,
    required this.onRemove,
    required this.onRemoveService,
    required this.onCheckout,
  });

  final bool open;
  final TillBasket basket;
  final String currency;

  /// Any custom charge that would apply to this basket right now —
  /// TillBasket.chargesCents, computed once by the caller (pos_screen.dart)
  /// so this stays a plain total-plus-charges display rather than its own
  /// second copy of the trigger logic. 0 shows nothing extra; a cart with
  /// nothing to add still just shows the food total, same as before this
  /// existed.
  final int chargesCents;

  final VoidCallback onDismiss;
  final void Function(String lineId, int quantity) onQuantity;
  final ValueChanged<String> onRemove;

  /// Takes a counter service (cash back, airtime) back out of the basket.
  final ValueChanged<String> onRemoveService;
  final VoidCallback onCheckout;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    // Items and services: services carry their own amount, not a menu price.
    final total =
        subtotal(basket.lines, OrderChannel.pos) + basket.servicesCents;

    return AppDrawer(
      open: open,
      onDismiss: onDismiss,
      child: Column(
        children: [
          BackButton2(
            onPressed: onDismiss,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  basket.name,
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
                if (basket.isNotEmpty)
                  Text(
                    '${basket.itemCount} item${basket.itemCount == 1 ? '' : 's'}',
                    style: AppText.label.copyWith(color: palette.text2),
                  ),
              ],
            ),
          ),
          Expanded(
            child: basket.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(AppIcons.cart, size: 40, color: palette.text2),
                        const SizedBox(height: 14),
                        const EmptyState(
                          title: 'Nothing here yet',
                          detail: 'Tap items to add them.',
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(10),
                    itemCount: basket.lines.length + basket.services.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) => index < basket.lines.length
                        ? _Line(
                            line: basket.lines[index],
                            currency: currency,
                            onQuantity: onQuantity,
                            onRemove: onRemove,
                          )
                        : _ServiceLine(
                            service:
                                basket.services[index - basket.lines.length],
                            currency: currency,
                            onRemove: onRemoveService,
                          ),
                  ),
          ),
          if (basket.isNotEmpty) ...[
            const Rule(),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
              child: _Summary(
                itemsTotalCents: total,
                chargesCents: chargesCents,
                currency: currency,
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.all(10),
            child: AppButton(
              onPressed: basket.isEmpty ? null : onCheckout,
              expand: true,
              // add background color
              color: AppColors.primary,
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Checkout',
                    style: AppText.bodyStrong.copyWith(
                      color: AppColors.darkBg2,
                    ),
                  ),
                  Text(
                    formatMoney(total + chargesCents, currency),
                    style: AppText.bodyStrong.copyWith(
                      color: AppColors.darkBg2,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The subtotal-and-charges breakdown between the line items and the
/// Checkout button — a receipt in miniature, in the same card language as
/// each [_Line], so it reads as one connected total rather than a couple
/// of stray rows floating on the page.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.itemsTotalCents,
    required this.chargesCents,
    required this.currency,
  });

  final int itemsTotalCents;
  final int chargesCents;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          _SummaryRow(
            label: 'Subtotal',
            value: formatMoney(itemsTotalCents, currency),
            muted: true,
          ),
          // Shown before checkout is even open, not just inside it — a
          // cashier who never taps Checkout on a sale this small should
          // still see why the total is more than the items alone add up
          // to. See TillBasket.chargesCents.
          if (chargesCents != 0) ...[
            const SizedBox(height: 4),
            _SummaryRow(
              label: chargesCents < 0 ? 'Discounts' : 'Charges',
              value:
                  '${chargesCents > 0 ? '+' : ''}${formatMoney(chargesCents, currency)}',
              muted: true,
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    this.muted = false,
  });

  final String label;
  final String value;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = muted ? palette.text2 : palette.text;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: AppText.label.copyWith(color: color)),
        Text(
          value,
          style: AppText.label.copyWith(
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// A counter service in the basket: what it is and its amount, with the
/// same separate remove control as an item. No stepper: an amount typed at a
/// keypad isn't something to count up.
class _ServiceLine extends StatelessWidget {
  const _ServiceLine({
    required this.service,
    required this.currency,
    required this.onRemove,
  });

  final BasketService service;
  final String currency;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            switch (service.kind) {
              'cashback' => Icons.account_balance_wallet,
              'flash' => Icons.bolt,
              _ => Icons.sim_card,
            },
            size: 20,
            color: AppColors.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  service.label,
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
                if (service.isCashback)
                  Text(
                    'Cash to the customer, paid by card',
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
              ],
            ),
          ),
          Text(
            formatMoney(service.totalCents, currency),
            style: AppText.bodyStrong.copyWith(color: palette.text),
          ),
          const SizedBox(width: 10),
          AppButton(
            icon: Icons.close,
            destructive: true,
            radius: 10,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            onPressed: () => onRemove(service.id),
          ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.line,
    required this.currency,
    required this.onQuantity,
    required this.onRemove,
  });

  final CartLine line;
  final String currency;
  final void Function(String lineId, int quantity) onQuantity;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final total = lineTotal(line, OrderChannel.pos);

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${line.quantity} × ${line.product.name}',
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    if (line.selected.isNotEmpty)
                      Text(
                        line.optionsSummary,
                        style: AppText.label.copyWith(color: palette.text2),
                      ),
                    if (line.note != null)
                      Text(
                        line.note!,
                        style: AppText.micro.copyWith(color: AppColors.primary),
                      ),
                  ],
                ),
              ),
              // Removing is its own control, deliberately separate from the
              // minus button: a rapid double-tap on minus must not silently
              // delete something a customer is about to pay for.
              AppButton(
                icon: Icons.close,
                destructive: true,
                radius: 10,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                onPressed: () => onRemove(line.id),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Rule(),
          const SizedBox(height: 8),
          Row(
            children: [
              _QuantityStepper(
                quantity: line.quantity,
                onDecrement: line.quantity > 1
                    ? () => onQuantity(line.id, line.quantity - 1)
                    : null,
                onIncrement: () => onQuantity(line.id, line.quantity + 1),
              ),
              const Spacer(),
              Text(
                formatMoney(total, currency),
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One stepper, one surface — a recessed pill holding both buttons and the
/// count, rather than two separate grey buttons either side of a bare
/// number. [AppPalette.bg2] is the same "set into the page" surface a
/// keypad's own readout uses, which is exactly what a stepper is: a small
/// control embedded in the card around it, not another card of its own.
class _QuantityStepper extends StatelessWidget {
  const _QuantityStepper({
    required this.quantity,
    required this.onDecrement,
    required this.onIncrement,
  });

  final int quantity;
  final VoidCallback? onDecrement;
  final VoidCallback onIncrement;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Container(
      decoration: BoxDecoration(
        color: palette.bg2,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _StepperKey(label: '−', onTap: onDecrement),
          SizedBox(
            width: 32,
            child: Text(
              '$quantity',
              textAlign: TextAlign.center,
              style: AppText.bodyStrong.copyWith(color: palette.text),
            ),
          ),
          _StepperKey(label: '+', onTap: onIncrement),
        ],
      ),
    );
  }
}

class _StepperKey extends StatelessWidget {
  const _StepperKey({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final enabled = onTap != null;

    return InkResponse(
      onTap: onTap,
      radius: 20,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Opacity(
          opacity: enabled ? 1 : 0.4,
          child: Text(
            label,
            style: AppText.bodyStrong.copyWith(color: palette.text),
          ),
        ),
      ),
    );
  }
}
