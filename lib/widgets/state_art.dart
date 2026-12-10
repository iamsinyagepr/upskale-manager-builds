import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/theme/app_colors.dart';

/// Whether these loops should hold still: the device asks for no animations,
/// or this is the test runner, whose pumpAndSettle would wait forever on a
/// loop that never settles.
bool _holdStill(BuildContext context) =>
    (MediaQuery.maybeDisableAnimationsOf(context) ?? false) || _underTest;

final bool _underTest = Platform.environment.containsKey('FLUTTER_TEST');

/// Empty states' animated illustrations: the console's EmptyArt
/// (upskaleapp styles/empty-art.css), drawn here instead of in SVG. Small
/// looping scenes in the palette's colours (steel lines, hairline accents,
/// the inset fill, teal), so they follow the theme.
///
/// Still when the device asks for no animations (MediaQuery
/// .disableAnimations), as the console is for reduced motion.
enum EmptyArt {
  orders,
  stock,
  menu,
  tills,
  delivery,
  staff,
  search,
  generic;

  /// The scene an empty state's own words suggest, so every EmptyState gets
  /// one without each caller naming it.
  static EmptyArt guess(String text) {
    final t = text.toLowerCase();
    bool has(List<String> words) => words.any(t.contains);
    if (has(['search', 'match', 'found', 'result'])) return search;
    if (has(['shift', 'till', 'cash', 'handover', 'drawer'])) return tills;
    if (has(['driver', 'job', 'deliver', 'ride', 'offer', 'dispatch'])) {
      return delivery;
    }
    if (has(['stock', 'ingredient', 'shelf', 'shelves'])) return stock;
    if (has(['order', 'queue', 'ticket', 'kitchen', 'sale'])) return orders;
    if (has(['menu', 'product', 'categor', 'item', 'option'])) return menu;
    if (has(['staff', 'people', 'member', 'team', 'cashier'])) return staff;
    return generic;
  }
}

/// One looping scene, 132x104 (96x76 when [small]).
class EmptyArtView extends StatefulWidget {
  const EmptyArtView({super.key, required this.art, this.small = false});

  final EmptyArt art;
  final bool small;

  @override
  State<EmptyArtView> createState() => _EmptyArtViewState();
}

