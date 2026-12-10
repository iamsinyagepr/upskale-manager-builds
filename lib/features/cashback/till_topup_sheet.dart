import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_button.dart';
import 'cash_service.dart';
import 'cashback_screen.dart' show CashKeypad;

/// Puts cash IN the drawer with no sale behind it — a float somebody counted
/// in by hand, topped up mid-shift.
///
/// **Owner or superuser only, unlike everything else on the till.** Cashback
/// and Flash are counter services any cashier sells; changing the count
/// itself is the one action that has to be someone other than the person
/// being checked against it — see `pos_screen.dart`'s till menu, which is
/// where that gate actually lives (this sheet trusts whoever opened it).
class TillTopUpSheet extends ConsumerStatefulWidget {
  const TillTopUpSheet({super.key, required this.currency});

  final String currency;

  @override
  ConsumerState<TillTopUpSheet> createState() => _TillTopUpSheetState();
}

class _TillTopUpSheetState extends ConsumerState<TillTopUpSheet> {
  String _typed = '';
  bool _working = false;
  bool _done = false;

  int get _cents => parseAmountToCents(_typed);

  void _key(String key) {
    setState(() {
      if (key == 'x') {
        _typed = _typed.isEmpty ? '' : _typed.substring(0, _typed.length - 1);
      } else if (key == '.') {
        if (!_typed.contains('.')) _typed += '.';
      } else {
        _typed += key;
      }
    });
  }

  Future<void> _submit() async {
    if (_cents <= 0) return;
    setState(() => _working = true);

    await ref.read(cashDrawerProvider.notifier).record(_cents, 'Till top-up');

    if (!mounted) return;
    setState(() {
      _working = false;
      _typed = '';
      _done = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final drawer = ref.watch(cashDrawerProvider);

    if (_done) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.add_card, color: AppColors.primary, size: 40),
              const SizedBox(height: 12),
              Text(
                'Till topped up',
                style: AppText.title.copyWith(color: palette.text),
              ),
              const SizedBox(height: 8),
              Text(
                'Drawer ${formatMoney(drawer.cents, widget.currency)}',
                style: AppText.title.copyWith(
                  color: palette.text,
                  fontSize: 28,
                ),
              ),
              const SizedBox(height: 24),
              AppButton(
                label: 'Done',
                icon: Icons.check,
                onPressed: () => setState(() => _done = false),
                padding: const EdgeInsets.symmetric(
                  horizontal: 40,
                  vertical: 14,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // Same shape as CashbackScreen's keypad, without a service to sell — no
    // scrollable wrapper needed here either, for the same reason: the keypad
    // lays itself out from Flexible/Expanded, which needs a bounded height.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.add_card, color: AppColors.primary, size: 22),
              const SizedBox(width: 8),
              Text(
                'Top up till',
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
              const Spacer(),
              Text(
                'Drawer ${formatMoney(drawer.cents, widget.currency)}',
                style: AppText.label.copyWith(color: palette.text2),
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
                formatMoney(_cents, widget.currency),
                style: AppText.title.copyWith(
                  color: palette.text,
                  fontSize: 44,
                ),
              ),
            ),
          ),

          const SizedBox(height: 12),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 200),
              child: CashKeypad(onKey: _key),
            ),
          ),

          const SizedBox(height: 12),
          AppButton(
            label: 'Top up till',
            icon: Icons.add_card,
            loading: _working,
            onPressed: _cents > 0 ? _submit : null,
            expand: true,
            padding: const EdgeInsets.symmetric(vertical: 15),
          ),
        ],
      ),
    );
  }
}
