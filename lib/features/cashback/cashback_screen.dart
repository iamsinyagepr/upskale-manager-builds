import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_button.dart';
import '../../widgets/states.dart';
import '../pos/pos_controller.dart';
import '../../models/catalogue.dart';
import 'cash_service.dart';

/// Cash back on a card, and Flash voucher sales.
///
/// Two screens with one layout, exactly as `pages/dashboard/Cashback.tsx`
/// serves both the `cashback` and `flash` routes in the reference: a big
/// amount, a keypad, and one button.
///
/// **Both go in the basket**, not straight through: the amount is added to
/// the till's current sale as a counter service and paid for at checkout with
/// whatever else the customer is buying, in the same order. That keeps them
/// in the takings, in the queue and in the cashout without a second code path.
enum CashMode {
  cashback,
  flash;

  String get title => this == cashback ? 'Cashback' : 'Flash';

  String get lineName => this == cashback ? 'Cash withdrawal' : 'Flash voucher';

  String get action => 'Add to cart';

  IconData get icon =>
      this == cashback ? Icons.account_balance_wallet : Icons.bolt;

  /// What the server calls this service. Matches the `service` CHECK in
  /// migration 0018, and is not the same as [title], which is for people.
  String get wire => this == cashback ? 'cashback' : 'flash';
}

class CashbackScreen extends ConsumerStatefulWidget {
  const CashbackScreen({super.key, required this.mode, required this.onAdded});

  final CashMode mode;

  /// Called once the amount is in the basket.
  final VoidCallback onAdded;

  @override
  ConsumerState<CashbackScreen> createState() => _CashbackScreenState();
}

class _CashbackScreenState extends ConsumerState<CashbackScreen> {
  String _typed = '';
  String? _error;

  int get _cents => parseAmountToCents(_typed);

  void _key(String key) {
    setState(() {
      _error = null;
      if (key == 'x') {
        _typed = _typed.isEmpty ? '' : _typed.substring(0, _typed.length - 1);
      } else if (key == '.') {
        if (!_typed.contains('.')) _typed += '.';
      } else {
        _typed += key;
      }
    });
  }

  void _add(String storeId, String currency) {
    if (_cents <= 0) {
      setState(() => _error = 'Enter an amount first.');
      return;
    }

    // Cash back cannot exceed what is in the drawer, counting any already
    // in this basket. The float is the only thing standing between "give the
    // customer R500" and a till that cannot make change for the next three
    // customers. Checked again at checkout, when the cash actually leaves.
    final controller = ref.read(posControllerProvider(storeId).notifier);
    final pos = ref.read(posControllerProvider(storeId));
    final float = ref.read(cashDrawerProvider);
    if (widget.mode == CashMode.cashback &&
        _cents + pos.active.cashbackCents > float.cents) {
      setState(
        () => _error =
            'Only ${formatMoney(float.cents - pos.active.cashbackCents, currency)} '
            'left in the drawer. Take a cash payment first, or ask an owner '
            'to top up the till.',
      );
      return;
    }

    // The amount goes up as a SERVICE rather than as a priced line. The
    // server has no catalogue row to price a withdrawal from and never will,
    // so this is the one number the till is allowed to name — and the shop's
    // charge on top still comes from the server's own settings, not from here.
    controller.addService(
      kind: widget.mode.wire,
      amountCents: _cents,
      label: widget.mode.lineName,
    );
    widget.onAdded();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final membership = ref.watch(activeStoreProvider);

    if (membership == null) {
      return const EmptyState(
        title: 'No store selected',
        detail: 'Pick a store from the account screen first.',
      );
    }

    final pos = ref.watch(posControllerProvider(membership.storeId));
    if (pos.loading && pos.menu == null) return const Loading();

    final currency = pos.currency;
    final float = ref.watch(cashDrawerProvider);
    // The service's own fee: a payment-method one is only known at checkout.
    final charges = ref.watch(
      serviceChargeProvider((
        storeId: membership.storeId,
        service: widget.mode.wire,
        paymentMethod: null,
      )),
    );

    // **No card of its own.** This is opened as a sheet from the till, and
    // AppModal already draws a rounded panel with padding. Wrapping the keypad
    // in a second one stacked two greys inside the scrim - a light box floating
    // in a darker box - and held the keys narrower than the panel they sat in
    // for no reason anybody could see.
    //
    // The width limit went with it: the sheet is already sized to the window,
    // so constraining to 520 inside it only put the keys back in a column with
    // dead space either side.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(widget.mode.icon, color: AppColors.primary, size: 22),
              const SizedBox(width: 8),
              Text(
                widget.mode.title,
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
              const Spacer(),
              Text(
                'Drawer ${formatMoney(float.cents, currency)}',
                style: AppText.label.copyWith(
                  color: float.cents > 0 ? palette.text2 : AppColors.error,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Container(
            padding: const EdgeInsets.symmetric(vertical: 18),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.bg2,
              borderRadius: BorderRadius.circular(10),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatMoney(_cents, currency),
                style: AppText.title.copyWith(
                  color: palette.text,
                  // The one deliberate exception to the type scale: this is a
                  // number read across a counter, and it is the entire screen.
                  fontSize: 44,
                ),
              ),
            ),
          ),

          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: AppText.label.copyWith(color: AppColors.error),
            ),
          ],

