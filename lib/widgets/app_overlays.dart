import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/responsive.dart';
import '../core/theme/app_colors.dart';

/// How long a drawer or modal takes to arrive.
///
/// The React app animates with `Animated.spring(..., { bounciness: 0 })`, which
/// is a spring with the spring taken out — it settles without overshoot. An
/// ease-out cubic is the same motion in Flutter's vocabulary.
const _duration = Duration(milliseconds: 250);
const _curve = Curves.easeOutCubic;

/// Which edge a drawer comes from.
enum DrawerSide { top, right, bottom, left }

/// A panel that slides in over the screen, with a scrim behind it — `Drawer.tsx`.
///
/// Deliberately **not** `showModalBottomSheet` or a `Navigator` route. In the
/// reference these sit as siblings in the tree, toggled by a flag, and several
/// coexist: the POS holds a cart drawer, a printer drawer and a keypad drawer at
/// once, and one can be opened from inside another. Pushing routes for them
/// would put a back-stack between the till and the cart.
class AppDrawer extends StatefulWidget {
  const AppDrawer({
    super.key,
    required this.open,
    required this.onDismiss,
    required this.child,
    this.side = DrawerSide.right,
  });

  final bool open;
  final VoidCallback onDismiss;
  final Widget child;
  final DrawerSide side;

  @override
  State<AppDrawer> createState() => _AppDrawerState();
}

/// Shows and hides an [OverlayPortal] from a declarative `open` flag.
///
/// **OverlayPortalController.show() may not be called during a build**, and
/// initState and didUpdateWidget both run inside one. Every overlay here is
/// declared as `if (isOpen) AppModal(open: true, ...)`, so the widget is
/// CREATED already open, in the middle of its parent's build - which asserted
/// every time, and took the screen down with it.
///
/// Deferring unconditionally to the next frame would fix it and cost every
/// overlay a frame of delay before it appears. So this checks the phase and
/// only waits when it has to: a modal opened from a tap outside the build
/// (a route push, a callback) still shows immediately.
mixin _PortalSync<T extends StatefulWidget> on State<T> {
  OverlayPortalController get portal;

  /// Whether the portal should be showing right now.
  bool get portalOpen;

  void syncPortal() {
    if (!mounted) return;
    if (portalOpen == portal.isShowing) return;

    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      // Mid-build. Try again once this frame has been drawn.
      WidgetsBinding.instance.addPostFrameCallback((_) => syncPortal());
      return;
    }

    portalOpen ? portal.show() : portal.hide();
  }
}

class _AppDrawerState extends State<AppDrawer> with _PortalSync<AppDrawer> {
  final _portal = OverlayPortalController();

  @override
  OverlayPortalController get portal => _portal;

  @override
  bool get portalOpen => widget.open;

  @override
  void initState() {
    super.initState();
    syncPortal();
  }

  @override
  void didUpdateWidget(AppDrawer old) {
    super.didUpdateWidget(old);
    if (widget.open == old.open) return;

    if (widget.open) {
      syncPortal();
      return;
    }

    // **Held open until the slide finishes.** Hiding an OverlayPortal removes
    // its child outright, so a drawer told to close would vanish rather than
    // slide - the one animation on it that says where it went.
    Future<void>.delayed(_duration, () {
      if (mounted && !widget.open) syncPortal();
    });
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: _panel,
    child: const SizedBox.shrink(),
  );

