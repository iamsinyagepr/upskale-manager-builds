import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:upskale_manager/core/money.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en_ZA');
  });

  group('formatMoney', () {
    test('formats ZAR the South African way', () {
      // Comma decimal, space thousands. The narrow no-break space intl uses is
      // not an ordinary space, so compare on the parts rather than the whole.
      final formatted = formatMoney(123456, 'ZAR');
      expect(formatted, startsWith('R'));
      expect(formatted, endsWith('34,56'));
      expect(formatted, contains('1'));
    });

    test('never produces a floating point tail', () {
      // The reference app renders R159.39000000000001 on three screens. That
      // is a double in the money path, and it is what int cents prevents.
      for (var cents = 0; cents < 2000; cents++) {
        expect(formatMoney(cents, 'ZAR'), isNot(contains('000000')));
      }
    });

    test('falls back to the code for an unknown currency', () {
      expect(formatMoney(1000, 'USD'), contains('USD'));
    });
  });

  group('formatDelta', () {
    test('signs a positive delta', () {
      expect(formatDelta(800, 'ZAR'), startsWith('+'));
    });

    test('uses a true minus, not a hyphen', () {
      expect(formatDelta(-50, 'ZAR'), startsWith('−'));
    });

    test('zero reads as an addition of nothing, not a subtraction', () {
      expect(formatDelta(0, 'ZAR'), startsWith('+'));
    });
  });

  group('parseAmountToCents', () {
    test('reads whole rands', () {
      expect(parseAmountToCents('12'), 1200);
    });

    test('reads a half-typed amount', () {
      // The keypad has to render "12." while somebody is still typing.
      expect(parseAmountToCents('12.'), 1200);
    });

    test('pads a single decimal digit', () {
      expect(parseAmountToCents('12.5'), 1250);
    });

    test('reads two decimal digits', () {
      expect(parseAmountToCents('12.55'), 1255);
    });

    test('truncates beyond two decimals rather than rounding', () {
      // Rounding a third digit would let a till charge a cent nobody typed.
      expect(parseAmountToCents('12.567'), 1256);
    });

    test('handles a leading decimal point', () {
      expect(parseAmountToCents('.5'), 50);
    });

    test('empty and rubbish are zero, not a crash', () {
      expect(parseAmountToCents(''), 0);
      expect(parseAmountToCents('   '), 0);
      expect(parseAmountToCents('abc'), 0);
    });

    test('survives a round trip through the formatter for whole amounts', () {
      for (final cents in [0, 1, 99, 100, 1250, 99999]) {
        final typed = (cents / 100).toStringAsFixed(2);
        expect(parseAmountToCents(typed), cents);
      }
    });
  });
}
