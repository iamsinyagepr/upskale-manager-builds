import 'package:flutter/material.dart';

import '../brand.dart';

/// The palette — Upskale Labs branding.
///
/// Three shared colours and a four-colour ramp per theme, which is the whole
/// system: a canvas, a recessed canvas behind lists, a card, and text. Anything
/// that needs to stand out is `primary`; anything that needs to sit behind
/// something else is `secondary`.
///
/// **The greens are gone.** This app used to carry its own palette from the
/// reference React app; it is now one of two products under one brand, and a
/// manager app that looks nothing like the site it was bought from reads as a
/// third-party add-on. The values below come from the branding PDFs, and the
/// site's `upskaleapp/src/styles/tokens.css` holds the same list — a hex in one
/// and not the other is a bug in whichever moved second.
abstract final class AppColors {
  // --- Shared: identical in both themes ------------------------------------

  /// Electric Teal. The accent: primary actions, selection, live state.
  ///
  /// **Take dark ink on this, never white.** Black is 9.60:1 and legal; white
  /// is 2.19:1 and is not. [inkOn] settles that for every fill rather than
  /// leaving it to each call site, which is how the old green ended up with
  /// near-white labels at 3.6:1.
  ///
  /// A business's custom build sets its own (Brand.primary); [inkOn] keeps
  /// whatever it chose readable.
  static const primary = Color(Brand.primary);

  /// Cool Steel. Secondary text, muted borders, the ground behind a chip.
  static const secondary = Color(0xFF5C6068);

  /// The site's danger red (`--color-danger`): a failure, a refusal, a
  /// destructive action. Nothing else.
  static const error = Color(0xFFE5484D);

  /// [error] while a destructive button is held down.
  static const errorPressed = Color(0xFFB3262B);

  /// The highlight: the site's marker yellow (`--color-offset`), for emphasis
  /// that is not an action. A box BEHIND dark text, a badge, a block behind a
  /// picture - always with [onOffset] on it (13:1), never text on the page.
  /// Never a button fill or a live state: those stay [primary]'s. The same in
  /// both themes, like the teal.
  static const offset = Color(0xFFFFD84D);
  static const onOffset = Color(0xFF0F1115);

  /// The ink that belongs on a coloured fill.
  ///
  /// **One rule, derived rather than remembered.** AppButton has always done
  /// this and has never had a contrast bug; the chips and badges that hardcoded
  /// a near-white did, and would have broken outright when the brand colour
  /// moved from a dark green to a light teal. Deriving it means the next change
  /// of brand cannot reintroduce the problem.
  ///
  /// Whichever of black and white actually contrasts more (WCAG ratios), not
  /// Flutter's brightness estimate: that estimate put white on the site's red
  /// (E5484D) at 3.9:1, where black is 5.4:1.
  static Color inkOn(Color fill) {
    final l = fill.computeLuminance();
    final onWhite = 1.05 / (l + 0.05);
    final onBlack = (l + 0.05) / 0.05;
    return onWhite >= onBlack ? Colors.white : Colors.black;
  }

  // --- The public site's palette, in both themes ------------------------
  //
  // These are upskaleapp's tokens.css values exactly, so the site, the
  // console and this app look like one product. A near-white page, white
  // cards, teal kept for actions, yellow for emphasis.
  //
  // **A card is told apart from the page by its EDGE, not its shade.** Near
  // white next to white is ~1.05:1 and invisible, and so is near-black next
  // to near-black. Every card therefore carries [AppPalette.edge], a 1px
  // hairline, as the site's do. That edge is what makes the light page
  // possible. Drop it and the cards vanish, which is the bug the old,
  // greyer page (EEF0F2) existed to avoid.

  /// The site's dark canvas (`--color-canvas` under data-theme=dark).
  static const darkBg = Color(0xFF050607);

  /// Recessed below the page: a keypad's readout, a search field on a panel.
  static const darkBg2 = Color(0xFF020203);

  /// The site's section band (`--color-band`): a step up from the page, for
  /// the ground a rail or a side column sits on.
  static const darkBand = Color(0xFF0D0E0F);

  /// The site's dark surface (`--color-surface`).
  static const darkCard = Color(0xFF090B0E);
  static const darkText = Color(0xFFE9EBEF);

  /// 1px hairline, in place of a shadow. The branding is explicit that
  /// depth comes from an edge rather than a blur.
  static const darkHairline = Color(0xFF262B35);

