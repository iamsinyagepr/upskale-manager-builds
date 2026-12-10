import 'package:flutter/material.dart';

import '../core/responsive.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';

/// A row of small capitalised tags on the muted green — `Chips.tsx`.
///
/// Wraps rather than scrolling: in the reference these carry short facts about
/// a tile, and a horizontal scroller inside a tile is a gesture fight with the
/// list around it.
class Chips extends StatelessWidget {
  const Chips({super.key, required this.data, this.color});

  final List<String> data;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (data.isEmpty) return const SizedBox.shrink();

    final palette = AppPalette.of(context);
    final r = Responsive.of(context);

    return Wrap(
      spacing: 5,
      runSpacing: 5,
      children: [
        for (final item in data)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: color ?? AppColors.secondary,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _capitalise(item),
              style: r
                  .pick(AppText.micro, AppText.micro)
                  .copyWith(color: palette.text),
            ),
          ),
      ],
    );
  }

  /// `textTransform: "capitalize"` capitalises **every word**, not just the
  /// first — matching CSS rather than Dart's instinct.
  static String _capitalise(String value) => value
      .split(' ')
      .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}
