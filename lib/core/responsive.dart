import 'package:flutter/widgets.dart';

/// Phone or tablet, decided on window width alone.
///
/// This is a port of `UI/app/hooks/use-responsive.ts`, and it is deliberately
/// the same crude thing: one breakpoint at 700 logical pixels, no medium tier.
///
/// ```ts
/// responsive: function(sm, md, lg) {
///     let w = dimentions.value.width
///     if(w < 700) return sm;
///     return md || lg;
/// }
/// ```
///
/// It is worth being clear that this is **a layout switch, not a scale**. The
/// two layouts genuinely differ: the navigation is a bottom bar on a phone and
/// an 80px left rail on a tablet, the category grid is one column against
/// three, and the POS slides between two full-width panes on a phone where a
/// tablet shows both. Treating it as a font-size tweak produces neither.
class Responsive {
  const Responsive(this.size);

  /// The breakpoint. A 7" tablet in portrait lands below it, which is correct:
  /// what matters is how much width a grid has, not what the device is called.
  static const breakpoint = 700.0;

  final Size size;

  static Responsive of(BuildContext context) =>
      Responsive(MediaQuery.sizeOf(context));

  double get width => size.width;
  double get height => size.height;

  bool get isPhone => size.width < breakpoint;
  bool get isTablet => !isPhone;

  /// Wider than it is tall. Used alongside [isTablet] to give a tablet turned
  /// on its side more grid columns than the same tablet held upright — the
  /// width is there either way, but portrait wants it spent on taller cards,
  /// not more of them.
  bool get isLandscape => size.width > size.height;

  /// `responsive(sm, lg)` — the phone value below the breakpoint, the tablet
  /// value at or above it.
  T pick<T>(T phone, T tablet) => isPhone ? phone : tablet;

  /// The width of one pane of the POS: the whole window on a phone, the window
  /// less the 80px navigation rail on a tablet.
  double get paneWidth => isPhone ? size.width : size.width - navRailWidth;

  /// `responsive(undefined, WIDTH(80))` in `DashWrapper.tsx`.
  static const navRailWidth = 80.0;
}

/// Rebuilds its subtree when the window crosses the breakpoint.
///
/// Only useful where the two branches are whole layouts; for a single value,
/// `Responsive.of(context).pick(a, b)` inside an ordinary build is enough.
class ResponsiveBuilder extends StatelessWidget {
  const ResponsiveBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, Responsive r) builder;

  @override
  Widget build(BuildContext context) =>
      builder(context, Responsive.of(context));
}
