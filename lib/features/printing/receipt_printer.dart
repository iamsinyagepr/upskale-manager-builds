import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:image/image.dart' as img;
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

import '../../core/money.dart';
import '../../models/order.dart';
import '../../models/shift.dart';
import 'receipt_settings.dart';

/// Fetches, decodes and sizes a receipt logo — kept separate from
/// [ReceiptPrinter] so the result can be cached across it, which is
/// stateless and rebuilt on every print.
///
/// **Cached by URL, in memory, for the app's lifetime.** A till printing a
/// run of receipts should not refetch and redecode the same logo every
/// time; a changed logo just means a new URL (see how every other image in
/// this app is served) rather than a cache this needs to invalidate.
class _LogoCache {
  _LogoCache._();

  static final Map<String, img.Image?> _cache = {};

  /// The logo at [url], sized for [columns] worth of paper, or null if it
  /// could not be fetched or decoded. Never throws — a bad logo must not
  /// stop a receipt from printing.
  static Future<img.Image?> load(String url, int widthPx) async {
    final key = '$url@$widthPx';
    if (_cache.containsKey(key)) return _cache[key];

    img.Image? result;
    try {
      final res = await Dio().get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = res.data;
      if (bytes != null) {
        final decoded = img.decodeImage(Uint8List.fromList(bytes));
        if (decoded != null) {
          result = img.copyResize(decoded, width: widthPx);
        }
      }
    } catch (_) {
      // Offline, a bad URL, an unrecognised format — the receipt still
      // prints, just without the logo.
      result = null;
    }

    _cache[key] = result;
    return result;
  }
}

/// Turns an order into paper.
///
/// **The layout is built here and the bytes are sent here, but the two are
/// separate calls** - [build] is pure and takes no printer, so the customiser
/// can render exactly what would print without one attached, and a test can
/// assert on it. Only [print] touches Bluetooth.
class ReceiptPrinter {
  const ReceiptPrinter(this.settings);

  final ReceiptSettings settings;

  /// The receipt as text lines, exactly as they will be printed.
  ///
  /// Used by the preview in the customiser. Kept in step with [build] by being
  /// the thing [build] is written from: the ESC/POS generator lays out its own
  /// columns, so this reproduces that arithmetic rather than sharing it - which
  /// is a real duplication, and the reason the preview is described as a guide
  /// rather than a proof.
  List<String> preview(Order order, {String? cashier}) {
    final width = settings.paper.columns;
    final out = <String>[];

    void line([String s = '']) => out.add(s);
    void centred(String s) {
      for (final part in s.split('\n')) {
        final t = part.trim();
        if (t.isEmpty) {
          line();
          continue;
        }
        final pad = ((width - t.length) / 2).floor().clamp(0, width);
        line(' ' * pad + t);
      }
    }

    void spread(String left, String right) {
      final room = width - right.length;
      final l = left.length > room ? left.substring(0, room) : left;
      line(l.padRight(room) + right);
    }

    if (settings.header.trim().isNotEmpty) {
      centred(settings.header.trim());
      line();
    }

    if (settings.showOrderNumber) {
      spread('Order', order.orderNumber);
    }
    spread('Date', _stamp(order.createdAt));
    if (settings.showCashier && (cashier ?? '').isNotEmpty) {
      spread('Served by', cashier!);
    }

    line('-' * width);

    for (final item in order.items) {
      spread(
        '${item.quantity}x ${item.productName}',
        formatMoney(item.lineTotalCents, order.currency),
      );
      if (settings.showOptions && item.options.isNotEmpty) {
        // Indented and unpriced: the money is already in the line above, and
        // repeating it per option makes the column stop adding up.
        for (final part in _wrap('  ${item.optionsSummary}', width)) {
          line(part);
        }
      }
    }

    line('-' * width);

    spread('Subtotal', formatMoney(order.subtotalCents, order.currency));
    if (order.discountCents > 0) {
      spread(
        'Discount',
        '-${formatMoney(order.discountCents, order.currency)}',
      );
    }
    if (order.deliveryFeeCents > 0) {
      spread('Delivery', formatMoney(order.deliveryFeeCents, order.currency));
    }
    if (order.tipCents > 0) {
      spread('Tip', formatMoney(order.tipCents, order.currency));
    }
    spread('TOTAL', formatMoney(order.totalCents, order.currency));

    if ((order.paymentMethod ?? '').isNotEmpty) {
      spread('Paid by', order.paymentMethod!);
    }

    if (settings.footer.trim().isNotEmpty) {
      line();
      centred(settings.footer.trim());
    }

    return out;
  }

