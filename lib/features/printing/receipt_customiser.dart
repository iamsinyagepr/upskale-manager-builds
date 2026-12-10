import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/order.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/info_note.dart';
import 'receipt_printer.dart';
import 'receipt_settings.dart';
import 'sample_receipt.dart';

/// What the receipt says.
///
/// **The preview is the point.** Every setting here changes something a metre
/// of paper away, and the loop of "change it, ring up a sale, look at the
/// paper" is slow enough that nobody does it - so headers stay wrong for
/// months. The panel on the right redraws on every keystroke against a
/// made-up order, at the exact character width of the chosen roll.
///
/// It is a guide rather than a proof: the preview lays the columns out in Dart
/// and the printer lays them out in ESC/POS, so a receipt with unusually long
/// item names can wrap differently on paper. Everything that decides content -
/// which lines appear, what they say, in what order - is shared.
///
/// **Pairing is next door**, in PrinterSetup. Editing a footer and choosing a
/// Bluetooth device are different jobs done by different people at different
/// times, and one screen made the frequent one scroll past the rare one.
///
/// **A route rather than a modal.** It was a 620px box floating over the till,
/// which is a strange place to do half an hour of fiddling: the sheet clipped
/// the form, the preview was squeezed into whatever was left, and the till
/// underneath was still live. Pushed as its own screen it gets the whole
/// window, which is the only way the tablet's side-by-side is worth having.
///
/// On a phone the preview will not fit beside anything, so it moves behind a
/// button. That is a real loss — watching the paper change as you type is the
/// point — and it is still better than the alternative it replaces, which was
/// a 620px form with the preview stacked under it, reachable only by
/// scrolling past every setting.
class ReceiptCustomiser extends ConsumerStatefulWidget {
  const ReceiptCustomiser({super.key});

  /// Opens it over whatever is on screen.
  static Future<void> open(BuildContext context) =>
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const ReceiptCustomiser()));

  @override
  ConsumerState<ReceiptCustomiser> createState() => _ReceiptCustomiserState();
}

class _ReceiptCustomiserState extends ConsumerState<ReceiptCustomiser> {
  late final TextEditingController _header;
  late final TextEditingController _footer;

  /// Whether the phone's preview is up. Never used on a wide screen, where the
  /// preview is simply there.
  bool _previewOpen = false;

  @override
  void initState() {
    super.initState();
    final s = ref.read(receiptSettingsProvider);
    _header = TextEditingController(text: s.header);
    _footer = TextEditingController(text: s.footer);
  }

  @override
  void dispose() {
    _header.dispose();
    _footer.dispose();
    super.dispose();
  }

  Future<void> _save(ReceiptSettings next) =>
      ref.read(receiptSettingsProvider.notifier).save(next);

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final s = ref.watch(receiptSettingsProvider);
    final wide = MediaQuery.sizeOf(context).width > 900;

    final form = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const InfoNote(
          id: 'receipts.what-this-is',
          'This is what prints after a sale. The panel beside it is what the '
          'paper will look like.',
        ),

        _switch(
          palette,
          'Business logo',
          'Prints the store\'s logo above the header. Turn it off if the '
              'printer struggles with images.',
          s.printLogo,
          (v) => _save(s.copyWith(printLogo: v)),
        ),
        const SizedBox(height: 12),

        _label(palette, 'Header'),
        AppInput(
          controller: _header,
          fill: palette.bg2,
          maxLines: 4,
          placeholder: 'Shop name\nAddress\nVAT number',
          onChanged: (v) => _save(s.copyWith(header: v)),
        ),
        const SizedBox(height: 14),

        _label(palette, 'Footer'),
        AppInput(
          controller: _footer,
          fill: palette.bg2,
          maxLines: 3,
          placeholder: 'Thank you',
          onChanged: (v) => _save(s.copyWith(footer: v)),
        ),
        const SizedBox(height: 18),

