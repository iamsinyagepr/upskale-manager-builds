import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';
import 'app_icon.dart';

/// The button the whole app is built out of: a slightly rounded green
/// rectangle that darkens to `secondary` while held.
///
/// **Not a pill.** The reference sets `RADIUS(100)` on everything, which turns
/// a short button into a lozenge and a tall one into a capsule — two shapes for
/// what is meant to be one control. [defaultRadius] is 10, and the only things
/// still fully round are the two that should be: the count badge, and the
/// keypad-adjacent circle nothing else looks like.
///
/// `TouchableHighlight` with `underlayColor` is a press *state*, not a ripple —
/// the whole surface changes colour and stays changed until release. [_Highlight]
/// below reproduces that rather than using `InkWell`, which would spread a
/// circle from the touch point.
class AppButton extends StatelessWidget {
  /// The default pill colour: **black on light, green on dark.**
  ///
  /// One green for both themes lost the button against a dark page, and one
  /// black lost it against a light one. Each theme takes whichever of the two
  /// its background is furthest from.
  static Color defaultFill(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? AppColors.primary
      : Colors.black;

  const AppButton({
    super.key,
    this.label,
    this.child,
    this.icon,
    this.onPressed,
    this.loading = false,
    this.badge,
    this.color,
    this.pressedColor,
    this.padding = const EdgeInsets.all(10),
    this.radius = defaultRadius,
    this.labelStyle,
    this.expand = false,
    this.destructive = false,
  });

  /// One corner radius for every button in the app.
  static const defaultRadius = 10.0;

  final String? label;

  /// Anything more than a label — a row of its own, usually.
  final Widget? child;

  /// Drawn before the label.
  ///
  /// Most buttons have one: a word alone is read, where a word with a familiar
  /// glyph beside it is recognised, and at a counter the difference is a
  /// fraction of a second on every sale.
  final IconData? icon;

  /// Null disables the button. The reference app has no disabled *style*, so
  /// this dims it rather than inventing one.
  final VoidCallback? onPressed;

  final bool loading;

  /// A count in a small red circle, hanging off the top-right corner.
  final int? badge;

  final Color? color;
  final Color? pressedColor;
  final EdgeInsets padding;
  final double radius;
  final TextStyle? labelStyle;

  /// Fill the width of the row it is in — `FLEX()` on the wrapper.
  final bool expand;

  /// Deleting, cancelling, refunding — anything that destroys something.
  ///
  /// Red, always, and never the brand green. A delete button in the same colour
  /// as "Add item" is the kind of thing that is only noticed after somebody has
  /// deleted a product mid-service.
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final enabled = onPressed != null && !loading;

    // **The fill first, then a label that contrasts with IT.**
    //
    // The label used to take palette.text, which contrasts with the PAGE - so a
    // black button on a light page got near-black text and read as an empty
    // slab. Deriving the ink from the fill fixes that for every button,
    // including the ones a caller colours itself, rather than for the two
    // somebody noticed.
    final fill = destructive
        ? AppColors.error
        : (color ?? AppButton.defaultFill(context));
    final ink = AppColors.inkOn(fill);

    final style = (labelStyle ?? AppText.bodyStrong).copyWith(color: ink);

    final content = loading
        ? SizedBox(
            height: 26,
            width: 26,
            child: CircularProgressIndicator(
              strokeWidth: 3,
              // The same ink as the label, or a spinner vanishes on the one
              // button whose fill it happens to match.
              valueColor: AlwaysStoppedAnimation(ink),
            ),
          )
        : child ??
              (icon == null
                  ? Text(label ?? '', textAlign: TextAlign.center, style: style)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          icon,
                          // Tied to the label's size, so an icon never looms
                          // over the word beside it.
                          size: (style.fontSize ?? 16) + 3,
                          color: ink,
                        ),
                        if ((label ?? '').isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              label!,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: style,
                            ),
                          ),
                        ],
                      ],
                    ));

    final button = _Highlight(
      onTap: enabled ? onPressed : null,
      radius: radius,
      color: fill,
      pressedColor:
          pressedColor ??
          (destructive ? AppColors.errorPressed : AppColors.secondary),
      child: Padding(
        padding: padding,
        child: Center(
          widthFactor: expand ? null : 1,
          heightFactor: 1,
          child: content,
        ),
      ),
    );

    final withBadge = badge == null || badge == 0
        ? button
        : Stack(
            clipBehavior: Clip.none,
            children: [
              button,
              Positioned(
                top: -10,
                right: -10,
                child: Container(
                  height: 20,
                  width: 20,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: AppColors.error,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$badge',
                    style: AppText.micro.copyWith(color: palette.text),
                  ),
                ),
              ),
            ],
          );

    final sized = expand
        ? SizedBox(width: double.infinity, child: withBadge)
        : withBadge;
    return Opacity(opacity: enabled ? 1 : 0.5, child: sized);
  }
}

