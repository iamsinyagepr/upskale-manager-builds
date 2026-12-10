// The brand moved from a dark green to a light teal, and ink has to move with
// it.
//
// White on the old #009C51 was 3.63:1 — already poor, and it survived because
// nobody measured it. On #00D2A6 the same white is 2.19:1, which is not a
// near-miss but unreadable at a counter in daylight. Black on it is 9.60:1.
//
// So `AppColors.inkOn` derives the ink from the fill rather than each call site
// remembering, and these check the derivation actually clears AA rather than
// merely looking plausible.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/core/theme/app_colors.dart';

/// WCAG relative luminance.
double _luminance(Color c) {
  double channel(double v) {
    return v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4) as double;
  }

  return 0.2126 * channel(c.r) +
      0.7152 * channel(c.g) +
      0.0722 * channel(c.b);
}

/// WCAG contrast ratio between two opaque colours.
double contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('ink on a coloured fill', () {
    test('the accent takes dark ink, and it is legal', () {
      final ink = AppColors.inkOn(AppColors.primary);
      final ratio = contrast(ink, AppColors.primary);

      expect(
        ratio,
        greaterThanOrEqualTo(4.5),
        reason: 'ink on the accent is ${ratio.toStringAsFixed(2)}:1',
      );
      // Stated as well as measured: if the accent ever moves somewhere that
      // wants white, that is a deliberate change and this line should be the
      // one that fails first.
      expect(ink, Colors.black);
    });

    test('white on the accent would not have been', () {
      // The bug this rule exists to prevent, kept as a fact rather than a
      // memory. Any future palette that makes this pass has changed the accent
      // to something dark, and the test above should be revisited with it.
      expect(contrast(Colors.white, AppColors.primary), lessThan(4.5));
    });

    test('the secondary takes light ink, and it is legal', () {
      final ink = AppColors.inkOn(AppColors.secondary);
      final ratio = contrast(ink, AppColors.secondary);

      expect(
        ratio,
        greaterThanOrEqualTo(4.5),
        reason: 'ink on the secondary is ${ratio.toStringAsFixed(2)}:1',
      );
    });

    test('error keeps a legible label too', () {
      final ratio = contrast(AppColors.inkOn(AppColors.error), AppColors.error);
      expect(ratio, greaterThanOrEqualTo(4.5));
    });
  });

  group('body text on its own canvas', () {
    test('light', () {
      // Charcoal Gray on Soft Off-White.
      expect(
        contrast(AppColors.lightText, AppColors.lightBg),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(AppColors.lightText, AppColors.lightCard),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('dark', () {
      // Soft Off-White on Slate Black, and on the card that sits over it.
      expect(
        contrast(AppColors.darkText, AppColors.darkBg),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(AppColors.darkText, AppColors.darkCard),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  test('a card still reads as raised, not as a hole', () {
    // The ramp the palette's own comment describes: bg2 behind the page, the
    // page, then cards lighter than both. Changing the canvases to the brand's
    // is exactly the edit that could invert it.
    expect(
      _luminance(AppColors.darkCard),
      greaterThan(_luminance(AppColors.darkBg)),
      reason: 'a dark card must be lighter than the page behind it',
    );
    expect(
      _luminance(AppColors.darkBg),
      greaterThan(_luminance(AppColors.darkBg2)),
      reason: 'the recessed surface must be the deepest',
    );
    expect(
      _luminance(AppColors.lightCard),
      greaterThan(_luminance(AppColors.lightBg)),
      reason: 'a light card must be lighter than the page behind it',
    );
    expect(
      _luminance(AppColors.lightBg),
      greaterThan(_luminance(AppColors.lightBg2)),
    );
  });
}
