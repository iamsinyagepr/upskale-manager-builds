import 'package:intl/intl.dart';

/// The only place cents become a decimal. Everything upstream stays `int`.
///
/// South African convention is a space thousands separator and a comma
/// decimal: `R1 234,56`. Any `/ 100` outside this file is a bug — it
/// introduces IEEE-754 error that surfaces as `R159.39000000000001`, which is
/// exactly what the reference React app renders and what this corrects.
///
/// Currency is per store, so the code is always passed in rather than assumed.
/// Upskale Manager is not a South African app that happens to support other
/// currencies; it is a merchant app whose first merchants are South African.
String formatMoney(int cents, String currencyCode) {
  final format = NumberFormat.currency(
    locale: currencyCode == 'ZAR' ? 'en_ZA' : 'en_US',
    symbol: currencyCode == 'ZAR' ? 'R' : '$currencyCode ',
    decimalDigits: 2,
  );
  return format.format(cents / 100);
}

/// A signed price delta for an option row: `+R8,00`, `−R0,50`, `+R0,00`.
///
/// Uses a true minus (U+2212), not a hyphen.
String formatDelta(int cents, String currencyCode) {
  if (cents < 0) return '−${formatMoney(-cents, currencyCode)}';
  return '+${formatMoney(cents, currencyCode)}';
}

/// Parses what someone typed on the checkout keypad into cents.
///
/// The keypad accumulates a string — "12", "12.", "12.5" — because that is how
/// a person types an amount, and half-typed states have to render. It never
/// becomes a double: "12.5" is 1250 cents by string surgery, so a till cannot
/// acquire a rounding error between the keypad and the drawer.
int parseAmountToCents(String typed) {
  final trimmed = typed.trim();
  if (trimmed.isEmpty) return 0;

  final dot = trimmed.indexOf('.');
  final whole = dot == -1 ? trimmed : trimmed.substring(0, dot);
  final fraction = dot == -1 ? '' : trimmed.substring(dot + 1);

  final units = int.tryParse(whole.isEmpty ? '0' : whole) ?? 0;
  // Pad or truncate to exactly two digits: ".5" is 50 cents, ".567" is 56.
  final padded = fraction.padRight(2, '0').substring(0, 2);
  final cents = int.tryParse(padded) ?? 0;

  return units * 100 + cents;
}
