import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../stock/stock_controller.dart';

/// Edit one item, or add one.
///
/// The money here is the part worth getting right. **The price a merchant sets
/// is `price_cents` — what they charge.** `display_price_cents` is that plus
/// the platform's markup, and it is what a customer ordering through the app
/// pays. Showing the second as "your price" would overstate what the shop earns
/// on every item on the menu, so this shows both and says which is which.
class ProductEditor extends ConsumerStatefulWidget {
  const ProductEditor({
    super.key,
    required this.product,
    required this.menu,
    required this.categoryId,
    required this.onDismiss,
    required this.onSave,
    this.onDelete,
    this.onEditOptions,
  });

  /// Null when adding.
  final Product? product;

  final Menu menu;

  /// Which category a new item lands in.
  final String? categoryId;

  final VoidCallback onDismiss;
  final Future<void> Function(Map<String, dynamic> body) onSave;
  final Future<void> Function()? onDelete;

  /// Opens the option-group editor. Null while adding — a group attaches to a
  /// product id, and there isn't one yet.
  final VoidCallback? onEditOptions;

  @override
  ConsumerState<ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends ConsumerState<ProductEditor> {
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _price;
  late bool _available;
  late bool _online;

  bool _saving = false;
  bool _confirmingDelete = false;
  String? _error;

  bool get _isNew => widget.product == null;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _name = TextEditingController(text: p?.name ?? '');
    _description = TextEditingController(text: p?.description ?? '');
    // Shown as an amount because that is how somebody types a price; converted
    // back to cents by parseAmountToCents, which never goes through a double.
    _price = TextEditingController(
      text: p == null ? '' : (p.priceCents / 100).toStringAsFixed(2),
    );
    _available = p?.isAvailable ?? true;
    _online = p?.isAvailableOnline ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _price.dispose();
    super.dispose();
  }

  /// What a customer would pay at the price currently typed.
  int get _typedPriceCents => parseAmountToCents(_price.text);

  int get _typedDisplayCents {
    final p = widget.product;
    if (p != null && p.noMarkup) return _typedPriceCents;
    final rate = widget.menu.store.markupRate;
    return (_typedPriceCents * (1 + rate)).round();
  }

