import 'package:flutter/material.dart';

/// Centres a screen's content and stops it stretching edge to edge.
///
/// A settings form or a keypad spread across a 1280px tablet is a line of
/// controls a metre apart with an acre of nothing between them — every row
/// becomes a scan from one side of the screen to the other, and a button under
/// the left thumb has its label at the right hand.
///
/// Lists and grids are exempt: those genuinely use the width, which is why this
/// is applied per screen rather than globally in the shell.
class PageBody extends StatelessWidget {
  const PageBody({
    super.key,
    required this.child,
    this.maxWidth = 640,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  final Widget child;

  /// About the width of a comfortable form. Past this, rows stop reading as
  /// rows.
  final double maxWidth;

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
