import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/brand.dart';
import '../../models/stock.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/confirm.dart';
import '../../widgets/pane_fab.dart';
import '../../widgets/states.dart';

/// A brand's own stock template — the ingredient list a new location starts
/// with, not a shelf anybody counts.
///
/// **No count, no movements, no recipe here.** A brand does not trade — see
/// [BrandIngredient] — so this is the plain create/edit/delete list a store's
/// own stock pane would be with everything stripped out that only makes
/// sense once something is selling. What crosses into a location's own stock
/// is this definition, copied in — starting at zero — the moment the brand
/// is applied there. See migration 0033 in the backend.
class BrandStockScreen extends ConsumerStatefulWidget {
  const BrandStockScreen({super.key, required this.brand});

  final Brand brand;

  /// Opens this in a page of its own, the same way [CatalogueScreen.showBrand]
  /// opens a brand's menu.
  static Future<void> show(BuildContext context, Brand brand) =>
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text('${brand.name} · Stock')),
            body: SafeArea(child: BrandStockScreen(brand: brand)),
          ),
        ),
      );

  @override
  ConsumerState<BrandStockScreen> createState() => _BrandStockScreenState();
}

class _BrandStockScreenState extends ConsumerState<BrandStockScreen> {
  List<BrandIngredient>? _ingredients;
  Object? _error;
  BrandIngredient? _editing;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final items = await ref
          .read(backendProvider)
          .brandIngredients(widget.brand.id);
      if (!mounted) return;
      setState(() => _ingredients = items);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    }
  }

  Future<void> _delete(BrandIngredient ingredient) async {
    final ok = await confirmAction(
      context,
      title: 'Delete ${ingredient.name}?',
      detail:
          'Locations that already carry this brand keep their own copy — '
          'this only changes what a new one starts with.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;

    try {
      await ref
          .read(backendProvider)
          .deleteBrandIngredient(widget.brand.id, ingredient.id);
      await _load();
    } on ApiException catch (e) {
      _say(e.displayMessage);
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    if (_error != null) return ErrorState(error: _error!, onRetry: _load);

    final items = _ingredients;
    if (items == null) return const Loading();

    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'What every location starts with when it carries this '
                'brand. Each counts its own from there.',
                style: AppText.label.copyWith(color: palette.text2),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: items.isEmpty
                    ? const EmptyState(
                        title: 'Nothing here yet',
                        detail: 'Add what a location needs on hand.',
                      )
                    : ListView.separated(
                        padding: EdgeInsets.only(
                          bottom: PaneFab.scrollInset(context),
                        ),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, i) => _Row(
                          ingredient: items[i],
                          onEdit: () => setState(() {
                            _adding = false;
                            _editing = items[i];
                          }),
                          onDelete: () => _delete(items[i]),
                        ),
                      ),
              ),
            ],
          ),
        ),
        PaneFab(
          label: 'New ingredient',
          icon: Icons.add,
          onPressed: () => setState(() {
            _editing = null;
            _adding = true;
          }),
        ),
        if (_adding || _editing != null)
          _IngredientEditor(
            ingredient: _editing,
            onDismiss: () => setState(() {
              _adding = false;
              _editing = null;
            }),
            onSave: (body) async {
              try {
                final editing = _editing;
                if (editing != null) {
                  await ref
                      .read(backendProvider)
                      .updateBrandIngredient(widget.brand.id, editing.id, body);
                } else {
                  await ref
                      .read(backendProvider)
                      .createBrandIngredient(widget.brand.id, body);
                }
                if (!mounted) return true;
                setState(() {
                  _adding = false;
                  _editing = null;
                });
                await _load();
                return true;
              } on ApiException catch (e) {
                _say(e.displayMessage);
                return false;
              }
            },
          ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.ingredient,
    required this.onEdit,
    required this.onDelete,
  });

  final BrandIngredient ingredient;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final threshold = ingredient.lowStockThreshold;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ingredient.name,
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    ingredient.unit,
                    if (threshold != null)
                      'reorder at ${threshold.labelled(ingredient.unit)}',
                    if (!ingredient.isTracked) 'not tracked',
                  ].join(' · '),
                  style: AppText.micro.copyWith(color: palette.text2),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Edit',
            onPressed: onEdit,
            icon: Icon(Icons.edit_outlined, color: palette.text2),
          ),
          IconButton(
            tooltip: 'Delete',
            onPressed: onDelete,
            icon: const Icon(Icons.delete_outline, color: AppColors.error),
          ),
        ],
      ),
    );
  }
}

