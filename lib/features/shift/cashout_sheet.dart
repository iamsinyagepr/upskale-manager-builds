import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/shift.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/states.dart';
import '../printing/receipt_printer.dart';
import '../printing/receipt_settings.dart';
import 'shift_controller.dart';

/// Knocking off: count the drawer, hand the till back.
///
/// **The count comes before the expected figure is shown.** A cashier who can
/// see what the drawer should hold before they count it is being invited to
/// type that number, and a cash-up that always balances is a cash-up nobody is
/// doing — the whole reason to record a variance is that it is sometimes not
/// zero. The comparison appears after they commit to a count.
Future<void> showCashout(
  BuildContext context,
  WidgetRef ref, {
  required String storeId,
  required String currency,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _CashoutDialog(storeId: storeId, currency: currency),
);

class _CashoutDialog extends ConsumerStatefulWidget {
  const _CashoutDialog({required this.storeId, required this.currency});

  final String storeId;
  final String currency;

  @override
  ConsumerState<_CashoutDialog> createState() => _CashoutDialogState();
}

class _CashoutDialogState extends ConsumerState<_CashoutDialog> {
  final _counted = TextEditingController();
  final _notes = TextEditingController();

  ShiftSummary? _before;
  ShiftSummary? _done;
  bool _doneProvisionally = false;
  bool _loading = true;

  bool _printing = false;
  String? _printProblem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final summary = await ref
        .read(shiftControllerProvider(widget.storeId).notifier)
        .summary();
    if (!mounted) return;
    setState(() {
      _before = summary;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _counted.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    final result = await ref
        .read(shiftControllerProvider(widget.storeId).notifier)
        .close(
          countedCashCents: parseAmountToCents(_counted.text),
          notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        );
    if (!mounted || result == null) return;
    setState(() {
      _done = result.summary;
      _doneProvisionally = result.provisional;
    });
  }

  /// Prints the just-closed shift's handover report, on request rather than
  /// automatically — the same choice this app already leaves to a cashier
  /// for an order receipt.
  Future<void> _printHandover() async {
    final summary = _done;
    if (summary == null) return;

    setState(() {
      _printing = true;
      _printProblem = null;
    });

    final problem = await ReceiptPrinter(ref.read(receiptSettingsProvider))
        .printShiftSummary(
          summary,
          widget.currency,
          cashier: ref.read(rolesProvider).valueOrNull?.user.label,
          logoUrl: ref.read(storeDetailProvider(widget.storeId)).valueOrNull?.logoUrl,
        );

    if (!mounted) return;
    setState(() {
      _printing = false;
      _printProblem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final state = ref.watch(shiftControllerProvider(widget.storeId));

    return AlertDialog(
      backgroundColor: palette.card,
      title: Text(
        _done == null ? 'Cash up' : 'Shift closed',
        style: AppText.bodyStrong.copyWith(color: palette.text),
      ),
      content: SizedBox(
        width: 420,
        child: _loading
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 30),
                child: Loading(size: 26),
              )
            : SingleChildScrollView(
                child: _done != null
                    ? _Result(
                        summary: _done!,
                        currency: widget.currency,
                        provisional: _doneProvisionally,
                        onPrint: _printHandover,
                        printing: _printing,
                        printProblem: _printProblem,
                      )
                    : _Form(
                        summary: _before,
                        currency: widget.currency,
                        counted: _counted,
                        notes: _notes,
                        palette: palette,
                      ),
              ),
      ),
      actions: _done != null
          ? [
              AppButton(
                label: 'Done',
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 11,
                ),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ]
          : [
              TextButton(
                onPressed: state.busy
                    ? null
                    : () => Navigator.of(context).pop(),
                child: Text(
                  'Not yet',
                  style: AppText.body.copyWith(color: palette.text2),
                ),
              ),
              // **Listening, not merely reading.**
              //
              // This button is disabled until a figure has been counted, which
              // it decides by reading _counted.text - and nothing here was
              // watching that controller. Typing changed the text and rebuilt
              // nothing, so the button stayed grey until some unrelated
              // rebuild happened along. It looked like a slow button and was
              // really a stale one.
              //
              // A builder on the controller rather than a listener that calls
              // setState: the sheet also holds a notes field and a summary of
              // the shift, and redrawing all of that on every keystroke is a
              // bigger hammer than one button needs.
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _counted,
                builder: (context, counted, _) => AppButton(
                  label: 'Close shift',
                  loading: state.busy,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                  onPressed: counted.text.trim().isEmpty ? null : _close,
                ),
              ),
            ],
    );
  }
}

/// What the shift did, and the box to count into.
class _Form extends StatelessWidget {
  const _Form({
    required this.summary,
    required this.currency,
    required this.counted,
    required this.notes,
    required this.palette,
  });

  final ShiftSummary? summary;
  final String currency;
  final TextEditingController counted;
  final TextEditingController notes;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    final takings = summary?.takings ?? const ShiftTakings();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Sales, not the answer. Everything here is a fact about the shift; the
        // figure the drawer should hold is deliberately not among them until
        // the count is in.
        _Line(label: 'Orders', value: '${takings.orders}', palette: palette),
        _Line(
          label: 'Sold',
          value: formatMoney(takings.totalCents, currency),
          palette: palette,
        ),
        _Line(
          label: 'Card',
          value: formatMoney(takings.cardCents, currency),
          palette: palette,
          quiet: true,
        ),
        if (takings.mobileMoneyCents > 0)
          _Line(
            label: 'Transfer',
            value: formatMoney(takings.mobileMoneyCents, currency),
            palette: palette,
            quiet: true,
          ),
        if (takings.otherCents > 0)
          _Line(
            label: 'Other',
            value: formatMoney(takings.otherCents, currency),
            palette: palette,
            quiet: true,
          ),

        const SizedBox(height: 14),
        Text(
          'Count the drawer',
          style: AppText.label.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 5),
        AppInput(
          controller: counted,
          placeholder: '0.00',
          fill: palette.bg2,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        const SizedBox(height: 4),
        Text(
          'Everything in the drawer, including the float you started with.',
          style: AppText.micro.copyWith(color: palette.text2),
        ),

        const SizedBox(height: 10),
        AppInput(
          controller: notes,
          placeholder: 'Anything worth noting (optional)',
          fill: palette.bg2,
          maxLines: 2,
        ),
      ],
    );
  }
}