/// A round green back arrow, optionally followed by a title — the header of
/// almost every drawer and modal in the reference app.
class BackButton2 extends StatelessWidget {
  const BackButton2({super.key, required this.onPressed, this.child});

  final VoidCallback onPressed;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    // **An icon, not a green button.**
    //
    // Back was a filled primary pill - the same weight the app gives its main
    // action - so every screen with one opened with the loudest thing on it
    // being the way out. Going back is not what anybody came to do. As a bare
    // icon it stays where it always was, at the same tap size, and the eye goes
    // to the title beside it instead.
    return Padding(
      padding: const EdgeInsets.all(5),
      child: Row(
        children: [
          InkResponse(
            onTap: onPressed,
            radius: 24,
            child: const Padding(
              padding: EdgeInsets.all(8),
              // Untinted: AppIcon already defaults to the palette's text
              // colour, which is what every other glyph on this surface uses.
              child: AppIcon(AppIcons.back, size: 22),
            ),
          ),
          if (child != null) ...[
            const SizedBox(width: 10),
            Flexible(child: child!),
          ],
        ],
      ),
    );
  }
}

/// `TouchableHighlight`: the whole surface swaps to [pressedColor] while held.
class _Highlight extends StatefulWidget {
  const _Highlight({
    required this.child,
    required this.color,
    required this.pressedColor,
    required this.radius,
    this.onTap,
  });

  final Widget child;
  final Color color;
  final Color pressedColor;
  final double radius;
  final VoidCallback? onTap;

  @override
  State<_Highlight> createState() => _HighlightState();
}

class _HighlightState extends State<_Highlight> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: widget.onTap == null
          ? null
          : (_) => setState(() => _down = true),
      onTapUp: widget.onTap == null
          ? null
          : (_) => setState(() => _down = false),
      onTapCancel: widget.onTap == null
          ? null
          : () => setState(() => _down = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        decoration: BoxDecoration(
          color: _down ? widget.pressedColor : widget.color,
          borderRadius: BorderRadius.circular(widget.radius),
        ),
        child: widget.child,
      ),
    );
  }
}

/// The same press behaviour on something that is not a button — a category
/// tile, an order row. `TouchableHighlight` again, over a card colour.
class HighlightTile extends StatelessWidget {
  const HighlightTile({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.color,
    this.pressedColor,
    this.radius = 15,
    this.padding = const EdgeInsets.all(10),
    this.border,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;
  final Color? pressedColor;
  final double radius;
  final EdgeInsets padding;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final fill = color ?? palette.card;
    return _LongPressHighlight(
      onTap: onTap,
      onLongPress: onLongPress,
      radius: radius,
      // A card-coloured tile carries the hairline edge: on the near-white
      // page it is the edge, not the shade, that shows where the tile is.
      border: border ?? (fill == palette.card ? palette.edge : null),
      color: fill,
      pressedColor: pressedColor ?? AppColors.secondary,
      child: Padding(padding: padding, child: child),
    );
  }
}

class _LongPressHighlight extends StatefulWidget {
  const _LongPressHighlight({
    required this.child,
    required this.color,
    required this.pressedColor,
    required this.radius,
    this.border,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final Color color;
  final Color pressedColor;
  final double radius;
  final BoxBorder? border;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<_LongPressHighlight> createState() => _LongPressHighlightState();
}

class _LongPressHighlightState extends State<_LongPressHighlight> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final interactive = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onTapDown: interactive ? (_) => setState(() => _down = true) : null,
      onTapUp: interactive ? (_) => setState(() => _down = false) : null,
      onTapCancel: interactive ? () => setState(() => _down = false) : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        decoration: BoxDecoration(
          color: _down ? widget.pressedColor : widget.color,
          borderRadius: BorderRadius.circular(widget.radius),
          border: widget.border,
        ),
        child: widget.child,
      ),
    );
  }
}