/// Add or edit one ingredient's own fields — name, unit, reorder point,
/// whether a sale should deduct it. The same form either way, the way the
/// web dashboard's does.
class _IngredientEditor extends StatefulWidget {
  const _IngredientEditor({
    required this.ingredient,
    required this.onDismiss,
    required this.onSave,
  });

  /// Null means create.
  final BrandIngredient? ingredient;
  final VoidCallback onDismiss;
  final Future<bool> Function(Map<String, dynamic> body) onSave;

  @override
  State<_IngredientEditor> createState() => _IngredientEditorState();
}

class _IngredientEditorState extends State<_IngredientEditor> {
  late final _name = TextEditingController(text: widget.ingredient?.name);
  late final _unit = TextEditingController(
    text: widget.ingredient?.unit ?? 'each',
  );
  late final _low = TextEditingController(
    text: widget.ingredient?.lowStockThreshold?.display,
  );
  late bool _tracked = widget.ingredient?.isTracked ?? true;
  bool _saving = false;

  static const _units = ['each', 'kg', 'g', 'l', 'ml', 'box'];

  bool get _editing => widget.ingredient != null;

  @override
  void dispose() {
    _name.dispose();
    _unit.dispose();
    _low.dispose();
    super.dispose();
  }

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
              _editing ? 'Edit ${widget.ingredient!.name}' : 'New ingredient',
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 15),
          AppInput(
            controller: _name,
            placeholder: 'Chicken breast',
            fill: palette.bg,
            autofocus: true,
          ),
          const SizedBox(height: 12),
          Text(
            'Counted in',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final u in _units)
                InkWell(
                  onTap: () => setState(() => _unit.text = u),
                  borderRadius: BorderRadius.circular(100),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: _unit.text == u ? AppColors.primary : palette.bg,
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Text(
                      u,
                      style: AppText.micro.copyWith(
                        color: _unit.text == u
                            ? AppColors.inkOn(AppColors.primary)
                            : palette.text2,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          AppInput(
            controller: _low,
            placeholder: 'Warn a location below this (optional)',
            fill: palette.bg,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Deduct on sale',
                      style: AppText.body.copyWith(color: palette.text),
                    ),
                    Text(
                      _tracked
                          ? 'A location counts this against every sale.'
                          : 'Recorded in recipes, never counted. For salt, '
                                'napkins, the things nobody weighs.',
                      style: AppText.micro.copyWith(color: palette.text2),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _tracked,
                activeThumbColor: AppColors.primary,
                onChanged: (v) => setState(() => _tracked = v),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'A location gets this at zero the moment it opens carrying this '
            'brand, and counts it on its own from there.',
            style: AppText.micro.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 15),
          AppButton(
            label: _editing ? 'Save' : 'Add',
            loading: _saving,
            expand: true,
            padding: const EdgeInsets.symmetric(vertical: 14),
            onPressed: () async {
              final name = _name.text.trim();
              if (name.isEmpty) return;
              setState(() => _saving = true);
              final ok = await widget.onSave({
                'name': name,
                'unit': _unit.text.trim().isEmpty ? 'each' : _unit.text.trim(),
                'low_stock_threshold': _low.text.trim().isEmpty
                    ? null
                    : _low.text.trim(),
                'is_tracked': _tracked,
              });
              if (!ok && mounted) setState(() => _saving = false);
            },
          ),
        ],
      ),
    );
  }
}
