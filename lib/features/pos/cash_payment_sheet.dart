import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../core/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/numeric_keypad.dart';

/// Typing what a cash customer handed over — its own surface, with its own
/// keypad, the same reasoning as SplitPaymentSheet: a till is a touchscreen
/// on a counter, and a 12-key grid is hit accurately in a way a numeric
/// keyboard's row of small keys is not.
///
/// **Optional.** [typed] empty means "exact amount" — the till's
/// long-standing default, not a request for zero cash — and a sale still
/// completes for the exact total exactly as it always has. This sheet exists
/// purely so the till does the change calculation instead of the cashier.
class CashPaymentSheet extends StatelessWidget {
  const CashPaymentSheet({
    super.key,
    required this.totalCents,
    required this.currency,
    required this.typed,
    required this.onKey,
    required this.onDismiss,
    required this.onComplete,
    required this.kitchenActive,
    this.working = false,
    this.error,
  });

  final int totalCents;
  final String currency;

  /// What has been typed, as the operator typed it.
  final String typed;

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

  int? get _receivedCents => typed.isEmpty ? null : parseAmountToCents(typed);

  int? get _changeCents {
    final received = _receivedCents;
    if (received == null) return null;
    return received - totalCents;
  }

  bool get _insufficient {
    final change = _changeCents;
    return change != null && change < 0;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final change = _changeCents;

    return AppModal(
      open: true,
      onDismiss: onDismiss,
      // The whole point: this lays out to fit rather than scrolling — see
      // SplitPaymentSheet's identical twin.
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
                    'Cash payment',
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

          Text(
            'Cash received',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              typed.isEmpty
                  ? formatMoney(totalCents, currency)
                  : formatMoney(_receivedCents!, currency),
              style: AppText.title.copyWith(
                color: typed.isEmpty ? palette.text2 : palette.text,
              ),
            ),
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
          if (change != null)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  change >= 0 ? 'Change' : 'Short by',
                  style: AppText.body.copyWith(color: palette.text2),
                ),
                Text(
                  formatMoney(change.abs(), currency),
                  style: AppText.bodyStrong.copyWith(
                    color: change >= 0 ? AppColors.primary : AppColors.error,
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
          // sheet to press another button — see SplitPaymentSheet's identical
          // twin.
          _actionButtons(context),
        ],
      ),
    );
  }

  /// "Send to kitchen" and "Complete transaction", or just "Complete
  /// transaction" alone when [kitchenActive] is false — see
  /// `checkout_sheet.dart`'s identical twin.
  Widget _actionButtons(BuildContext context) {
    final completeTransaction = AppButton(
      label: 'Complete transaction',
      icon: Icons.check_circle_outline,
      color: AppColors.secondary,
      loading: working,
      onPressed: _insufficient ? null : () => onComplete(handedOver: true),
      expand: true,
      padding: const EdgeInsets.symmetric(vertical: 20),
    );

    if (!kitchenActive) return completeTransaction;

    final sendToKitchen = AppButton(
      label: 'Send to kitchen',
      icon: Icons.soup_kitchen,
      loading: working,
      onPressed: _insufficient ? null : () => onComplete(handedOver: false),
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
}
