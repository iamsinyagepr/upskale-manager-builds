import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import 'catalogue_controller.dart';
import 'menu_source.dart';
import '../../core/providers.dart';

/// Building a menu from a photo or a PDF of one.
///
/// **UI only — nothing here reads anything.** There is no model behind it and
/// no endpoint to send a file to. What exists is the shape of the conversation:
/// pick a file, watch it be read, correct what came back, then create it. The
/// draft below is fabricated, and says so on screen.
///
/// It is worth building in this order because the hard part is not the reading.
/// A model that returns forty items with plausible names and wrong prices is
/// worse than no import at all, so the review step — every row editable, every
/// row droppable, nothing written until somebody presses the button — is the
/// feature. The extraction is the part that can be swapped later.
///
/// When it is wired up, the two things to keep:
///
///   * **The questions.** A menu photo does not say whether "Large +R10" is a
///     size on one burger or a group shared by nine, and guessing produces
///     nine duplicate groups. Ask.
///   * **Nothing is created until Create.** A half-imported menu that a shop
///     then has to clean up costs more than typing it.
class MenuImportSheet extends ConsumerStatefulWidget {
  const MenuImportSheet({
    super.key,
    required this.storeId,
    required this.onDismiss,
  });

  final String storeId;
  final VoidCallback onDismiss;

  @override
  ConsumerState<MenuImportSheet> createState() => _MenuImportSheetState();
}

enum _Step { pick, reading, question, review, done }

class _MenuImportSheetState extends ConsumerState<MenuImportSheet> {
  _Step _step = _Step.pick;
  String? _fileName;
  List<_DraftItem> _draft = [];

  /// The one question the mock asks. A real extraction would ask several, and
  /// they would come from the model rather than from a constant.
  bool? _sharedSizes;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return AppModal(
      open: true,
      onDismiss: widget.onDismiss,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          BackButton2(
            onPressed: widget.onDismiss,
            child: Text(
              'Import a menu',
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 12),
          switch (_step) {
            _Step.pick => _pick(context),
            _Step.reading => _reading(context),
            _Step.question => _question(context),
            _Step.review => _review(context),
            _Step.done => _done(context),
          },
        ],
      ),
    );
  }

  // --- Pick --------------------------------------------------------------

  Widget _pick(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Banner(
          text:
              'Not connected yet. This walks through the flow with an '
              'invented menu so the shape can be judged before the reading '
              'is built.',
        ),
        const SizedBox(height: 14),
        Text(
          'Upload a photo of your menu board, or a PDF from your printer. '
          'Every item comes back for you to check before anything is created.',
          style: AppText.label.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 16),
        _Source(
          icon: Icons.photo_camera_outlined,
          label: 'Take a photo',
          detail: 'A menu board, a laminated card, a chalkboard.',
          onTap: () => _read('Photo of the board'),
        ),
        _Source(
          icon: Icons.image_outlined,
          label: 'Choose an image',
          detail: 'Something already on this device.',
          onTap: () => _read('menu.jpg'),
        ),
        _Source(
          icon: Icons.picture_as_pdf_outlined,
          label: 'Upload a PDF',
          detail: 'The file your printer worked from.',
          onTap: () => _read('menu.pdf'),
        ),
      ],
    );
  }

  // --- Reading -----------------------------------------------------------

  void _read(String name) {
    setState(() {
      _fileName = name;
      _step = _Step.reading;
    });

    // Stands in for the round trip. Two seconds because the screen has to be
    // judged with the wait in it — an import that feels instant in a mock and
    // takes twenty seconds in life is a different screen.
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _step = _Step.question);
    });
  }

  Widget _reading(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 30),
      child: Column(
        children: [
          const CircularProgressIndicator(
            valueColor: AlwaysStoppedAnimation(AppColors.primary),
          ),
          const SizedBox(height: 16),
          Text(
            'Reading ${_fileName ?? 'your menu'}…',
            style: AppText.bodyStrong.copyWith(color: palette.text),
          ),
          const SizedBox(height: 4),
          Text(
            'Nothing is created yet.',
            style: AppText.micro.copyWith(color: palette.text2),
          ),
        ],
      ),
    );
  }

  // --- The question ------------------------------------------------------

  Widget _question(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'One thing is ambiguous',
          style: AppText.bodyStrong.copyWith(color: palette.text),
        ),
        const SizedBox(height: 6),
        Text(
          // The real reason this step exists. A photo cannot say whether a
          // size list belongs to one item or to all of them, and guessing
          // wrong produces nine duplicate groups a shop then has to merge.
          'Several items list Small, Medium and Large. Is that the same '
          'choice on all of them, or a different one per item?',
          style: AppText.label.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 14),
        _Answer(
          label: 'The same choice, shared',
          detail:
              'One option group, attached to each of them. Change the '
              'price once and it changes everywhere.',
          selected: _sharedSizes == true,
          onTap: () => setState(() => _sharedSizes = true),
        ),
        _Answer(
          label: 'Different per item',
          detail:
              'A separate group for each. Choose this when the sizes are '
              'priced differently per item.',
          selected: _sharedSizes == false,
          onTap: () => setState(() => _sharedSizes = false),
        ),
        const SizedBox(height: 14),
        AppButton(
          label: 'Continue',
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 14),
          onPressed: _sharedSizes == null
              ? null
              : () => setState(() {
                  _draft = _mockDraft();
                  _step = _Step.review;
                }),
        ),
      ],
    );
  }

  // --- Review ------------------------------------------------------------

  Widget _review(BuildContext context) {
    final palette = AppPalette.of(context);
    final keeping = _draft.where((d) => d.keep).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${_draft.length} items found',
          style: AppText.bodyStrong.copyWith(color: palette.text),
        ),
        const SizedBox(height: 4),
        Text(
          'Check the prices. This is the step that matters — a wrong price '
          'that goes live is a wrong price somebody is charged.',
          style: AppText.micro.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 300),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final item in _draft)
                _DraftRow(item: item, onChanged: _touch),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AppButton(
          label: keeping == 0
              ? 'Nothing selected'
              : 'Create $keeping item${keeping == 1 ? '' : 's'}',
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 14),
          onPressed: keeping == 0 ? null : _create,
        ),
      ],
    );
  }

  void _touch() => setState(() {});

  /// Creates the reviewed rows through the ordinary catalogue routes.
  ///
  /// **The one part of this that is real.** Whatever eventually does the
  /// reading, the writing goes through the same `createProduct` a person typing
  /// an item by hand uses — an import that had its own write path would be a
  /// second place for the markup rules to be got wrong.
  Future<void> _create() async {
    final controller = ref.read(
      catalogueControllerProvider(
        StoreMenuSource(ref.read(backendProvider), widget.storeId, ''),
      ).notifier,
    );

    for (final item in _draft.where((d) => d.keep)) {
      await controller.createProduct({
        'name': item.name.text.trim(),
        'price_cents': parseAmountToCents(item.price.text),
        'is_available': true,
        'is_available_online': true,
      });
    }
    if (mounted) setState(() => _step = _Step.done);
  }

  Widget _done(BuildContext context) {
    final palette = AppPalette.of(context);
    final made = _draft.where((d) => d.keep).length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 20),
        const Icon(Icons.check_circle, color: AppColors.primary, size: 42),
        const SizedBox(height: 12),
        Text(
          '$made item${made == 1 ? '' : 's'} added',
          style: AppText.bodyStrong.copyWith(color: palette.text),
        ),
        const SizedBox(height: 6),
        Text(
          'They are uncategorised. Sort them into categories and add their '
          'options from the Menu tabs.',
          textAlign: TextAlign.center,
          style: AppText.label.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 18),
        AppButton(
          label: 'Done',
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 14),
          onPressed: widget.onDismiss,
        ),
      ],
    );
  }

  /// What an extraction might plausibly return, including the mistakes.
  ///
  /// One row is deliberately wrong — a price read as 8900 instead of 89.00 —
  /// because a mock where everything is correct makes the review step look
  /// like a formality, and it is the whole feature.
  List<_DraftItem> _mockDraft() => [
    _DraftItem('Beef Burger', '65.00'),
    _DraftItem('Zinger Burger', '59.00'),
    _DraftItem('Chicken Wrap', '52.50'),
    _DraftItem('Quarter Chicken & Chips', '8900', suspicious: true),
    _DraftItem('Half Chicken', '129.00'),
    _DraftItem('Chips (small)', '25.00'),
    _DraftItem('Chips (large)', '39.00'),
    _DraftItem('Coke 440ml', '18.00'),
  ];
}