  /// The ESC/POS byte stream for [order].
  Future<List<int>> build(Order order, {String? cashier, String? logoUrl}) async {
    // The default profile. A named one per printer model buys code-page and
    // barcode support this receipt does not use, and loading one that a device
    // does not have throws.
    final profile = await CapabilityProfile.load();
    final generator = Generator(
      settings.paper == ReceiptPaper.mm58 ? PaperSize.mm58 : PaperSize.mm80,
      profile,
    );

    final bytes = <int>[];

    bytes.addAll(await _logoBytes(generator, logoUrl));

    if (settings.header.trim().isNotEmpty) {
      for (final part in settings.header.trim().split('\n')) {
        bytes.addAll(
          generator.text(
            part.trim(),
            styles: const PosStyles(align: PosAlign.center, bold: true),
          ),
        );
      }
      bytes.addAll(generator.feed(1));
    }

    if (settings.showOrderNumber) {
      bytes.addAll(_row(generator, 'Order', order.orderNumber));
    }
    bytes.addAll(_row(generator, 'Date', _stamp(order.createdAt)));
    if (settings.showCashier && (cashier ?? '').isNotEmpty) {
      bytes.addAll(_row(generator, 'Served by', cashier!));
    }

    bytes.addAll(generator.hr());

    for (final item in order.items) {
      bytes.addAll(
        _row(
          generator,
          '${item.quantity}x ${item.productName}',
          formatMoney(item.lineTotalCents, order.currency),
        ),
      );
      if (settings.showOptions && item.options.isNotEmpty) {
        bytes.addAll(generator.text('  ${item.optionsSummary}'));
      }
    }

    bytes.addAll(generator.hr());

    bytes.addAll(
      _row(
        generator,
        'Subtotal',
        formatMoney(order.subtotalCents, order.currency),
      ),
    );
    if (order.discountCents > 0) {
      bytes.addAll(
        _row(
          generator,
          'Discount',
          '-${formatMoney(order.discountCents, order.currency)}',
        ),
      );
    }
    if (order.deliveryFeeCents > 0) {
      bytes.addAll(
        _row(
          generator,
          'Delivery',
          formatMoney(order.deliveryFeeCents, order.currency),
        ),
      );
    }
    if (order.tipCents > 0) {
      bytes.addAll(
        _row(generator, 'Tip', formatMoney(order.tipCents, order.currency)),
      );
    }
    // Doubled height, because this is the one number anybody looks for.
    bytes.addAll(
      _row(
        generator,
        'TOTAL',
        formatMoney(order.totalCents, order.currency),
        bold: true,
      ),
    );

    if ((order.paymentMethod ?? '').isNotEmpty) {
      bytes.addAll(_row(generator, 'Paid by', order.paymentMethod!));
    }

    if (settings.footer.trim().isNotEmpty) {
      bytes.addAll(generator.feed(1));
      for (final part in settings.footer.trim().split('\n')) {
        bytes.addAll(
          generator.text(
            part.trim(),
            styles: const PosStyles(align: PosAlign.center),
          ),
        );
      }
    }

    // Feed before the cut, so the tear-off is below the last line rather than
    // through it - the blade sits a couple of centimetres past the head.
    bytes.addAll(generator.feed(2));
    bytes.addAll(generator.cut());

    return bytes;
  }