  // --- Light -----------------------------------------------------------

  /// The site's canvas (`--color-canvas-site`): near white, so colour reads
  /// at full strength.
  static const lightBg = Color(0xFFFBFCFD);

  /// The site's recessed grey (`--color-canvas-deep`).
  static const lightBg2 = Color(0xFFE3E6E9);

  /// The site's section band (`--color-band`), light.
  static const lightBand = Color(0xFFF4F5F6);
  static const lightCard = Color(0xFFFFFFFF);

  /// Charcoal Gray. The wordmark's colour, and the app's body text.
  static const lightText = Color(0xFF2B2D31);

  static const lightHairline = Color(0xFFCBD2D9);
}

/// The theme-dependent half of the palette, reached through
/// `AppPalette.of(context)`.
///
/// **Four grounds, as the public site has**: the page ([bg]), the band a
/// rail or side column sits on ([band]), the surface of a card ([card]), and
/// the inset set into a card ([bg2]). Each a distinct step in both themes.
///
/// `ColorScheme` has no slot for "the recessed surface a list scrolls on", and
/// the React app leans on that colour on nearly every screen — so it lives here
/// rather than being hardcoded per widget.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.bg,
    required this.bg2,
    required this.band,
    required this.card,
    required this.text,
  });

  /// The page.
  final Color bg;

  /// The band: the ground a rail, a side column or a section sits on, one
  /// step off the page. The site's `.pp-section-band`.
  final Color band;

  /// Recessed: the deepest surface, for something set INTO the page — a
  /// keypad's readout, a search field on a panel.
  ///
  /// It is no longer the colour of the panels themselves. Those were drawn in
  /// bg2 while the page and the nav rail were both bg, which put two competing
  /// darks side by side on every screen; the panels now share the ground the
  /// rail sits on, and what stands out is what is meant to — the cards, which
  /// are lighter than both.
  final Color bg2;

  /// A tile, a row, a modal.
  final Color card;

  final Color text;

  /// Text at reduced emphasis. The React app writes `{ opacity: 0.8 }` on the
  /// element rather than picking a second colour, so this does the same thing
  /// with a resolved colour instead of an opacity layer — an opacity on a
  /// `Text` also fades anything that follows it in the same widget.
  Color get text2 => text.withValues(alpha: 0.8);

  /// Placeholder text. `placeholderTextColor="gray"` in `Input.tsx`.
  Color get hint => const Color(0xFF808080);

  /// The line between a card's halves.
  ///
  /// **A hairline, not the brand colour.** It used to be `secondary`, which
  /// worked while that was a muted green and would not now: a teal rule
  /// under every row turns the accent into wallpaper, and the branding asks
  /// for the opposite — edges in grey, colour saved for what is actionable.
  Color get divider => AppColors.darkText == text
      ? AppColors.darkHairline
      : AppColors.lightHairline;

  /// The edge every card, tile and panel carries: the site's 1px hairline.
  /// On the near-white page this, not a shade, is what shows where a card is.
  Border get edge => Border.all(color: divider);

  /// The same edge, for a [ShapeBorder] (dialogs, Material, input borders).
  BorderSide get edgeSide => BorderSide(color: divider);

  static const dark = AppPalette(
    bg: AppColors.darkBg,
    bg2: AppColors.darkBg2,
    band: AppColors.darkBand,
    card: AppColors.darkCard,
    text: AppColors.darkText,
  );

  static const light = AppPalette(
    bg: AppColors.lightBg,
    bg2: AppColors.lightBg2,
    band: AppColors.lightBand,
    card: AppColors.lightCard,
    text: AppColors.lightText,
  );

  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ?? dark;

  static AppPalette forBrightness(Brightness b) =>
      b == Brightness.dark ? dark : light;

  @override
  AppPalette copyWith({
    Color? bg,
    Color? bg2,
    Color? band,
    Color? card,
    Color? text,
  }) => AppPalette(
    bg: bg ?? this.bg,
    bg2: bg2 ?? this.bg2,
    band: band ?? this.band,
    card: card ?? this.card,
    text: text ?? this.text,
  );

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      bg: Color.lerp(bg, other.bg, t)!,
      bg2: Color.lerp(bg2, other.bg2, t)!,
      band: Color.lerp(band, other.band, t)!,
      card: Color.lerp(card, other.card, t)!,
      text: Color.lerp(text, other.text, t)!,
    );
  }
}