  /// Saves the two things a location owns on a franchise item.
  ///
  /// Goes through the same onSave the full form uses, but sends ONLY these two
  /// fields. Sending a name the shop never edited would be rejected by the
  /// server as an attempt to change brand-owned content - correctly, and
  /// confusingly, since nobody typed one.
  Future<bool> _saveAdjustment(int priceCents, bool available) async {
    try {
      await widget.onSave({
        'price_cents': priceCents,
        'is_available': available,
      });
      return true;
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.displayMessage)));
      }
      return false;
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give the item a name.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      if (_isNew) {
        await widget.onSave({
          'name': name,
          'price_cents': _typedPriceCents,
          if (_description.text.trim().isNotEmpty)
            'description': _description.text.trim(),
          if (widget.categoryId != null) 'category_id': widget.categoryId,
          'is_available': _available,
          'is_available_online': _online,
        });
        return;
      }

      // **Only what changed.** An absent key leaves the column alone; a null
      // clears it. Sending the whole object would clobber another till's edit,
      // and an unknown key is refused 422 rather than ignored.
      final p = widget.product!;
      final changes = <String, dynamic>{};
      if (name != p.name) changes['name'] = name;

      final description = _description.text.trim();
      if (description != (p.description ?? '')) {
        // Null clears it — an empty string would store an empty description,
        // which is a different thing from having none.
        changes['description'] = description.isEmpty ? null : description;
      }

      if (_typedPriceCents != p.priceCents) {
        changes['price_cents'] = _typedPriceCents;
      }
      if (_available != p.isAvailable) changes['is_available'] = _available;
      if (_online != p.isAvailableOnline) {
        changes['is_available_online'] = _online;
      }

      await widget.onSave(changes);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.isValidation
              ? e.fields.entries.map((f) => '${f.key} ${f.value}').join(', ')
              : e.displayMessage;
        });
      }
    }
  }

  Future<void> _delete() async {
    setState(() => _saving = true);
    try {
      await widget.onDelete!();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _confirmingDelete = false;
          _error = e.displayMessage;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final currency = widget.menu.store.currency;
    final p = widget.product;

    // **A franchise item is not this shop's to rewrite.**
    //
    // Its name, description, picture and options are shared by every location
    // selling it and are edited once, on the brand. What this shop owns is the
    // price and whether the thing is on today - so that is all this screen
    // offers for one. The server enforces the same rule, because a screen that
    // does not offer something is not a rule, it is a hope.
    //
    // An item the shop added itself has no brand behind it and stays fully
    // editable below.
    if (p != null && p.fromBrand) {
      return _FranchiseItemEditor(
        product: p,
        currency: currency,
        onDismiss: widget.onDismiss,
        onSave: _saveAdjustment,
      );
    }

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
              _isNew ? 'New item' : p!.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 20),

          _label(context, 'Name'),
          AppInput(
            controller: _name,
            placeholder: 'Chicken burger',
            fill: palette.bg,
          ),
          const SizedBox(height: 15),

          _label(context, 'Description'),
          AppInput(
            controller: _description,
            placeholder: 'Optional',
            fill: palette.bg,
            maxLines: 2,
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
          ),
          const SizedBox(height: 15),

          _label(context, 'Your price'),
          AppInput(
            controller: _price,
            placeholder: '0.00',
            fill: palette.bg,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),

          // The two numbers, side by side, with the difference named. This is
          // the screen where somebody decides what to charge, and the place a
          // platform fee is least welcome as a surprise.
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.bg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                _money(
                  context,
                  'You receive',
                  formatMoney(_typedPriceCents, currency),
                ),
                _money(
                  context,
                  'Customer pays in the app',
                  formatMoney(_typedDisplayCents, currency),
                ),
                _money(
                  context,
                  'At the till',
                  formatMoney(_typedPriceCents, currency),
                  detail: 'no platform fee on a counter sale',
                ),
              ],
            ),
          ),
          const SizedBox(height: 15),

          // **Two switches, two questions.**
          //
          // "Have we run out" is flipped twenty times a service and applies
          // everywhere. "Do we want strangers ordering this" is set once and
          // applies only to the customer app — a staff meal, a cash-only
          // special, something that does not travel. Collapsing them into one
          // control would mean a shop that takes an item off delivery also
          // takes it off its own till.
          _Toggle(
            label: _available ? 'Available' : 'Sold out',
            detail: _available
                ? 'On the till and, if listed, in the app.'
                : 'Hidden everywhere until it is back.',
            value: _available,
            onChanged: (v) => setState(() => _available = v),
          ),
          _Toggle(
            label: _online ? 'Listed in the app' : 'Counter only',
            detail: _online
                ? 'Customers can order it.'
                : 'Still sells at the till; customers never see it.',
            value: _online,
            // A sold-out item is off everywhere already, so the second switch
            // has nothing to say — greyed rather than hidden, so the setting it
            // holds is still visible.
            enabled: _available,
            onChanged: (v) => setState(() => _online = v),
          ),
          if (p != null) _Recipe(product: p),

          // Options are only offered on a saved item: attaching a group needs a
          // product id, and a new item does not have one until it is created.
          if (p != null && widget.onEditOptions != null) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: widget.onEditOptions,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: palette.bg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Options',
                            style: AppText.bodyStrong.copyWith(
                              color: palette.text,
                            ),
                          ),
                          Text(
                            p.addonGroups.isEmpty
                                ? 'No questions asked at checkout'
                                : p.addonGroups.map((g) => g.name).join(', '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.micro.copyWith(color: palette.text2),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, color: palette.text2),
                  ],
                ),
              ),
            ),
          ],

          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: AppText.label.copyWith(color: AppColors.error),
            ),
          ],

          const SizedBox(height: 20),
          if (_confirmingDelete)
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Keep it',
                    color: AppColors.secondary,
                    onPressed: () => setState(() => _confirmingDelete = false),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppButton(
                    label: 'Delete',
                    icon: Icons.delete_outline,
                    destructive: true,
                    loading: _saving,
                    onPressed: _delete,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ],
            )
          else ...[
            AppButton(
              label: _isNew ? 'Add item' : 'Save changes',
              loading: _saving,
              onPressed: _save,
              expand: true,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            if (widget.onDelete != null) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => setState(() => _confirmingDelete = true),
                child: Text(
                  'Delete this item',
                  style: AppText.label.copyWith(color: AppColors.error),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: AppText.label.copyWith(color: AppPalette.of(context).text2),
    ),
  );

  Widget _money(
    BuildContext context,
    String label,
    String value, {
    String? detail,
  }) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppText.label.copyWith(color: palette.text)),
                if (detail != null)
                  Text(
                    detail,
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
              ],
            ),
          ),
          Text(value, style: AppText.bodyStrong.copyWith(color: palette.text)),
        ],
      ),
    );
  }
}

/// One labelled switch, with the consequence spelled out under it.
class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.label,
    required this.detail,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final String label;
  final String detail;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: AppText.bodyStrong.copyWith(
                    color: enabled ? palette.text : palette.text2,
                  ),
                ),
                Text(
                  detail,
                  style: AppText.micro.copyWith(color: palette.text2),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            activeThumbColor: AppColors.primary,
            onChanged: enabled ? onChanged : null,
          ),
        ],
      ),
    );
  }
}

/// What this item consumes, and what that leaves in the back.
///
/// Read-only here. Linking happens on the Stock tab, from the ingredient's
/// side, because one ingredient is used by a dozen items and doing it the other
/// way round means opening a dozen items to record one delivery of chicken.
/// What this needs to answer is narrower: can we still make this.
class _Recipe extends ConsumerWidget {
  const _Recipe({required this.product});

