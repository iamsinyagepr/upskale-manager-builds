import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/confirm.dart';
import '../../widgets/states.dart';

/// A store's named-place delivery fees — the flat side of delivery pricing,
/// for a shop that would rather say "Sandton is R35" than trust a distance
/// formula. No calculation: the fee is exactly what is written here.
class DeliveryPresetsPanel extends ConsumerStatefulWidget {
  const DeliveryPresetsPanel({
    super.key,
    required this.storeId,
    required this.currency,
  });

  final String storeId;
  final String currency;

  @override
  ConsumerState<DeliveryPresetsPanel> createState() =>
      _DeliveryPresetsPanelState();
}

class _DeliveryPresetsPanelState extends ConsumerState<DeliveryPresetsPanel> {
  List<StoreDeliveryPreset>? _presets;
  String? _error;
  bool _busy = false;

  StoreDeliveryPreset? _editing;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await ref
          .read(backendProvider)
          .deliveryPresets(widget.storeId);
      if (mounted) setState(() => _presets = list);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.displayMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final presets = _presets;

    if (presets == null && _error == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Loading(size: 26),
      );
    }

    // Same reasoning as TerminalPanel's own modal: a place editor floating
    // over the list rather than swapped in where it stood, inside a tab
    // that already has its own back button and save bar.
    if (_adding || _editing != null) {
      return Stack(
        children: [
          _list(context, palette, presets),
          AppModal(
            open: true,
            onDismiss: () => setState(() {
              _adding = false;
              _editing = null;
            }),
            child: _PresetForm(
              key: ValueKey(_editing?.id ?? 'new'),
              existing: _editing,
              currency: widget.currency,
              busy: _busy,
              onCancel: () => setState(() {
                _adding = false;
                _editing = null;
              }),
              onSave: _save,
            ),
          ),
        ],
      );
    }

    return _list(context, palette, presets);
  }

  Widget _list(
    BuildContext context,
    AppPalette palette,
    List<StoreDeliveryPreset>? presets,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null)
          Text(_error!, style: AppText.label.copyWith(color: AppColors.error))
        else if (presets!.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'No places yet. Add one for every area this shop delivers to '
              'at a fixed price.',
              style: AppText.label.copyWith(color: palette.text2),
            ),
          )
        else
          for (final p in presets)
            _PresetRow(
              preset: p,
              currency: widget.currency,
              busy: _busy,
              onEdit: () => setState(() => _editing = p),
              onDelete: () => _delete(p),
            ),

        const SizedBox(height: 12),
        AppButton(
          label: 'Add a place',
          icon: Icons.add,
          color: AppColors.secondary,
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 13),
          onPressed: _busy ? null : () => setState(() => _adding = true),
        ),
      ],
    );
  }

  Future<void> _save(Map<String, dynamic> body) async {
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final backend = ref.read(backendProvider);
      if (_editing != null) {
        await backend.updateDeliveryPreset(_editing!.id, body);
      } else {
        await backend.createDeliveryPreset(widget.storeId, body);
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _adding = false;
        _editing = null;
      });
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.isValidation
            ? e.fields.entries.map((f) => '${f.key} ${f.value}').join(', ')
            : e.displayMessage;
      });
    }
  }

  Future<void> _delete(StoreDeliveryPreset p) async {
    final go = await confirmAction(
      context,
      title: 'Remove ${p.placeName}?',
      detail: 'The till stops offering this place as a delivery fee.',
      confirmLabel: 'Remove',
    );
    if (!go) return;

    setState(() => _busy = true);
    try {
      await ref.read(backendProvider).deleteDeliveryPreset(p.id);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.displayMessage);
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }
}

class _PresetRow extends StatelessWidget {
  const _PresetRow({
    required this.preset,
    required this.currency,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
  });

  final StoreDeliveryPreset preset;
  final String currency;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                preset.placeName,
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
            ),
            Text(
              formatMoney(preset.feeCents, currency),
              style: AppText.bodyStrong.copyWith(color: palette.text),
            ),
            IconButton(
              tooltip: 'Edit',
              onPressed: busy ? null : onEdit,
              icon: Icon(Icons.tune, size: 20, color: palette.text2),
            ),
            IconButton(
              tooltip: 'Remove',
              onPressed: busy ? null : onDelete,
              icon: const Icon(Icons.close, size: 18, color: AppColors.error),
            ),
          ],
        ),
      ),
    );
  }
}

class _PresetForm extends StatefulWidget {
  const _PresetForm({
    super.key,
    required this.existing,
    required this.currency,
    required this.busy,
    required this.onCancel,
    required this.onSave,
  });

  final StoreDeliveryPreset? existing;
  final String currency;
  final bool busy;
  final VoidCallback onCancel;
  final Future<void> Function(Map<String, dynamic> body) onSave;

  @override
  State<_PresetForm> createState() => _PresetFormState();
}

class _PresetFormState extends State<_PresetForm> {
  late final TextEditingController _name;
  late final TextEditingController _fee;

  @override
  void initState() {
    super.initState();
    final p = widget.existing;
    _name = TextEditingController(text: p?.placeName ?? '');
    _fee = TextEditingController(
      text: p == null ? '' : (p.feeCents / 100).toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _fee.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final p = widget.existing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Place', style: AppText.label.copyWith(color: palette.text2)),
        const SizedBox(height: 5),
        AppInput(
          controller: _name,
          placeholder: 'Sandton',
          fill: palette.bg2,
          autofocus: true,
        ),
        const SizedBox(height: 12),
        Text(
          'Delivery fee (${widget.currency})',
          style: AppText.label.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 5),
        AppInput(
          controller: _fee,
          placeholder: '0.00',
          fill: palette.bg2,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: 'Cancel',
                color: AppColors.secondary,
                onPressed: widget.onCancel,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: AppButton(
                label: p == null ? 'Add' : 'Save',
                loading: widget.busy,
                padding: const EdgeInsets.symmetric(vertical: 13),
                onPressed: () => widget.onSave({
                  'place_name': _name.text.trim(),
                  'fee_cents': parseAmountToCents(_fee.text),
                }),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
