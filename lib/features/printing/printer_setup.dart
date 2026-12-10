import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_button.dart';
import '../../widgets/info_note.dart';
import 'receipt_printer.dart';
import 'receipt_settings.dart';
import 'sample_receipt.dart';

/// Which printer this tablet talks to.
///
/// **Separate from the receipt's contents, because they are different jobs done
/// by different people at different times.** Pairing is done once, by whoever
/// sets the device up, and involves Bluetooth permissions and a MAC address.
/// What the receipt says is edited by the shop, repeatedly, and involves no
/// hardware at all. Putting both on one screen meant somebody adjusting a
/// footer scrolled past a list of Bluetooth devices to reach it.
///
/// This half is also the half that is per-DEVICE in the strongest sense: two
/// tablets in one shop share a footer and cannot share a printer.
///
/// **Asked at every till sign-in** ([onContinue] set: the till screen opens it
/// over the till once per session, see [printerPromptedForProvider]). The
/// printer this tablet remembers is the default, chosen already: continuing
/// with it is one tap, and picking another makes that the new default every
/// receipt prints to.
class PrinterSetup extends ConsumerStatefulWidget {
  const PrinterSetup({super.key, this.onContinue});

  /// Set when it's shown at a till sign-in: the button that carries on to the
  /// till. It also lays the setup out as a plain column (the sheet it sits in
  /// scrolls) and looks for printers as soon as it opens.
  final VoidCallback? onContinue;

  @override
  ConsumerState<PrinterSetup> createState() => _PrinterSetupState();
}

/// The session token printer setup was last shown for, so a till sign-in
/// asks once and a rebuild of the till doesn't ask again.
final printerPromptedForProvider = StateProvider<String?>((ref) => null);

class _PrinterSetupState extends ConsumerState<PrinterSetup> {
  List<BluetoothInfo>? _printers;
  bool _finding = false;
  bool _testing = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    // At a sign-in, the paired printers are listed straight away, the
    // remembered one ticked, rather than behind a button.
    if (widget.onContinue != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _find();
      });
    }
  }

  Future<void> _find() async {
    setState(() {
      _finding = true;
      _notice = null;
    });
    try {
      if (!await PrintBluetoothThermal.isPermissionBluetoothGranted) {
        _say('Bluetooth permission is needed to find a printer.');
        return;
      }
      if (!await PrintBluetoothThermal.bluetoothEnabled) {
        _say('Turn Bluetooth on first.');
        return;
      }
      // Paired, not discovered: a thermal printer is paired once in Android's
      // own settings, and re-implementing that here would be a worse version
      // of a screen every device already has.
      final found = await PrintBluetoothThermal.pairedBluetooths;
      if (!mounted) return;
      setState(() {
        _finding = false;
        _printers = found;
        _notice = found.isEmpty
            ? 'No paired devices. Pair the printer in Android settings, then '
                  'look again.'
            : null;
      });
    } catch (e) {
      _say('Could not look for printers: $e');
    }
  }

  void _say(String message) {
    if (!mounted) return;
    setState(() {
      _finding = false;
      _testing = false;
      _notice = message;
    });
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _notice = null;
    });
    final problem = await ReceiptPrinter(ref.read(receiptSettingsProvider))
        .print(sampleReceiptOrder, cashier: 'Test');
    _say(problem ?? 'Sent. Check the paper.');
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final s = ref.watch(receiptSettingsProvider);
    final atSignIn = widget.onContinue != null;

    final children = <Widget>[
      Text(
        atSignIn ? 'Printer for this shift' : 'Printer',
        style: AppText.title.copyWith(color: palette.text),
      ),
      const SizedBox(height: 10),
      const InfoNote(
        id: 'printers.pair-in-android',
        'Pair the printer in Android Bluetooth settings first. It appears '
        'here once the tablet knows it.',
      ),

      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              s.canPrint ? Icons.print : Icons.print_disabled,
              color: s.canPrint ? AppColors.primary : palette.text2,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.printerName ?? 'No printer chosen',
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                  Text(
                    s.canPrint
                        ? s.printerAddress!
                        : 'Nothing will print until one is.',
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                ],
              ),
            ),
            if (s.canPrint)
              IconButton(
                tooltip: 'Forget this printer',
                icon: Icon(Icons.close, color: palette.text2),
                onPressed: () => ref
                    .read(receiptSettingsProvider.notifier)
                    .save(s.copyWith(clearPrinter: true)),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),

      Row(
        children: [
          Expanded(
            child: AppButton(
              label: 'Look for printers',
              icon: Icons.bluetooth_searching,
              color: AppColors.secondary,
              loading: _finding,
              onPressed: _finding ? null : _find,
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
          ),
          if (s.canPrint) ...[
            const SizedBox(width: 8),
            Expanded(
              child: AppButton(
                label: 'Test print',
                icon: Icons.receipt_long,
                loading: _testing,
                onPressed: _testing ? null : _test,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
          ],
        ],
      ),

      if (_printers != null) ...[
        const SizedBox(height: 16),
        Text(
          'Paired devices',
          style: AppText.label.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 6),
        for (final p in _printers!)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppButton(
              label: p.name,
              icon: s.printerAddress == p.macAdress ? Icons.check : null,
              color: s.printerAddress == p.macAdress
                  ? AppColors.primary
                  : AppColors.secondary,
              expand: true,
              onPressed: () => ref
                  .read(receiptSettingsProvider.notifier)
                  .save(
                    s.copyWith(
                      printerAddress: p.macAdress,
                      printerName: p.name,
                    ),
                  ),
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
          ),
      ],

      if (_notice != null) ...[
        const SizedBox(height: 12),
        Text(_notice!, style: AppText.label.copyWith(color: palette.text2)),
      ],

      if (atSignIn) ...[
        const SizedBox(height: 18),
        AppButton(
          label: s.canPrint
              ? 'Continue with ${s.printerName ?? 'this printer'}'
              : 'Continue without a printer',
          icon: s.canPrint ? Icons.print : null,
          color: s.canPrint ? AppColors.primary : AppColors.secondary,
          expand: true,
          onPressed: widget.onContinue,
          padding: const EdgeInsets.symmetric(vertical: 14),
        ),
      ],
    ];

    // In the sign-in sheet, which scrolls itself; on its own, a list.
    return atSignIn
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: children,
          )
        : ListView(padding: const EdgeInsets.all(16), children: children);
  }
}