  final Product product;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final recipe = ref.watch(productRecipeProvider(product.id));

    return recipe.maybeWhen(
      orElse: () => const SizedBox.shrink(),
      data: (items) {
        if (items.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.bg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Uses',
                  style: AppText.label.copyWith(color: palette.text2),
                ),
                const SizedBox(height: 4),
                Text(
                  items.map((i) => i.label).join(' · '),
                  style: AppText.micro.copyWith(color: palette.text),
                ),
                const SizedBox(height: 4),
                Text(
                  'Selling one takes this off the count. Edit it on the Stock '
                  'tab.',
                  style: AppText.micro.copyWith(color: palette.text2),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// What a location may change about an item its franchise owns.
///
/// **Price expressed as an adjustment, not a second price.** "R48, and the
/// brand says R45" is two numbers somebody has to subtract; "R3 dearer than the
/// brand" is the fact they were actually looking for. The field below edits the
/// shop's own price directly - people think in what they charge, not in deltas -
/// but the line under it always says how far that sits from the brand, and a
/// button puts it back.
class _FranchiseItemEditor extends StatefulWidget {
  const _FranchiseItemEditor({
    required this.product,
    required this.currency,
    required this.onDismiss,
    required this.onSave,
  });

  final Product product;
  final String currency;
  final VoidCallback onDismiss;
  final Future<bool> Function(int priceCents, bool available) onSave;

  @override
  State<_FranchiseItemEditor> createState() => _FranchiseItemEditorState();
}

class _FranchiseItemEditorState extends State<_FranchiseItemEditor> {
  late final _price = TextEditingController(
    text: (widget.product.priceCents / 100).toStringAsFixed(2),
  );
  late bool _available = widget.product.isAvailable;
  bool _saving = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    // The difference line has to move as they type, or the only way to see the
    // effect of a change is to save it.
    _price.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  int? get _entered {
    final major = double.tryParse(_price.text.trim().replaceAll(',', '.'));
    if (major == null || major < 0) return null;
    return (major * 100).round();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final product = widget.product;
    final brandPrice = product.brandPriceCents;
    final entered = _entered;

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
              product.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'This comes from a franchise menu. Its name, description and '
            'options are set on the brand and shared by every shop selling it. '
            'Here you set your price and whether it is available.',
            style: AppText.micro.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 20),

          Text(
            'Your price',
            style: AppText.label.copyWith(color: palette.text),
          ),
          const SizedBox(height: 6),
          AppInput(
            controller: _price,
            placeholder: 'Price in ${widget.currency}',
            fill: palette.bg,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
          const SizedBox(height: 6),
          Text(
            _difference(brandPrice, entered),
            style: AppText.micro.copyWith(color: palette.text2),
          ),

          if (brandPrice != null &&
              entered != null &&
              entered != brandPrice) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () =>
                    _price.text = (brandPrice / 100).toStringAsFixed(2),
                child: Text(
                  'Use the brand price '
                  '(${formatMoney(brandPrice, widget.currency)})',
                ),
              ),
            ),
          ],

          const SizedBox(height: 10),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _available,
            onChanged: (v) => setState(() => _available = v),
            title: Text(
              'Available',
              style: AppText.label.copyWith(color: palette.text),
            ),
            subtitle: Text(
              _available
                  ? 'Customers can order it.'
                  : 'Hidden from the menu until you switch it back.',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          ),

          if (_problem != null) ...[
            const SizedBox(height: 8),
            Text(
              _problem!,
              style: AppText.micro.copyWith(color: AppColors.error),
            ),
          ],

          const SizedBox(height: 18),
          AppButton(
            label: 'Save',
            loading: _saving,
            expand: true,
            padding: const EdgeInsets.symmetric(vertical: 14),
            onPressed: _submit,
          ),
        ],
      ),
    );
  }

  /// The line under the price field: how far this shop sits from the brand.
  String _difference(int? brandPrice, int? entered) {
    if (brandPrice == null) {
      // Linked but with no brand price recorded - only possible on a row
      // written before the brand push, and it self-heals on the next apply.
      return 'No franchise price recorded for this item yet.';
    }
    if (entered == null) return 'Enter a price, like 45.00';

    final delta = entered - brandPrice;
    final brand = formatMoney(brandPrice, widget.currency);
    if (delta == 0) return 'The same as the franchise price of $brand.';

    final amount = formatMoney(delta.abs(), widget.currency);
    return delta > 0
        ? '$amount more than the franchise price of $brand.'
        : '$amount less than the franchise price of $brand.';
  }

  Future<void> _submit() async {
    final entered = _entered;
    if (entered == null) {
      setState(() => _problem = 'Enter a price, like 45.00');
      return;
    }

    setState(() {
      _saving = true;
      _problem = null;
    });

    final ok = await widget.onSave(entered, _available);
    if (!mounted) return;
    if (ok) {
      widget.onDismiss();
      return;
    }
    setState(() => _saving = false);
  }
}
