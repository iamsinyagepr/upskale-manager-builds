import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';

/// The five icons the reference app ships, as PNGs, copied from
/// `UI/app/assets/icons/`.
///
/// Five, not an icon font: the React app uses exactly these and nothing else,
/// and pulling in Material's set would furnish every screen with icons the
/// original does not have.
enum AppIcons {
  back('arrow-left-solid'),
  cart('bag-shopping-solid'),
  print('print-solid'),
  menu('ellipsis-vertical-solid'),
  folder('folder-solid');

  const AppIcons(this.asset);
  final String asset;

  String get path => 'assets/icons/$asset.png';
}

class AppIcon extends StatelessWidget {
  const AppIcon(this.icon, {super.key, this.size = 25, this.color});

  final AppIcons icon;
  final double size;

  /// Defaults to the palette's text colour.
  ///
  /// The glyphs are solid **white**, and the React app renders them untinted —
  /// which is right in its dark theme and invisible in its light one, where a
  /// white folder sits on a white card. Tinting them the way every label on the
  /// same surface is tinted is the reading of that design that survives both
  /// themes.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      icon.path,
      width: size,
      height: size,
      color: color ?? AppPalette.of(context).text,
      filterQuality: FilterQuality.medium,
    );
  }
}
