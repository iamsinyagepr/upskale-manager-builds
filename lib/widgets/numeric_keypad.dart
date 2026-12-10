import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';
import 'app_button.dart';

/// 1–9, a decimal point, 0 and a backspace, filling whatever box it is given.
///
/// Shared by every till surface that takes a typed amount — see
/// SplitPaymentSheet and CashPaymentSheet — so the keys, their layout, and
/// their styling can never quietly drift between the two. A till is a
/// touchscreen on a counter, often behind a screen protector, and a 12-key
/// grid is hit accurately in a way a numeric keyboard's row of small keys is
/// not — the same reasoning that keeps these off a real TextField entirely.
class NumericKeypad extends StatelessWidget {
  const NumericKeypad({super.key, required this.onKey});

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
                          radius: 10,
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
