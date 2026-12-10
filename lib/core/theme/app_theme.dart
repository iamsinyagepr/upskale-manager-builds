import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_colors.dart';
import 'app_text.dart';

/// `ThemeData` for both themes, carrying [AppPalette] as an extension.
///
/// The React app has no font family — it takes the platform default, Roboto on
/// Android — so this does too. Material's own component themes are pinned to
/// the palette rather than left to `ColorScheme` defaults, because a stray
/// Material surface colour is immediately obvious against `#181619`.
abstract final class AppTheme {
  static ThemeData get dark => _build(Brightness.dark);
  static ThemeData get light => _build(Brightness.light);

  static ThemeData _build(Brightness brightness) {
    final palette = AppPalette.forBrightness(brightness);
    final isDark = brightness == Brightness.dark;

    final scheme = ColorScheme(
      brightness: brightness,
      primary: AppColors.primary,
      // Text on a primary button. `Text.tsx` colours every label
      // `theme.text`, including the ones sitting on green, so a button label
      // is near-white in dark theme and near-black in light.
      onPrimary: palette.text,
      secondary: AppColors.secondary,
      onSecondary: palette.text,
      error: AppColors.error,
      onError: AppColors.inkOn(AppColors.error),
      surface: palette.card,
      onSurface: palette.text,
    );

    final textTheme = Typography.material2021(platform: TargetPlatform.android)
        .let(isDark ? (t) => t.white : (t) => t.black)
        .apply(bodyColor: palette.text, displayColor: palette.text)
        .copyWith(
          headlineLarge: AppText.title,
          headlineMedium: AppText.title,
          titleLarge: AppText.title,
          titleMedium: AppText.bodyStrong,
          bodyLarge: AppText.body,
          bodyMedium: AppText.body,
          bodySmall: AppText.label,
          labelLarge: AppText.bodyStrong,
        )
        .apply(bodyColor: palette.text, displayColor: palette.text);

    return ThemeData(
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.bg,
      canvasColor: palette.bg,
      cardColor: palette.card,
      dividerColor: palette.divider,
      textTheme: textTheme,
      extensions: [palette],
      // The React app hides the system navigation bar outright
      // (`SystemNavigationBar.navigationHide()`); the status bar it only hides
      // on a tablet. Both are applied in `main.dart` — this just keeps the
      // icons legible in the moment before that lands.
      appBarTheme: AppBarTheme(
        backgroundColor: palette.bg,
        foregroundColor: palette.text,
        elevation: 0,
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
      ),
      splashFactory: InkRipple.splashFactory,
      // `TouchableHighlight` darkens to `theme.secondary` on press rather than
      // rippling. `AppButton` reproduces that directly; this covers everything
      // Material draws on its own.
      highlightColor: AppColors.secondary.withValues(alpha: 0.35),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.primary,
      ),
      // Dialogs, menus and sheets carry the site's hairline edge, like cards.
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: palette.edgeSide,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: palette.edgeSide,
        ),
      ),
      dividerTheme: DividerThemeData(color: palette.divider, thickness: 1),
      useMaterial3: true,
    );
  }
}

extension<T> on T {
  /// Small helper so the Typography branch above reads as one expression.
  R let<R>(R Function(T) f) => f(this);
}