  /// Sends [order] to the paired printer.
  ///
  /// Returns a human-readable problem, or null when it printed. **Never
  /// throws**: this is called on the path where a sale has just completed and
  /// the money is already in the drawer. A printer that is off, out of paper or
  /// out of range must not take the till down or make the cashier think the
  /// sale failed.
  Future<String?> print(Order order, {String? cashier, String? logoUrl}) async {
    final address = settings.printerAddress;
    if (address == null || address.isEmpty) {
      return 'No printer chosen yet.';
    }

    try {
      if (!await PrintBluetoothThermal.bluetoothEnabled) {
        return 'Bluetooth is off.';
      }

      // Connecting when already connected is not free on every device, and the
      // plugin holds one connection at a time.
      if (!await PrintBluetoothThermal.connectionStatus) {
        final ok = await PrintBluetoothThermal.connect(
          macPrinterAddress: address,
        );
        if (!ok) return 'Could not reach the printer.';
      }

      final bytes = await build(order, cashier: cashier, logoUrl: logoUrl);
      for (var i = 0; i < settings.copies; i++) {
        final wrote = await PrintBluetoothThermal.writeBytes(bytes);
        if (!wrote) return 'The printer refused the receipt.';
      }
      return null;
    } catch (e) {
      // Bluetooth stacks throw platform exceptions of many shapes; none of
      // them are worth a stack trace at a counter.
      return 'Printing failed: $e';
    }
  }

  /// The ESC/POS byte stream for a shift handover report.
  ///
  /// A second build path rather than a branch inside [build]: a shift has no
  /// items with options and quantities on order lines, no discount or
  /// delivery fee - it has takings split by payment method, what was sold,
  /// what moved on the shelves, and a cash count. Forcing the two shapes
  /// through one method would mean guarding every section of that one for
  /// which kind of receipt it was building.
  Future<List<int>> buildShiftSummary(
    ShiftSummary summary,
    String currency, {
    String? cashier,
    String? logoUrl,
  }) async {
    final profile = await CapabilityProfile.load();
    final generator = Generator(
      settings.paper == ReceiptPaper.mm58 ? PaperSize.mm58 : PaperSize.mm80,
      profile,
    );

    final bytes = <int>[];

    bytes.addAll(await _logoBytes(generator, logoUrl));

    if (settings.header.trim().isNotEmpty) {
      for (final part in settings.header.trim().split('\n')) {
        bytes.addAll(
          generator.text(
            part.trim(),
            styles: const PosStyles(align: PosAlign.center, bold: true),
          ),
        );
      }
      bytes.addAll(generator.feed(1));
    }

    bytes.addAll(
      generator.text(
        'SHIFT HANDOVER',
        styles: const PosStyles(align: PosAlign.center, bold: true),
      ),
    );
    bytes.addAll(generator.feed(1));

    if (settings.showCashier && (cashier ?? '').isNotEmpty) {
      bytes.addAll(_row(generator, 'Cashier', cashier!));
    }
    bytes.addAll(_row(generator, 'Opened', _stamp(summary.shift.openedAt)));
    if (summary.shift.closedAt != null) {
      bytes.addAll(_row(generator, 'Closed', _stamp(summary.shift.closedAt!)));
    }

    bytes.addAll(generator.hr());

    final takings = summary.takings;
    bytes.addAll(_row(generator, 'Orders', '${takings.orders}'));
    bytes.addAll(
      _row(generator, 'Sold', formatMoney(takings.totalCents, currency)),
    );
    bytes.addAll(
      _row(generator, 'Cash', formatMoney(takings.cashCents, currency)),
    );
    bytes.addAll(
      _row(generator, 'Card', formatMoney(takings.cardCents, currency)),
    );
    if (takings.mobileMoneyCents > 0) {
      bytes.addAll(
        _row(
          generator,
          'Transfer',
          formatMoney(takings.mobileMoneyCents, currency),
        ),
      );
    }
    if (takings.otherCents > 0) {
      bytes.addAll(
        _row(generator, 'Other', formatMoney(takings.otherCents, currency)),
      );
    }

    if (summary.items.isNotEmpty) {
      bytes.addAll(generator.hr());
      bytes.addAll(generator.text('ITEMS SOLD', styles: _boldStyle));
      for (final item in summary.items) {
        bytes.addAll(
          _row(
            generator,
            '${item.quantity}x ${item.name}',
            formatMoney(item.totalCents, currency),
          ),
        );
      }
    }

    if (summary.stock.isNotEmpty) {
      bytes.addAll(generator.hr());
      bytes.addAll(generator.text('STOCK USED', styles: _boldStyle));
      for (final line in summary.stock) {
        bytes.addAll(
          _row(
            generator,
            '${line.name} (${line.reason})',
            '${line.delta} ${line.unit}',
          ),
        );
      }
    }

    bytes.addAll(generator.hr());

    bytes.addAll(
      _row(
        generator,
        'Float',
        formatMoney(summary.shift.openingFloatCents, currency),
      ),
    );
    bytes.addAll(
      _row(
        generator,
        'Expected',
        formatMoney(summary.expectedCashCents, currency),
      ),
    );
    if (summary.shift.countedCashCents != null) {
      bytes.addAll(
        _row(
          generator,
          'Counted',
          formatMoney(summary.shift.countedCashCents!, currency),
        ),
      );
    }
    if (summary.varianceCents != null) {
      final variance = summary.varianceCents!;
      bytes.addAll(
        _row(
          generator,
          variance < 0 ? 'Short' : 'Over',
          formatMoney(variance.abs(), currency),
          bold: true,
        ),
      );
    }

    if (settings.footer.trim().isNotEmpty) {
      bytes.addAll(generator.feed(1));
      for (final part in settings.footer.trim().split('\n')) {
        bytes.addAll(
          generator.text(
            part.trim(),
            styles: const PosStyles(align: PosAlign.center),
          ),
        );
      }
    }

    bytes.addAll(generator.feed(2));
    bytes.addAll(generator.cut());

    return bytes;
  }

