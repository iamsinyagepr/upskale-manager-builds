// What ends up on the paper.
//
// The layout is testable because building it takes no printer: ReceiptPrinter
// separates deciding what the receipt says from sending it over Bluetooth, and
// only the second half needs hardware. These assert the first.

import 'package:flutter_test/flutter_test.dart';
import 'package:upskale_manager/features/printing/receipt_printer.dart';
import 'package:upskale_manager/features/printing/receipt_settings.dart';
import 'package:upskale_manager/models/order.dart';

void main() {
  group('a receipt', () {
    test('carries the header, the items and the total', () {
      final paper = _print(const ReceiptSettings(header: 'CHICKING\nMakhado'));

      expect(paper, contains('CHICKING'));
      expect(paper, contains('Makhado'));
      expect(paper, contains('Coleslaw'));
      expect(paper, contains('TOTAL'));
      // As the app formats it: ZAR uses a comma for the decimal separator, so
      // the receipt says R205,00. Asserting on the formatted string keeps this
      // honest about what a customer is handed.
      expect(paper, contains('R205,00'));
    });

    test('leaves out an empty header rather than printing a blank line', () {
      final paper = _lines(const ReceiptSettings(header: '   '));

      // A shop that has not set one should get a receipt that starts at the
      // order number, not one with an inch of nothing at the top.
      expect(paper.first.trim(), isNot(''));
    });

    test('fits the roll it is printed on', () {
      for (final settings in [
        const ReceiptSettings(paper: ReceiptPaper.mm58),
        const ReceiptSettings(paper: ReceiptPaper.mm80),
      ]) {
        for (final line in _lines(settings)) {
          expect(
            line.length,
            lessThanOrEqualTo(settings.paper.columns),
            reason: '"$line" runs off ${settings.paper.label} paper',
          );
        }
      }
    });

    test('puts the money hard against the right edge', () {
      // A column of totals that does not line up is the thing people notice
      // first about a badly made receipt.
      final settings = const ReceiptSettings(paper: ReceiptPaper.mm80);
      final total = _lines(settings).firstWhere((l) => l.startsWith('TOTAL'));

      expect(total.length, settings.paper.columns);
      expect(total.trimRight(), total);
    });
  });

  group('the switches', () {
    test('options can be left off', () {
      expect(_print(const ReceiptSettings()), contains('Chips'));
      expect(
        _print(const ReceiptSettings(showOptions: false)),
        isNot(contains('Chips')),
      );
    });

    test('the order number can be left off', () {
      expect(_print(const ReceiptSettings()), contains('A-1042'));
      expect(
        _print(const ReceiptSettings(showOrderNumber: false)),
        isNot(contains('A-1042')),
      );
    });

    test('the cashier appears only when there is one and it is wanted', () {
      expect(
        _print(const ReceiptSettings(), cashier: 'Thandi'),
        contains('Thandi'),
      );
      expect(
        _print(const ReceiptSettings(showCashier: false), cashier: 'Thandi'),
        isNot(contains('Thandi')),
      );
      // No shift open, so nobody to name. The line should not print empty.
      expect(_print(const ReceiptSettings()), isNot(contains('Served by')));
    });
  });

  group('the settings themselves', () {
    test('cannot be talked into a hundred-copy print run', () {
      final settings = ReceiptSettings.fromJson({'copies': 100});
      expect(settings.copies, 3);
    });

    test('know when printing is impossible', () {
      expect(const ReceiptSettings().canPrint, isFalse);
      expect(
        const ReceiptSettings(printerAddress: 'AA:BB:CC').canPrint,
        isTrue,
      );
    });

    test('default to not printing by itself', () {
      // A till that prints on every sale is right for a shop with a printer
      // and wrong for one without; the wrong default wastes a roll finding
      // that out.
      expect(const ReceiptSettings().autoPrint, isFalse);
    });

    test('survive a round trip through storage', () {
      const before = ReceiptSettings(
        header: 'CHICKING',
        footer: 'See you again',
        printerAddress: 'AA:BB:CC:DD:EE:FF',
        printerName: 'RPP02N',
        paper: ReceiptPaper.mm58,
        autoPrint: true,
        showOptions: false,
        copies: 2,
      );

      final after = ReceiptSettings.fromJson(before.toJson());

      expect(after.header, before.header);
      expect(after.footer, before.footer);
      expect(after.printerAddress, before.printerAddress);
      expect(after.paper, before.paper);
      expect(after.autoPrint, isTrue);
      expect(after.showOptions, isFalse);
      expect(after.copies, 2);
    });
  });
}

List<String> _lines(ReceiptSettings settings, {String? cashier}) =>
    ReceiptPrinter(settings).preview(_order, cashier: cashier);

String _print(ReceiptSettings settings, {String? cashier}) =>
    _lines(settings, cashier: cashier).join('\n');

/// A sale with the awkward parts: a long name, options, a discount and a tip.
final _order = Order.fromJson({
  'id': 'x',
  'order_number': 'A-1042',
  'store_id': 's',
  'customer_name': 'Walk-in',
  'status': 'delivered',
  'payment_status': 'paid',
  'payment_method': 'cash',
  'fulfilment_type': 'pickup',
  'channel': 'pos',
  'currency': 'ZAR',
  'subtotal_cents': 21500,
  'delivery_fee_cents': 0,
  'discount_cents': 1500,
  'tip_cents': 500,
  'total_cents': 20500,
  'created_at': '2026-09-02T12:30:00Z',
  'items': [
    {
      'id': '1',
      'product_name': 'Wicked Zinger Box Lrg Buddy',
      'quantity': 1,
      'unit_price_cents': 12900,
      'addons_total_cents': 0,
      'line_total_cents': 12900,
      'markup_cents': 0,
      'addons': [
        {'group_name': 'Side', 'name': 'Chips', 'quantity': 1},
      ],
    },
    {
      'id': '2',
      'product_name': 'Coleslaw',
      'quantity': 2,
      'unit_price_cents': 4300,
      'addons_total_cents': 0,
      'line_total_cents': 8600,
      'markup_cents': 0,
      'addons': <Map<String, dynamic>>[],
    },
  ],
});