/// The comparison, once the count is committed.
class _Result extends StatelessWidget {
  const _Result({
    required this.summary,
    required this.currency,
    required this.provisional,
    required this.onPrint,
    required this.printing,
    this.printProblem,
  });

  final ShiftSummary summary;
  final String currency;

  /// True when [summary] was computed on this device rather than confirmed
  /// by the server — see ShiftController.close. Card/other takings, items
  /// sold and stock used are all unknown in that case; only the cash figure
  /// is shown with confidence, because it comes from this device's own
  /// drawer rather than from a guess.
  final bool provisional;

  final VoidCallback onPrint;
  final bool printing;

  /// What went wrong with the last print, if anything. Null both before a
  /// print is tried and after one succeeds.
  final String? printProblem;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final variance = summary.varianceCents ?? 0;

    // Short is the one worth colouring. Over is worth showing and is usually a
    // miscount rather than a problem, so it does not get the alarm.
    final colour = switch (variance) {
      < 0 => AppColors.error,
      > 0 => const Color(0xFFE0A33A),
      _ => AppColors.primary,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (provisional) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.bg2,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.cloud_off, size: 18, color: palette.text2),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Provisional — this device is offline, so the cash '
                    'figure below is its own count. Card and other takings, '
                    'items sold, and stock will fill in once it syncs.',
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        _Line(
          label: 'Float',
          value: formatMoney(summary.shift.openingFloatCents, currency),
          palette: palette,
          quiet: true,
        ),
        if (!provisional)
          _Line(
            label: 'Cash taken',
            value: formatMoney(summary.takings.cashCents, currency),
            palette: palette,
            quiet: true,
          ),
        _Line(
          label: 'Expected',
          value: formatMoney(summary.expectedCashCents, currency),
          palette: palette,
        ),
        _Line(
          label: 'Counted',
          value: formatMoney(summary.shift.countedCashCents ?? 0, currency),
          palette: palette,
        ),

        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.bg2,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                variance == 0
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
                size: 18,
                color: colour,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(switch (variance) {
                  0 => 'The drawer balances.',
                  < 0 => '${formatMoney(-variance, currency)} short.',
                  _ => '${formatMoney(variance, currency)} over.',
                }, style: AppText.bodyStrong.copyWith(color: colour)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'The till is free. The next cashier can take it with their code.',
          style: AppText.micro.copyWith(color: palette.text2),
        ),

        if (summary.items.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Items sold',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 4),
          for (final item in summary.items)
            _Line(
              label: '${item.quantity}x ${item.name}',
              value: formatMoney(item.totalCents, currency),
              palette: palette,
              quiet: true,
            ),
        ],

        if (summary.stock.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Stock used',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 4),
          for (final line in summary.stock)
            _Line(
              label: '${line.name} · ${line.reason}',
              value: '${line.delta} ${line.unit}',
              palette: palette,
              quiet: true,
            ),
        ],

        const SizedBox(height: 16),
        AppButton(
          label: 'Print handover',
          icon: Icons.print_outlined,
          loading: printing,
          onPressed: onPrint,
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
        if (printProblem != null) ...[
          const SizedBox(height: 6),
          Text(
            printProblem!,
            textAlign: TextAlign.center,
            style: AppText.micro.copyWith(color: AppColors.error),
          ),
        ],
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.label,
    required this.value,
    required this.palette,
    this.quiet = false,
  });

  final String label;
  final String value;
  final AppPalette palette;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final style = quiet ? AppText.label : AppText.body;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: style.copyWith(color: palette.text2)),
          ),
          Text(value, style: style.copyWith(color: palette.text)),
        ],
      ),
    );
  }
}