  /// Sends a shift handover report to the paired printer — [print]'s twin for
  /// [buildShiftSummary]. Same never-throws contract: a printer problem here
  /// must not make a cashier think the shift did not actually close.
  Future<String?> printShiftSummary(
    ShiftSummary summary,
    String currency, {
    String? cashier,
    String? logoUrl,
  }) async {
    final address = settings.printerAddress;
    if (address == null || address.isEmpty) {
      return 'No printer chosen yet.';
    }

    try {
      if (!await PrintBluetoothThermal.bluetoothEnabled) {
        return 'Bluetooth is off.';
      }

      if (!await PrintBluetoothThermal.connectionStatus) {
        final ok = await PrintBluetoothThermal.connect(
          macPrinterAddress: address,
        );
        if (!ok) return 'Could not reach the printer.';
      }

      final bytes = await buildShiftSummary(
        summary,
        currency,
        cashier: cashier,
        logoUrl: logoUrl,
      );
      for (var i = 0; i < settings.copies; i++) {
        final wrote = await PrintBluetoothThermal.writeBytes(bytes);
        if (!wrote) return 'The printer refused the receipt.';
      }
      return null;
    } catch (e) {
      return 'Printing failed: $e';
    }
  }

  /// The logo, as ESC/POS image bytes, or nothing.
  ///
  /// A missing setting, a missing URL, or a failed fetch/decode all take the
  /// same silent path — see [_LogoCache.load]. Sized to the paper's own
  /// pixel width (58mm/80mm printers commonly raster at 384/576px) so the
  /// image fills the line rather than sitting cropped or with a gap beside
  /// it.
  Future<List<int>> _logoBytes(Generator generator, String? url) async {
    if (!settings.printLogo || url == null || url.isEmpty) return const [];
    final widthPx = settings.paper == ReceiptPaper.mm58 ? 384 : 576;
    final logo = await _LogoCache.load(url, widthPx);
    if (logo == null) return const [];

    try {
      return [
        ...generator.image(logo, align: PosAlign.center),
        ...generator.feed(1),
      ];
    } catch (_) {
      // A generator that cannot turn this particular image into bytes
      // should not stop the rest of the receipt from printing.
      return const [];
    }
  }

  static const _boldStyle = PosStyles(bold: true);

  List<int> _row(Generator g, String left, String right, {bool bold = false}) =>
      g.row([
        PosColumn(
          text: left,
          width: 8,
          styles: PosStyles(bold: bold),
        ),
        PosColumn(
          text: right,
          width: 4,
          styles: PosStyles(align: PosAlign.right, bold: bold),
        ),
      ]);

  static String _stamp(DateTime at) {
    final l = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)}/${l.year} '
        '${two(l.hour)}:${two(l.minute)}';
  }

  static List<String> _wrap(String text, int width) {
    if (text.length <= width) return [text];
    final out = <String>[];
    var rest = text;
    while (rest.length > width) {
      var cut = rest.lastIndexOf(' ', width);
      if (cut <= 0) cut = width;
      out.add(rest.substring(0, cut));
      rest = '  ${rest.substring(cut).trim()}';
    }
    if (rest.trim().isNotEmpty) out.add(rest);
    return out;
  }
}
