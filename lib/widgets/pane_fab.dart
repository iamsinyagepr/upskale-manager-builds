import 'package:flutter/material.dart';

import '../core/responsive.dart';
import '../core/theme/app_colors.dart';

/// A pane's "add" action, floating, on a phone.
///
/// **Why only on a phone.** These sat as full-width buttons at the top of their
/// lists, which on a handset spent a whole row - above the fold, before any
/// content - on something pressed once a week. On a tablet there is room beside
/// the tabs and that is where they belong, next to what they add to.
///
/// Bottom right, over the list, inside the pane rather than the Scaffold: the
/// shell puts its rail at the bottom of a phone, and a Scaffold-level button
/// would sit under it.
class PaneFab extends StatelessWidget {
  const PaneFab({
    required this.label,
    required this.icon,
    required this.onPressed,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  /// Whether this form factor floats its pane actions.
  static bool floats(BuildContext context) => Responsive.of(context).isPhone;

  /// How far every floating action sits from the right edge.
  ///
  /// One figure for all of them, because they are read as a set: a screen with
  /// two stacked actions whose right edges differ by four pixels looks broken
  /// in a way nobody can name. Anything that floats bottom-right uses this
  /// rather than its own literal.
  static const margin = 16.0;

  /// Bottom padding a scrollable needs so this does not sit on its last row.
  ///
  /// **A floating button covers content; it does not move it.** Scrolled to the
  /// end of a menu, the last item sat under the button, and the only way to
  /// read it was to scroll past the end and hold - which a list that stops at
  /// its last row will not do. Every scrollable with one of these over it adds
  /// this to its bottom padding.
  ///
  /// Zero where nothing floats, so the same expression is right on a tablet and
  /// no call site needs its own conditional.
  ///
  /// The 56 is the extended FAB's height, and the margin is counted twice: once
  /// for the gap below the button and once for the gap above it, so the last
  /// row clears it rather than touching it.
  static double scrollInset(BuildContext context) =>
      floats(context) ? margin + 56 + margin : 0;

  @override
  Widget build(BuildContext context) => Positioned(
    right: margin,
    bottom: margin,
    child: FloatingActionButton.extended(
      heroTag: null,
      onPressed: onPressed,
      backgroundColor: AppColors.primary,
      foregroundColor: Colors.black,
      icon: Icon(icon),
      label: Text(label),
    ),
  );
}