  /// **Drawn in the overlay, so it covers the screen.**
  ///
  /// The panel always measured itself against the window, but it was laid out
  /// as a sibling of whatever screen declared it - so inside a page wrapper it
  /// was clipped to that wrapper, and its scrim stopped at the same edge,
  /// leaving the app visible and tappable beside a drawer that was supposed to
  /// be covering it.
  Widget _panel(BuildContext context) {
    final palette = AppPalette.of(context);
    final r = Responsive.of(context);
    final horizontal =
        widget.side == DrawerSide.left || widget.side == DrawerSide.right;

    // 80% of a phone, 40% of a tablet for a side drawer; a top or bottom one
    // spans the width and takes half the height.
    final width = horizontal ? r.width * r.pick(0.8, 0.4) : r.width;
    final height = horizontal ? double.infinity : r.height * 0.5;

    final offset = switch (widget.side) {
      DrawerSide.left => const Offset(-1, 0),
      DrawerSide.right => const Offset(1, 0),
      DrawerSide.top => const Offset(0, -1),
      DrawerSide.bottom => const Offset(0, 1),
    };

    final alignment = switch (widget.side) {
      DrawerSide.left => Alignment.centerLeft,
      DrawerSide.right => Alignment.centerRight,
      DrawerSide.top => Alignment.topCenter,
      DrawerSide.bottom => Alignment.bottomCenter,
    };

    return IgnorePointer(
      ignoring: !widget.open,
      child: Stack(
        children: [
          // The scrim also swallows the tap that closes the drawer, so a tap
          // outside cannot reach whatever is behind it — which matters when
          // what is behind it is a grid of products that would add one.
          AnimatedOpacity(
            duration: _duration,
            curve: _curve,
            opacity: widget.open ? 1 : 0,
            child: GestureDetector(
              onTap: widget.onDismiss,
              child: Container(color: const Color(0xB3000000)),
            ),
          ),
          Align(
            alignment: alignment,
            child: AnimatedSlide(
              duration: _duration,
              curve: _curve,
              offset: widget.open ? Offset.zero : offset,
              child: Container(
                width: width,
                height: height,
                color: palette.bg,
                child: SafeArea(child: widget.child),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A centred card that scales up behind a scrim — `Modal.tsx`.
///
/// 90% of a phone's width, 60% of a tablet's, never taller than 90% of the
/// screen, and scrollable inside unless the caller says otherwise (a keypad
/// grid must not scroll under a thumb that is trying to press 7).
class AppModal extends StatefulWidget {
  const AppModal({
    super.key,
    required this.open,
    required this.onDismiss,
    required this.child,
    this.scroll = true,
  });

  final bool open;
  final VoidCallback onDismiss;
  final Widget child;
  final bool scroll;

  @override
  State<AppModal> createState() => _AppModalState();
}

class _AppModalState extends State<AppModal> with _PortalSync<AppModal> {
  final _portal = OverlayPortalController();

  @override
  OverlayPortalController get portal => _portal;

  @override
  bool get portalOpen => widget.open;

  @override
  void initState() {
    super.initState();
    syncPortal();
  }

  @override
  void didUpdateWidget(AppModal old) {
    super.didUpdateWidget(old);
    if (widget.open == old.open) return;
    syncPortal();
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: _sheet,
    // Nothing in the tree where the modal is declared. The sheet is drawn
    // in the overlay above, so this occupies no layout at all.
    child: const SizedBox.shrink(),
  );

  /// **Drawn in the overlay, so it covers the screen.**
  ///
  /// It used to be a sibling in whatever screen declared it, sized from the box
  /// that screen had left - which meant a form inside PageBody was laid out in
  /// PageBody: 760 logical pixels wide at most, inset by the page padding, with
  /// a scrim that stopped at the same edge. On a tablet that is a dialog
  /// floating in a column with the app visible and tappable either side of it.
  ///
  /// The overlay is full-screen, so the sheet is sized against the window and
  /// the scrim covers everything.
  ///
  /// **The keyboard is handled here rather than by shrinking.** That was the
  /// reason for sizing from the parent: a Scaffold shrinks its body when the
  /// keyboard opens, and reading the window instead gave a sheet a height that
  /// no longer existed, putting the field somebody had just tapped under the
  /// keys. Nothing has shrunk the overlay, so this subtracts the inset once,
  /// itself - which is what Flutter's own Dialog does.
  Widget _sheet(BuildContext context) {
    final palette = AppPalette.of(context);
    final r = Responsive.of(context);
    final insets = MediaQuery.viewInsetsOf(context);

    return Stack(
      children: [
        AnimatedOpacity(
          duration: _duration,
          curve: _curve,
          opacity: widget.open ? 1 : 0,
          child: GestureDetector(
            onTap: widget.onDismiss,
            child: Container(color: const Color(0x90000000)),
          ),
        ),
        Padding(
          padding: insets,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.hasBoundedWidth
                  ? constraints.maxWidth
                  : r.width;
              final height = constraints.hasBoundedHeight
                  ? constraints.maxHeight
                  : r.height;

              return Center(
                child: AnimatedScale(
                  duration: _duration,
                  curve: _curve,
                  scale: widget.open ? 1 : 0.8,
                  child: AnimatedOpacity(
                    duration: _duration,
                    curve: _curve,
                    opacity: widget.open ? 1 : 0,
                    child: Container(
                      width: width * r.pick(0.9, 0.6),
                      constraints: BoxConstraints(maxHeight: height * 0.9),
                      padding: EdgeInsets.all(r.pick(10, 20)),
                      decoration: BoxDecoration(
                        color: palette.card,
                        border: palette.edge,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: widget.scroll
                          ? SingleChildScrollView(child: widget.child)
                          : widget.child,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// A bottom sheet: slides up from the bottom edge behind a scrim, sized to
/// what it holds (never taller than 90% of the screen, scrolling past that),
/// the full width of a phone and a centred column on a tablet.
///
/// Unlike [AppDrawer] with [DrawerSide.bottom], which is always half the
/// screen, this is as tall as its content: a short form doesn't leave dead
/// space under it. Drawn in the overlay like [AppModal], for the same reason,
/// and lifted above the keyboard the same way.
class AppSheet extends StatefulWidget {
  const AppSheet({
    super.key,
    required this.open,
    required this.onDismiss,
    required this.child,
    this.scroll = true,
  });

  final bool open;
  final VoidCallback onDismiss;
  final Widget child;
  final bool scroll;

  @override
  State<AppSheet> createState() => _AppSheetState();
}

class _AppSheetState extends State<AppSheet> with _PortalSync<AppSheet> {
  final _portal = OverlayPortalController();

  /// Slides in from below on its first frame, rather than appearing in place.
  bool _shown = false;

  @override
  OverlayPortalController get portal => _portal;

  @override
  bool get portalOpen => widget.open;

  @override
  void initState() {
    super.initState();
    syncPortal();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  void didUpdateWidget(AppSheet old) {
    super.didUpdateWidget(old);
    if (widget.open == old.open) return;
    syncPortal();
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: _sheet,
    child: const SizedBox.shrink(),
  );

  Widget _sheet(BuildContext context) {
    final palette = AppPalette.of(context);
    final r = Responsive.of(context);
    final insets = MediaQuery.viewInsetsOf(context);
    final up = widget.open && _shown;

    return Stack(
      children: [
        AnimatedOpacity(
          duration: _duration,
          curve: _curve,
          opacity: up ? 1 : 0,
          child: GestureDetector(
            onTap: widget.onDismiss,
            child: Container(color: const Color(0x90000000)),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(bottom: insets.bottom),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final height = constraints.hasBoundedHeight
                  ? constraints.maxHeight
                  : r.height;
              return Align(
                alignment: Alignment.bottomCenter,
                child: AnimatedSlide(
                  duration: _duration,
                  curve: _curve,
                  offset: up ? Offset.zero : const Offset(0, 1),
                  child: Container(
                    width: r.pick(r.width, r.width * 0.6),
                    constraints: BoxConstraints(maxHeight: height * 0.9),
                    decoration: BoxDecoration(
                      color: palette.card,
                      border: palette.edge,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(18),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // The handle: drag it down (or tap the scrim) to close.
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onVerticalDragEnd: (details) {
                              if ((details.primaryVelocity ?? 0) > 200) {
                                widget.onDismiss();
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.only(
                                top: 10,
                                bottom: 6,
                              ),
                              child: Center(
                                child: Container(
                                  width: 40,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: palette.text2.withValues(alpha: 0.4),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Flexible(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                r.pick(16, 24),
                                4,
                                r.pick(16, 24),
                                r.pick(12, 20),
                              ),
                              child: widget.scroll
                                  ? SingleChildScrollView(child: widget.child)
                                  : widget.child,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// A thin rule in the muted green, used to split a card in two.
class Rule extends StatelessWidget {
  const Rule({super.key, this.height = 1, this.color});

  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      Container(height: height, color: color ?? AppColors.secondary);
}
