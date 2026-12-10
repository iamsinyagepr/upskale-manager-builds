import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../core/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/pos_order.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/numeric_keypad.dart';

/// Splitting a payment across cash, card and transfer — its own surface, with
/// its own keypad.
///
/// The reference gives this a whole drawer (`CheckoutHandler.tsx`'s
/// `keyboardAnimation`) rather than growing the checkout sheet, and it is right
/// to: a keypad squeezed under three amount rows and a set of chips is a keypad
/// nobody can hit, and the sheet it was living in had started to scroll — which
/// on a till means the button you want is somewhere above or below your thumb.
///
/// **Nothing here scrolls.** The keypad is laid out with `Expanded` rows and
/// columns, so it takes exactly the height that is left over after the header,
/// the tender rows and the button, at any screen size. A keypad that needs
/// scrolling to reach the 7 is not a keypad.
class SplitPaymentSheet extends StatelessWidget {
  const SplitPaymentSheet({
    super.key,
    required this.totalCents,
    required this.currency,
    required this.typed,
    required this.field,
    required this.onField,
    required this.onKey,
    required this.onDismiss,
    required this.onComplete,
    required this.kitchenActive,
    this.working = false,
    this.error,
  });

  final int totalCents;
  final String currency;

  /// What has been typed per method, as the operator typed it.
  final Map<String, String> typed;

  /// Which row the keypad is feeding.
  final String field;

  final ValueChanged<String> onField;
  final ValueChanged<String> onKey;
  final VoidCallback onDismiss;

  /// Records the sale. The flag says whether the customer is taking it now,
  /// which decides whether a kitchen ever sees it — see the checkout sheet.
  final void Function({required bool handedOver}) onComplete;
  final bool working;
  final String? error;

  /// Whether a kitchen is actually there to receive an order — see
  /// checkout_sheet.dart's kitchenActiveProvider. False hides "Send to
  /// kitchen" entirely, same rule as the checkout sheet's own buttons.
  final bool kitchenActive;

  Tender get _tender => Tender(
    cashCents: parseAmountToCents(typed['cash'] ?? ''),
    cardCents: parseAmountToCents(typed['card'] ?? ''),
    transferCents: parseAmountToCents(typed['transfer'] ?? ''),
  );

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tender = _tender;
    final covers = tender.covers(totalCents);
    final remaining = totalCents - tender.totalCents;

    return AppModal(
      open: true,
      onDismiss: onDismiss,
      // The whole point: this lays out to fit rather than scrolling.
      scroll: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: BackButton2(
                  onPressed: onDismiss,
                  child: Text(
                    'Split payment',
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                ),
              ),
              Text(
                formatMoney(totalCents, currency),
                style: AppText.title.copyWith(color: palette.text),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // The three tenders side by side rather than stacked.
          //
          // They are one choice with three options, and a column read as three
          // separate things — it also ate a third of the height that the keypad
          // wants. Across, the amounts sit next to each other and a glance
          // compares them.
          Row(
            children: [
              for (final method in const ['cash', 'card', 'transfer']) ...[
                Expanded(
                  child: AppButton(
                    onPressed: () => onField(method),
                    expand: true,
                    radius: 10,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                    color: field == method
                        ? AppColors.primary
                        : AppColors.secondary,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _label(method),
                          style: AppText.micro.copyWith(color: palette.text2),
                        ),
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            formatMoney(
                              parseAmountToCents(typed[method] ?? ''),
                              currency,
                            ),
                            style: AppText.bodyStrong.copyWith(
                              color: palette.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (method != 'transfer') const SizedBox(width: 6),
              ],
            ],
          ),

          const SizedBox(height: 8),

          // Flexible, not fixed: whatever height remains is the keypad's.
          Flexible(
            child: ConstrainedBox(
              // A floor, so on a very short screen the keys stay hittable and
              // the modal grows rather than the keypad shrinking to nothing.
              constraints: const BoxConstraints(minHeight: 200),
              child: NumericKeypad(onKey: onKey),
            ),
          ),

          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                covers
                    ? 'Tendered'
                    : remaining > 0
                    ? 'Still to pay'
                    : 'Over by',
                style: AppText.body.copyWith(color: palette.text2),
              ),
              Text(
                formatMoney(
                  covers ? tender.totalCents : remaining.abs(),
                  currency,
                ),
                style: AppText.bodyStrong.copyWith(
                  color: covers ? AppColors.primary : AppColors.error,
                ),
              ),
            ],
          ),

          if (error != null) ...[
            const SizedBox(height: 8),
            Text(error!, style: AppText.label.copyWith(color: AppColors.error)),
          ],

          const SizedBox(height: 10),
          // Both endings offered here rather than sending the operator back a
          // sheet to press another button. They have just typed the exact
          // amounts; the sale is the next thing they want, and which of the two
          // it is does not change because the money arrived in two forms.
          //
          // Bigger than a normal button and side by side on tablet — this is
          // the one tap that cannot be a mis-tap.
          _actionButtons(context, covers),
        ],
      ),
    );
  }

  /// "Send to kitchen" and "Complete transaction", side by side on a tablet
  /// wide enough to give each one a real target, stacked on a phone that is
  /// not — or just "Complete transaction" alone when [kitchenActive] is
  /// false — see `checkout_sheet.dart`'s identical twin.
  Widget _actionButtons(BuildContext context, bool covers) {
    final completeTransaction = AppButton(
      label: 'Complete transaction',
      icon: Icons.check_circle_outline,
      color: AppColors.secondary,
      loading: working,
      onPressed: covers ? () => onComplete(handedOver: true) : null,
      expand: true,
      padding: const EdgeInsets.symmetric(vertical: 20),
    );

    if (!kitchenActive) return completeTransaction;

    final sendToKitchen = AppButton(
      label: 'Send to kitchen',
      icon: Icons.soup_kitchen,
      loading: working,
      onPressed: covers ? () => onComplete(handedOver: false) : null,
      expand: true,
      padding: const EdgeInsets.symmetric(vertical: 20),
    );

    return Responsive.of(context).isTablet
        ? Row(
            children: [
              Expanded(child: sendToKitchen),
              const SizedBox(width: 10),
              Expanded(child: completeTransaction),
            ],
          )
        : Column(
            children: [
              sendToKitchen,
              const SizedBox(height: 8),
              completeTransaction,
            ],
          );
  }

  static String _label(String method) => switch (method) {
    'cash' => 'Cash',
    'card' => 'Card',
    _ => 'Transfer',
  };
}