          const SizedBox(height: 12),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 200),
              child: CashKeypad(onKey: _key),
            ),
          ),
          // What the shop adds, shown before the button rather than after the
          // receipt. The server computes the real figure from its own
          // settings; this is the same arithmetic, run early so nobody is
          // surprised by a total.
          ?_feeNote(context, charges.valueOrNull ?? const [], currency),

          const SizedBox(height: 12),

          if (widget.mode == CashMode.cashback) ...[
            const SizedBox(height: 10),
            Text(
              'Paid by card at checkout, with the rest of the sale.',
              textAlign: TextAlign.center,
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          ],
          const SizedBox(height: 12),

          AppButton(
            label: widget.mode.action,
            icon: Icons.add_shopping_cart,
            onPressed: _cents > 0
                ? () => _add(membership.storeId, currency)
                : null,
            expand: true,
            padding: const EdgeInsets.symmetric(vertical: 15),
          ),
        ],
      ),
    );
  }

  /// The charge line under the keypad, or nothing when this shop does not
  /// charge for the service.
  Widget? _feeNote(
    BuildContext context,
    List<CustomCharge> charges,
    String currency,
  ) {
    if (charges.isEmpty || _cents <= 0) return null;
    final fee = charges.fold(0, (sum, c) => sum + c.feeFor(_cents));
    if (fee <= 0) return null;

    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Icon(Icons.receipt_long_outlined, size: 15, color: palette.text2),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Charge ${formatMoney(fee, currency)} — customer pays '
              '${formatMoney(_cents + fee, currency)}',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          ),
        ],
      ),
    );
  }
}

/// 1–9, a decimal point, 0 and a backspace, filling whatever box it is given.
///
/// Shared with the split-payment sheet in spirit but not in code: that one
/// belongs to a modal and this one to a screen, and merging them would mean a
/// widget with two layouts and a flag.
class CashKeypad extends StatelessWidget {
  const CashKeypad({super.key, required this.onKey});

  final ValueChanged<String> onKey;

  static const _rows = [
    ['1', '2', '3'],
    ['4', '5', '6'],
    ['7', '8', '9'],
    ['.', '0', 'x'],
  ];

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Column(
      children: [
        for (final row in _rows)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  for (final key in row) ...[
                    Expanded(
                      child: SizedBox.expand(
                        child: AppButton(
                          onPressed: () => onKey(key),
                          color: AppColors.secondary,
                          padding: EdgeInsets.zero,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              key == 'x' ? '⌫' : key,
                              style: AppText.title.copyWith(
                                color: palette.text,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (key != row.last) const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}