class _EmptyArtViewState extends State<EmptyArtView>
    with SingleTickerProviderStateMixin {
  // Seconds since the scene started; the painter repaints on it.
  final _time = ValueNotifier<double>(1.0);
  late final Ticker _ticker = createTicker(
    (elapsed) => _time.value = elapsed.inMicroseconds / 1e6,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = _holdStill(context);
    if (still && _ticker.isActive) {
      _ticker.stop();
    } else if (!still && !_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final dark = palette.text == AppColors.darkText;
    final colors = _ArtColors(
      // The console's --art-line is steel, lifted in dark as tokens.css does.
      line: dark ? const Color(0xFF9BA1AC) : AppColors.secondary,
      soft: palette.divider,
      fill: palette.bg2,
      paper: palette.card,
      accent: AppColors.primary,
    );
    return SizedBox(
      width: widget.small ? 96 : 132,
      height: widget.small ? 76 : 104,
      child: RepaintBoundary(
        child: CustomPaint(painter: _ArtPainter(widget.art, _time, colors)),
      ),
    );
  }
}

class _ArtColors {
  const _ArtColors({
    required this.line,
    required this.soft,
    required this.fill,
    required this.paper,
    required this.accent,
  });

  final Color line;
  final Color soft;
  final Color fill;
  final Color paper;
  final Color accent;
}

// --- Timing, as the console's keyframes ---------------------------------------

/// Where [s] seconds falls in a loop of [period], 0..1, started [delay] late.
double _phase(double s, double period, [double delay = 0]) {
  final x = ((s - delay) / period) % 1.0;
  return x < 0 ? x + 1 : x;
}

double _ease(double t) => Curves.easeInOut.transform(t.clamp(0.0, 1.0));

/// A smooth 0..1..0 over one loop: bob, fan, twinkle.
double _wave(double p) => (1 - math.cos(2 * math.pi * p)) / 2;

/// art-drop: in with a little overshoot, hold, out. (opacity, dy, scale)
(double, double, double) _drop(double p) {
  if (p < 0.10) {
    final k = Curves.easeOutBack.transform(p / 0.10);
    return ((p / 0.10).clamp(0.0, 1.0), -12 * (1 - k), 0.9 + 0.1 * k);
  }
  if (p < 0.78) return (1, 0, 1);
  if (p < 0.90) {
    final k = (p - 0.78) / 0.12;
    return (1 - k, 4 * k, 1 - 0.03 * k);
  }
  return (0, 4, 0.97);
}

/// art-blink: dim, up, held, down.
double _blink(double p) {
  if (p < 0.4) return 0.25 + 0.75 * _ease(p / 0.4);
  if (p < 0.6) return 1;
  return 1 - 0.75 * _ease((p - 0.6) / 0.4);
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.art, this.time, this.c) : super(repaint: time);

  final EmptyArt art;
  final ValueNotifier<double> time;
  final _ArtColors c;

  Paint _stroke(Color color, [double opacity = 1, double width = 2]) => Paint()
    ..color = color.withValues(alpha: color.a * opacity)
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  Paint _fill(Color color, [double opacity = 1]) =>
      Paint()..color = color.withValues(alpha: color.a * opacity);

  void _box(Canvas canvas, RRect r, {double opacity = 1, Color? fill}) {
    canvas.drawRRect(r, _fill(fill ?? c.fill, opacity));
    canvas.drawRRect(r, _stroke(c.line, opacity));
  }

  void _twinkle(Canvas canvas, Offset at, double p) {
    final v = _wave(p);
    final r = 5 * (0.4 + 0.6 * v);
    final path = Path();
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4 - math.pi / 2;
      final rad = i.isEven ? r : r * 0.3;
      final pt = at + Offset(math.cos(a) * rad, math.sin(a) * rad);
      i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    path.close();
    canvas.drawPath(path, _fill(c.accent, v));
  }

  void _ground(Canvas canvas, double y, [double from = 24, double to = 108]) =>
      canvas.drawLine(Offset(from, y), Offset(to, y), _stroke(c.soft));

  @override
  void paint(Canvas canvas, Size size) {
    final s = time.value;
    canvas.save();
    canvas.scale(size.width / 132, size.height / 104);
    switch (art) {
      case EmptyArt.generic:
        _cards(canvas, s);
      case EmptyArt.orders:
        _receipt(canvas, s);
      case EmptyArt.stock:
        _boxes(canvas, s);
      case EmptyArt.menu:
        _menu(canvas, s);
      case EmptyArt.tills:
        _till(canvas, s);
      case EmptyArt.delivery:
        _scooter(canvas, s);
      case EmptyArt.staff:
        _people(canvas, s);
      case EmptyArt.search:
        _magnifier(canvas, s);
    }
    canvas.restore();
  }

  /// Cards fanning out, with a sparkle either side.
  void _cards(Canvas canvas, double s) {
    _ground(canvas, 92, 30, 102);
    final a = _wave(_phase(s, 3.4)) * 14 * math.pi / 180;
    final card = RRect.fromLTRBR(44, 32, 88, 88, const Radius.circular(6));
    for (final turn in [-a, a]) {
      canvas.save();
      canvas.translate(66, 88);
      canvas.rotate(turn);
      canvas.translate(-66, -88);
      _box(canvas, card);
      canvas.restore();
    }
    _box(canvas, card, fill: c.paper);
    canvas.drawLine(
      const Offset(52, 48),
      const Offset(80, 48),
      _stroke(c.soft),
    );
    canvas.drawLine(
      const Offset(52, 58),
      const Offset(72, 58),
      _stroke(c.soft),
    );
    canvas.drawCircle(const Offset(76, 76), 4, _fill(c.accent));
    _twinkle(canvas, const Offset(28, 28), _phase(s, 2.2));
    _twinkle(canvas, const Offset(106, 36), _phase(s, 2.2, 1.1));
  }

  /// A receipt printing (art-print).
  void _receipt(Canvas canvas, double s) {
    final p = _phase(s, 3.6);
    final off = p < 0.45
        ? -26 * (1 - _ease(p / 0.45))
        : p < 0.8
        ? 0.0
        : -26 * _ease((p - 0.8) / 0.2);
    canvas.save();
    canvas.clipRect(const Rect.fromLTRB(0, 40, 132, 104));
    final paper = Rect.fromLTRB(42, 14 + off, 90, 92 + off);
    canvas.drawRect(paper, _fill(c.paper));
    canvas.drawRect(paper, _stroke(c.line));
    for (final (y, end) in [(54.0, 82.0), (62.0, 74.0), (70.0, 80.0)]) {
      canvas.drawLine(
        Offset(50, y + off),
        Offset(end, y + off),
        _stroke(c.soft),
      );
    }
    canvas.drawLine(
      Offset(64, 82 + off),
      Offset(82, 82 + off),
      _stroke(c.accent),
    );
    canvas.restore();
    _box(canvas, RRect.fromLTRBR(24, 22, 108, 46, const Radius.circular(6)));
    canvas.drawLine(
      const Offset(36, 40),
      const Offset(96, 40),
      _stroke(c.line),
    );
    canvas.drawCircle(
      const Offset(98, 31),
      2.5,
      _fill(c.accent, _blink(_phase(s, 2.4))),
    );
  }

  /// Boxes dropping onto a stack, one a beat after the other (art-drop).
  void _boxes(Canvas canvas, double s) {
    _ground(canvas, 90, 26, 106);
    final boxes = [
      (const Rect.fromLTWH(34, 62, 30, 28), 0.0, false),
      (const Rect.fromLTWH(68, 62, 30, 28), 0.3, false),
      (const Rect.fromLTWH(51, 34, 30, 28), 0.6, true),
    ];
    for (final (rect, delay, tape) in boxes) {
      final (op, dy, sc) = _drop(_phase(s, 4.2, delay));
      if (op <= 0) continue;
      canvas.save();
      canvas.translate(rect.center.dx, rect.center.dy + dy);
      canvas.scale(sc);
      canvas.translate(-rect.center.dx, -rect.center.dy);
      _box(
        canvas,
        RRect.fromRectAndRadius(rect, const Radius.circular(3)),
        opacity: op,
      );
      canvas.drawLine(
        Offset(rect.center.dx, rect.top),
        Offset(rect.center.dx, rect.top + 9),
        _stroke(tape ? c.accent : c.soft, op),
      );
      canvas.restore();
    }
  }

  /// A menu's lines building, a beat apart.
  void _menu(Canvas canvas, double s) {
    _box(
      canvas,
      RRect.fromLTRBR(36, 12, 96, 92, const Radius.circular(8)),
      fill: c.paper,
    );
    canvas.drawLine(
      const Offset(46, 26),
      const Offset(70, 26),
      _stroke(c.accent),
    );
    for (final (y, delay) in [(44.0, 0.3), (58.0, 0.6), (72.0, 0.9)]) {
      final (op, dy, _) = _drop(_phase(s, 4.2, delay));
      if (op <= 0) continue;
      canvas.drawCircle(Offset(48, y + dy), 3, _fill(c.line, op));
      canvas.drawLine(
        Offset(56, y + dy),
        Offset(86, y + dy),
        _stroke(c.soft, op),
      );
    }
  }

  /// A till: its lights coming on in turn, its drawer sliding shut.
  void _till(Canvas canvas, double s) {
    _ground(canvas, 92, 20, 112);
    final p = _phase(s, 3.2);
    final dy = p < 0.15
        ? 8.0
        : p < 0.45
        ? 8 * (1 - _ease((p - 0.15) / 0.3))
        : p < 0.85
        ? 0.0
        : 8 * _ease((p - 0.85) / 0.15);
    final drawer = RRect.fromLTRBR(
      24,
      68 + dy,
      108,
      84 + dy,
      const Radius.circular(4),
    );
    _box(canvas, drawer);
    canvas.drawLine(Offset(58, 76 + dy), Offset(74, 76 + dy), _stroke(c.line));
    _box(
      canvas,
      RRect.fromLTRBR(28, 28, 104, 70, const Radius.circular(6)),
      fill: c.paper,
    );
    canvas.drawRRect(
      RRect.fromLTRBR(38, 38, 70, 54, const Radius.circular(3)),
      _stroke(c.line),
    );
    for (final (x, delay) in [(80.0, 0.0), (88.0, 0.4), (96.0, 0.8)]) {
      canvas.drawCircle(
        Offset(x, 44),
        2.5,
        _fill(c.accent, _blink(_phase(s, 2.4, delay))),
      );
    }
  }

  /// A scooter on a road that runs under it.
  void _scooter(Canvas canvas, double s) {
    final shift = (s / 0.9 * 16) % 16;
    final road = _stroke(c.soft);
    for (var x = 8 - shift; x < 124; x += 16) {
      canvas.drawLine(Offset(x, 90), Offset(math.min(x + 8, 124), 90), road);
    }
    final ride = math.sin(2 * math.pi * s / 0.9) * 0.75 - 0.75;
    canvas.save();
    canvas.translate(0, ride);
    _box(canvas, RRect.fromLTRBR(28, 42, 52, 60, const Radius.circular(3)));
    canvas.drawLine(
      const Offset(30, 50),
      const Offset(50, 50),
      _stroke(c.accent),
    );
    final body = Path()
      ..moveTo(44, 78)
      ..lineTo(56, 60)
      ..lineTo(82, 60)
      ..lineTo(90, 78);
    canvas.drawPath(body, _stroke(c.line));
    canvas.drawLine(
      const Offset(50, 56),
      const Offset(64, 56),
      _stroke(c.line),
    );
    final bar = Path()
      ..moveTo(82, 60)
      ..lineTo(86, 46)
      ..lineTo(93, 46);
    canvas.drawPath(bar, _stroke(c.line));
    final spin = 2 * math.pi * s / 0.9;
    for (final at in const [Offset(44, 79), Offset(90, 79)]) {
      canvas.drawCircle(at, 9, _fill(c.paper));
      canvas.drawCircle(at, 9, _stroke(c.line));
      for (final a in [spin, spin + math.pi / 2]) {
        final d = Offset(math.cos(a) * 6, math.sin(a) * 6);
        canvas.drawLine(at - d, at + d, _stroke(c.soft));
      }
    }
    canvas.restore();
  }

  /// Two people, bobbing out of step.
  void _people(Canvas canvas, double s) {
    _ground(canvas, 88);
    for (final (x, delay, badge) in [(50.0, 0.0, false), (84.0, 1.4, true)]) {
      final dy = -5 * _wave(_phase(s, 2.8, delay));
      final shoulders = RRect.fromLTRBAndCorners(
        x - 17,
        58 + dy,
        x + 17,
        86 + dy,
        topLeft: const Radius.circular(16),
        topRight: const Radius.circular(16),
      );
      _box(canvas, shoulders, fill: badge ? c.paper : c.fill);
      canvas.drawCircle(Offset(x, 42 + dy), 10, _fill(c.paper));
      canvas.drawCircle(Offset(x, 42 + dy), 10, _stroke(c.line));
      if (badge) canvas.drawCircle(Offset(x + 9, 68 + dy), 3, _fill(c.accent));
    }
  }

  /// A magnifier, looking.
  void _magnifier(Canvas canvas, double s) {
    final dy = -5 * _wave(_phase(s, 2.8));
    final at = Offset(58, 46 + dy);
    canvas.drawCircle(at, 18, _fill(c.paper));
    canvas.drawCircle(at, 18, _stroke(c.line));
    canvas.drawLine(
      at + const Offset(-9, 0),
      at + const Offset(9, 0),
      _stroke(c.soft),
    );
    canvas.drawLine(
      at + const Offset(13, 13),
      at + const Offset(28, 28),
      _stroke(c.line, 1, 4),
    );
    _twinkle(canvas, const Offset(98, 28), _phase(s, 2.2));
    _twinkle(canvas, const Offset(32, 76), _phase(s, 2.2, 1.1));
  }

  @override
  bool shouldRepaint(_ArtPainter old) => old.art != art || old.c != c;
}

