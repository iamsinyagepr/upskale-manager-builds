import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/models/shift.dart';

/// A till only ever rings up cash, card or transfer — mobile_money used to
/// be silently folded into "other" with no receipt line of its own. This
/// guards the wire parsing that split it out.
void main() {
  group('ShiftTakings', () {
    test('parses mobile_money_cents as its own field', () {
      final takings = ShiftTakings.fromJson({
        'orders': 4,
        'total_cents': 10000,
        'cash_cents': 4000,
        'card_cents': 3000,
        'mobile_money_cents': 2500,
        'other_cents': 500,
      });

      expect(takings.mobileMoneyCents, 2500);
      // The four buckets are a partition of the total — a receipt or a
      // cash-up screen that shows all of them must never show figures that
      // disagree with "Sold".
      expect(
        takings.cashCents +
            takings.cardCents +
            takings.mobileMoneyCents +
            takings.otherCents,
        takings.totalCents,
      );
    });

    test('mobile_money_cents defaults to zero when the server omits it', () {
      final takings = ShiftTakings.fromJson({
        'orders': 1,
        'total_cents': 1000,
        'cash_cents': 1000,
      });

      expect(takings.mobileMoneyCents, 0);
    });
  });
}
