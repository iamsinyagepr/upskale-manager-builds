import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers.dart';

/// What a printed receipt says, and whether one prints itself.
///
/// **Kept on the device, not on the store.** The obvious alternative is a
/// column on `stores`, shared by every till in the shop - and that is probably
/// where the header and footer eventually belong. It is not where the printer
/// belongs: a shop with a counter printer and a back-office one wants a
/// different paper width and a different MAC on each, and a server-side setting
/// would make the two fight. Since the two halves have to live together to be
/// edited as one screen, both are here.
///
/// The cost is that a replaced tablet starts from defaults, which is the same
/// cost as the alert tone and the theme.
class ReceiptSettings {
  const ReceiptSettings({
    this.header = '',
    this.footer = 'Thank you',
    this.printerAddress,
    this.printerName,
    this.paper = ReceiptPaper.mm80,
    this.autoPrint = false,
    this.showOrderNumber = true,
    this.showOptions = true,
    this.showCashier = true,
    this.copies = 1,
    this.printLogo = false,
  });

  /// Lines above the items - the shop's name, address, VAT number, whatever
  /// the law where they trade wants. Free text, printed centred, one line per
  /// newline: a receipt header is not a form, and every shop's is different.
  final String header;

  /// Printed at the bottom, centred. "Thank you", a returns policy, a website.
  final String footer;

  /// The paired printer's MAC. Null until somebody picks one, which is what
  /// [canPrint] tests.
  final String? printerAddress;

  /// Shown in settings so the choice is recognisable. The MAC is the identity.
  final String? printerName;

  final ReceiptPaper paper;

  /// Whether a completed sale prints without being asked.
  ///
  /// Off by default. A till that prints on every sale is right for a shop with
  /// a printer and wrong for one without, and the wrong default wastes a roll
  /// discovering itself.
  final bool autoPrint;

  final bool showOrderNumber;

  /// Whether an item's chosen options are itemised under it. Off makes a
  /// shorter receipt; on is what a customer needs to check they got what they
  /// asked for.
  final bool showOptions;

  final bool showCashier;

  /// How many to print per sale. Two is the shop-copy convention.
  final int copies;

  /// Whether the store's logo prints above the header text. Off by
  /// default — not every printer copes well with images, and a slow or
  /// garbled print is worse than no logo at all.
  final bool printLogo;

  /// Whether printing is even possible: a printer has been chosen.
  bool get canPrint => (printerAddress ?? '').isNotEmpty;

  ReceiptSettings copyWith({
    String? header,
    String? footer,
    String? printerAddress,
    String? printerName,
    bool clearPrinter = false,
    ReceiptPaper? paper,
    bool? autoPrint,
    bool? showOrderNumber,
    bool? showOptions,
    bool? showCashier,
    int? copies,
    bool? printLogo,
  }) => ReceiptSettings(
    header: header ?? this.header,
    footer: footer ?? this.footer,
    printerAddress: clearPrinter
        ? null
        : (printerAddress ?? this.printerAddress),
    printerName: clearPrinter ? null : (printerName ?? this.printerName),
    paper: paper ?? this.paper,
    autoPrint: autoPrint ?? this.autoPrint,
    showOrderNumber: showOrderNumber ?? this.showOrderNumber,
    showOptions: showOptions ?? this.showOptions,
    showCashier: showCashier ?? this.showCashier,
    copies: copies ?? this.copies,
    printLogo: printLogo ?? this.printLogo,
  );

  Map<String, dynamic> toJson() => {
    'header': header,
    'footer': footer,
    'printer_address': printerAddress,
    'printer_name': printerName,
    'paper': paper.name,
    'auto_print': autoPrint,
    'show_order_number': showOrderNumber,
    'show_options': showOptions,
    'show_cashier': showCashier,
    'copies': copies,
    'print_logo': printLogo,
  };

  factory ReceiptSettings.fromJson(Map<String, dynamic> j) => ReceiptSettings(
    header: j['header'] as String? ?? '',
    footer: j['footer'] as String? ?? 'Thank you',
    printerAddress: j['printer_address'] as String?,
    printerName: j['printer_name'] as String?,
    paper: ReceiptPaper.parse(j['paper'] as String?),
    autoPrint: j['auto_print'] as bool? ?? false,
    showOrderNumber: j['show_order_number'] as bool? ?? true,
    showOptions: j['show_options'] as bool? ?? true,
    showCashier: j['show_cashier'] as bool? ?? true,
    // Clamped on the way in as well as in the editor: a hand-edited
    // preferences file should not be able to start a hundred-copy print run.
    copies: ((j['copies'] as num?)?.toInt() ?? 1).clamp(1, 3),
    printLogo: j['print_logo'] as bool? ?? false,
  );
}

/// Roll width, which decides how many characters fit on a line.
enum ReceiptPaper {
  mm58,
  mm80;

  static ReceiptPaper parse(String? raw) =>
      raw == 'mm58' ? ReceiptPaper.mm58 : ReceiptPaper.mm80;

  String get label => this == mm58 ? '58mm' : '80mm';

  /// Characters per line at the default font. The layout is built from this
  /// rather than from the millimetres, because that is what the arithmetic
  /// actually needs.
  int get columns => this == mm58 ? 32 : 48;
}

class ReceiptSettingsController extends StateNotifier<ReceiptSettings> {
  ReceiptSettingsController(this._prefs) : super(_read(_prefs));

  final SharedPreferences _prefs;
  static const _key = 'onln.receipt_settings';

  static ReceiptSettings _read(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null) return const ReceiptSettings();
    try {
      return ReceiptSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // A settings file we cannot read is not worth taking the till down for.
      return const ReceiptSettings();
    }
  }

  Future<void> save(ReceiptSettings next) async {
    state = next;
    await _prefs.setString(_key, jsonEncode(next.toJson()));
  }
}

final receiptSettingsProvider =
    StateNotifierProvider<ReceiptSettingsController, ReceiptSettings>(
      (ref) => ReceiptSettingsController(ref.watch(sharedPreferencesProvider)),
    );