// --- Loading -----------------------------------------------------------------

/// The loading animation, as the console draws it (styles/skeleton.css):
/// three balls in the public site's yellow ([AppColors.offset]) bouncing in a
/// wave — squashing as they land, stretching as they leave, rising slower than
/// they fall — over shadows that shrink and fade as they go up. One animation
/// for everything that hasn't arrived, in place of the skeletons. Still for
/// a device that asks for no animations.
///
/// [size] is the ball's height of travel plus its own, as a box: 46 for a
/// page's worth of waiting, smaller inside a panel or a button.
class LoadingDots extends StatefulWidget {
  const LoadingDots({super.key, this.size = 46});

  final double size;

  @override
  State<LoadingDots> createState() => _LoadingDotsState();
}

class _LoadingDotsState extends State<LoadingDots>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = _holdStill(context);
    if (_still) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final ball = (widget.size * 0.3).clamp(6.0, 14.0);
    return Center(
      child: SizedBox(
        width: ball * 3 + ball * 0.75 * 2,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => CustomPaint(
            painter: _BouncePainter(
              t: _still ? 0.48 : _c.value,
              ball: ball,
              shadow: palette.text.withValues(alpha: 0.14),
            ),
          ),
        ),
      ),
    );
  }
}

class _BouncePainter extends CustomPainter {
  _BouncePainter({required this.t, required this.ball, required this.shadow});

