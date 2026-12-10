import 'package:flutter/material.dart';

/// The type scale. **Four sizes, and that is the whole of it.**
///
/// This started as a transcription of the reference app's call sites, which
/// set a size at the point of use — 35 here, 25 there, 18, 17, 16, 15, 14, 10 —
/// and the result was that two screens showing the same kind of thing looked
/// subtly different for no reason anybody could name.
///
/// So the steps are now **20 / 16 / 14 / 12**, and anything that wants to be
/// bigger or smaller than its neighbours has to pick one of them rather than
/// inventing a number. Emphasis is `bold` against regular at the same size,
/// which is how a price separates from the label beside it without changing
/// the rhythm of the page.
///
/// If something genuinely needs a fifth size, that is a conversation about the
/// layout rather than a `copyWith(fontSize: 22)`.
///
/// **The branding changed the faces, not the steps.** It specifies three
/// families and the wordmark's tracking, and gives no numeric UI scale — so
/// 20/16/14/12 stands, because inventing new numbers to look busy would move
/// every screen in the app for no stated reason. The faces are applied here
/// rather than at the theme so a widget reading AppText.body directly, of
/// which there are many, gets them too.
abstract final class AppText {
  /// The families, from the Upskale Labs branding.
  ///
  /// **Two sans faces, used for what each is good at.** Inter is the marketing
  /// and heading face and carries the wordmark's geometry; Plus Jakarta Sans
  /// was chosen for body and dense dashboards, which is most of this app. A
  /// till is the "enterprise dashboard at small sizes" case the branding names,
  /// so it takes the body face and headings take Inter.
  static const headingFace = 'Inter';
  static const bodyFace = 'Plus Jakarta Sans';

  /// For anything that is a code, a reference or a machine's own output — an
  /// order number, an API path, a schema version. Never for prose.
  static const monoFace = 'JetBrains Mono';

  /// The largest thing on a screen: a total, a modal title, a keypad digit.
  ///
  /// Tighter tracking than the default, matching the wordmark's -0.03em at
  /// display sizes: Inter set loose at 20pt reads as a system dialog rather
  /// than as this brand.
  static const title = TextStyle(
    fontFamily: headingFace,
    fontSize: 20,
    fontWeight: FontWeight.bold,
    height: 1.2,
    letterSpacing: -0.4,
  );

  /// Running text, and the default every `Text` gets without asking.
  static const body = TextStyle(
    fontFamily: bodyFace,
    fontSize: 16,
    height: 1.3,
  );

  /// An emphasised line of body text: a product name, a button label, an
  /// amount in a row.
  static const bodyStrong = TextStyle(
    fontFamily: bodyFace,
    fontSize: 16,
    fontWeight: FontWeight.bold,
    height: 1.3,
  );

  /// Metadata and secondary detail — an order number, a store name, a hint.
  static const label = TextStyle(
    fontFamily: bodyFace,
    fontSize: 14,
    height: 1.35,
  );

  /// The same, when it needs to carry weight.
  static const labelStrong = TextStyle(
    fontFamily: bodyFace,
    fontSize: 14,
    fontWeight: FontWeight.bold,
    height: 1.35,
  );

  /// The smallest thing that still has to be legible: a chip, a badge, a
  /// count. Always bold, because at this size regular weight disappears.
  static const micro = TextStyle(
    fontFamily: bodyFace,
    fontSize: 12,
    fontWeight: FontWeight.bold,
    height: 1.2,
  );
}