        _label(palette, 'Paper'),
        Row(
          children: [
            for (final paper in ReceiptPaper.values) ...[
              Expanded(
                child: AppButton(
                  label: paper.label,
                  color: s.paper == paper
                      ? AppColors.primary
                      : AppColors.secondary,
                  onPressed: () => _save(s.copyWith(paper: paper)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
              if (paper != ReceiptPaper.values.last) const SizedBox(width: 8),
            ],
          ],
        ),
        const SizedBox(height: 18),

        _switch(
          palette,
          'Print automatically',
          s.autoPrint
              ? 'A receipt prints as soon as a sale completes.'
              : 'Receipts print only when somebody taps Print.',
          s.autoPrint,
          (v) => _save(s.copyWith(autoPrint: v)),
        ),
        _switch(
          palette,
          'Order number',
          'The number the kitchen calls out.',
          s.showOrderNumber,
          (v) => _save(s.copyWith(showOrderNumber: v)),
        ),
        _switch(
          palette,
          'Item options',
          'What was chosen on each item - the size, the sauce, the extras.',
          s.showOptions,
          (v) => _save(s.copyWith(showOptions: v)),
        ),
        _switch(
          palette,
          'Cashier',
          'Who rang the sale up.',
          s.showCashier,
          (v) => _save(s.copyWith(showCashier: v)),
        ),

        const SizedBox(height: 6),
        _label(palette, 'Copies'),
        Row(
          children: [
            for (var n = 1; n <= 3; n++) ...[
              Expanded(
                child: AppButton(
                  label: '$n',
                  color: s.copies == n
                      ? AppColors.primary
                      : AppColors.secondary,
                  onPressed: () => _save(s.copyWith(copies: n)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
              if (n < 3) const SizedBox(width: 8),
            ],
          ],
        ),
      ],
    );

    final preview = _Preview(settings: s, order: sampleReceiptOrder);

    return Scaffold(
      backgroundColor: palette.bg,
      body: Stack(
        children: [
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: BackButton2(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(
                          'Receipt layout',
                          style: AppText.title.copyWith(color: palette.text),
                        ),
                      ),
                    ),

                    // Only where the preview is not already on screen. A button
                    // that opens what you are looking at is a button that teaches
                    // people the screen does not know what it is showing.
                    if (!wide)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: AppButton(
                          label: 'Preview',
                          icon: Icons.receipt_long,
                          color: AppColors.secondary,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          onPressed: () => setState(() => _previewOpen = true),
                        ),
                      ),
                  ],
                ),

                // Side by side where there is width for both, because the point is
                // watching the paper change as you type.
                Expanded(
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: form),
                            Expanded(child: preview),
                          ],
                        )
                      : form,
                ),
              ],
            ),
          ),

          if (_previewOpen)
            AppModal(
              open: true,
              onDismiss: () => setState(() => _previewOpen = false),
              child: SizedBox(height: 520, child: preview),
            ),
        ],
      ),
    );
  }

  Widget _label(AppPalette palette, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: Text(text, style: AppText.label.copyWith(color: palette.text2)),
  );

  Widget _switch(
    AppPalette palette,
    String title,
    String detail,
    bool value,
    ValueChanged<bool> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
              Text(detail, style: AppText.micro.copyWith(color: palette.text2)),
            ],
          ),
        ),
        Switch(
          value: value,
          activeThumbColor: AppColors.primary,
          onChanged: onChanged,
        ),
      ],
    ),
  );
}

/// The paper, drawn on screen.
class _Preview extends StatelessWidget {
  const _Preview({required this.settings, required this.order});

  final ReceiptSettings settings;
  final Order order;

  @override
  Widget build(BuildContext context) {
    final lines = ReceiptPrinter(settings).preview(order, cashier: 'Thandi');

    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      decoration: BoxDecoration(
        // White regardless of theme: it is a picture of paper, and paper is
        // not dark at night.
        color: const Color(0xFFFDFDF7),
        borderRadius: BorderRadius.circular(6),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Text(
          lines.join('\n'),
          // Monospace, because the columns are laid out in characters. A
          // proportional font would show a receipt that never lines up.
          style: const TextStyle(
            fontFamily: 'monospace',
            fontFamilyFallback: ['Courier New', 'monospace'],
            fontSize: 12,
            height: 1.35,
            color: Color(0xFF1A1A1A),
          ),
        ),
      ),
    );
  }
}