class _DraftItem {
  _DraftItem(String name, String price, {this.suspicious = false})
    : name = TextEditingController(text: name),
      price = TextEditingController(text: price);

  final TextEditingController name;
  final TextEditingController price;

  /// Flagged for a second look rather than dropped: the reader is not sure
  /// enough to be trusted either way, and silently discarding an item is worse
  /// than showing a wrong one somebody can correct.
  final bool suspicious;

  bool keep = true;
}

class _DraftRow extends StatelessWidget {
  const _DraftRow({required this.item, required this.onChanged});

  final _DraftItem item;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Checkbox(
            value: item.keep,
            activeColor: AppColors.primary,
            onChanged: (v) {
              item.keep = v ?? false;
              onChanged();
            },
          ),
          Expanded(
            flex: 3,
            child: AppInput(controller: item.name, fill: palette.bg),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: AppInput(
              controller: item.price,
              fill: item.suspicious
                  ? AppColors.error.withValues(alpha: 0.15)
                  : palette.bg,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Source extends StatelessWidget {
  const _Source({
    required this.icon,
    required this.label,
    required this.detail,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.bg,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            children: [
              Icon(icon, color: AppColors.primary, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    Text(
                      detail,
                      style: AppText.micro.copyWith(color: palette.text2),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Answer extends StatelessWidget {
  const _Answer({
    required this.label,
    required this.detail,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.bg,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: selected ? AppColors.primary : Colors.transparent,
              width: 2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
              Text(detail, style: AppText.micro.copyWith(color: palette.text2)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Says plainly that this is not connected to anything.
class _Banner extends StatelessWidget {
  const _Banner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.secondary,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.science_outlined, size: 18, color: palette.text),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: AppText.micro.copyWith(color: palette.text),
            ),
          ),
        ],
      ),
    );
  }
}