  /// Where the wave is, 0..1 of a bounce.
  final double t;
  final double ball;
  final Color shadow;

  @override
  void paint(Canvas canvas, Size size) {
    final gap = ball * 0.75;
    final ground = size.height - ball * 0.45;
    final rise = size.height - ball * 1.6;
    for (var i = 0; i < 3; i++) {
      // Each a beat behind the one before.
      final p = (t - i * 0.127) % 1.0;
      final b = _bounce(p);
      final cx = ball / 2 + i * (ball + gap);

      // The shadow: widest and darkest on the ground.
      final lift = b.lift.clamp(0.0, 1.0);
      final shadowPaint = Paint()
        ..color = shadow.withValues(alpha: shadow.a * (1 - 0.65 * lift));
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx, ground + ball * 0.3),
          width: ball * (1.15 - 0.7 * lift),
          height: ball * 0.28,
        ),
        shadowPaint,
      );

      // The ball, squashed or stretched from its bottom.
      final w = ball * b.sx;
      final h = ball * b.sy;
      final bottom = ground - rise * b.lift;
      final rect = Rect.fromLTWH(cx - w / 2, bottom - h, w, h);
      canvas.drawOval(rect, Paint()..color = AppColors.offset);
      // A touch of the ink it's paired with, so it holds on a white page.
      canvas.drawOval(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = AppColors.onOffset.withValues(alpha: 0.1),
      );
    }
  }

  /// The console's keyframes: off the ground fast and slowing to the top,
  /// gathering speed on the way down; squash at the bottom, stretch just
  /// after it and just before it.
  static ({double lift, double sx, double sy}) _bounce(double p) {
    double lerp(double a, double b, double k) => a + (b - a) * k;
    if (p < 0.10) {
      final k = Curves.easeOut.transform(p / 0.10);
      return (
        lift: lerp(0, 0.15, k),
        sx: lerp(1.22, 0.86, k),
        sy: lerp(0.74, 1.16, k),
      );
    }
    if (p < 0.48) {
      final k = Curves.easeOut.transform((p - 0.10) / 0.38);
      return (
        lift: lerp(0.15, 1, k),
        sx: lerp(0.86, 1, k),
        sy: lerp(1.16, 1, k),
      );
    }
    if (p < 0.86) {
      final k = Curves.easeIn.transform((p - 0.48) / 0.38);
      return (
        lift: lerp(1, 0.08, k),
        sx: lerp(1, 0.9, k),
        sy: lerp(1, 1.12, k),
      );
    }
    final k = Curves.easeOut.transform((p - 0.86) / 0.14);
    return (
      lift: lerp(0.08, 0, k),
      sx: lerp(0.9, 1.22, k),
      sy: lerp(1.12, 0.74, k),
    );
  }

  @override
  bool shouldRepaint(_BouncePainter old) =>
      old.t != t || old.ball != ball || old.shadow != shadow;
}
