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
import 'catalogue_controller.dart';
import 'menu_source.dart';

/// The options a product asks about — "Choose your size", "Add extras".
///
/// **A group belongs to the store, not to the product.** That is the whole
/// reason this screen is shaped as a library with tick boxes rather than as a
/// list nested inside the item editor: "Choose your size" is written once and
/// attached to nine burgers, so editing it here changes all nine. An editor
/// that let you type the sizes again on each burger would produce nine groups
/// with the same name and nine places to fix a price.
///
/// Two panes, one at a time: the store's groups with a tick against the ones
/// this item asks, and one group opened for editing. They are panes rather than
/// stacked modals because a modal over a modal over the catalogue is three
/// scrims deep and nobody can tell which dismiss button belongs to what.
class OptionsEditor extends ConsumerStatefulWidget {
  const OptionsEditor({
    super.key,
    required this.source,
    required this.product,
    required this.currency,
    required this.onDismiss,
    this.openGroupId,
  });

  /// The menu these groups belong to - a shop's own or a franchise's.
  final MenuSource source;

  /// The item whose questions are being chosen. Null edits the library alone —
  /// reachable when a group needs fixing but no particular item is open.
  final Product? product;

  final String currency;
  final VoidCallback onDismiss;

  /// Opens straight into one group rather than the library.
  ///
  /// For the Options tab, which already shows the library — arriving at a
  /// second copy of the list you just tapped a row in is a step backwards.
  final String? openGroupId;

  @override
  ConsumerState<OptionsEditor> createState() => _OptionsEditorState();
}

class _OptionsEditorState extends ConsumerState<OptionsEditor> {
  /// The library, loaded once and kept in step with each write's return value.
  List<AddonGroup>? _groups;

  /// Which groups this product asks, in order. Order matters: it is the order
  /// the questions are put to the customer.
  late List<String> _attached;

  /// The group being edited, resolved with its options.
  ///
  /// **The library list carries no options.** `GET /stores/{id}/addon-groups`
  /// is a page of group rows; only `GET /addon-groups/{id}` joins the options
  /// on. Rendering the pane from the list row would show every group as empty,
  /// so opening one costs a request — which is still far cheaper than resolving
  /// every group in the store to draw a list nobody has opened yet.
  AddonGroup? _openGroup;
  String? _openGroupId;

  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _attached = [for (final g in widget.product?.addonGroups ?? const []) g.id];
    _load();
    final open = widget.openGroupId;
    if (open != null) _openGroupById(open);
  }

  CatalogueController get _controller =>
      ref.read(catalogueControllerProvider(widget.source).notifier);

  Future<void> _load() async {
    try {
      final groups = await _controller.addonGroups();
      if (mounted) setState(() => _groups = groups);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.displayMessage);
    }
  }

  /// Runs a write, showing its failure rather than throwing it into the void.
  Future<T?> _run<T>(Future<T> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await action();
      if (mounted) setState(() => _busy = false);
      return result;
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.isValidation
              ? e.fields.entries.map((f) => '${f.key} ${f.value}').join(', ')
              : e.displayMessage;
        });
      }
      return null;
    }
  }

  /// Opens a group, or re-reads the open one after a write.
  Future<void> _openGroupById(String groupId) async {
    setState(() {
      _openGroupId = groupId;
      _busy = true;
    });
    final group = await _run(() => _controller.addonGroup(groupId));
    if (!mounted) return;
    setState(() => _openGroup = group);
  }

  @override
  Widget build(BuildContext context) {
    final open = _openGroup;
    return AppModal(
      open: true,
      onDismiss: widget.onDismiss,
      child: _openGroupId == null
          ? _library(context)
          : open == null
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            )
          : _groupPane(context, open),
    );
  }

  // --- The library --------------------------------------------------------

  Widget _library(BuildContext context) {
    final palette = AppPalette.of(context);
    final groups = _groups;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        BackButton2(
          onPressed: widget.onDismiss,
          child: Text(
            'Options',
            style: AppText.title.copyWith(color: palette.text),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          widget.product == null
              ? 'Groups this store can ask about.'
              : 'Tick what ${widget.product!.name} asks. A group is shared — '
                    'editing it changes every item that uses it.',
          style: AppText.label.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 15),

        if (groups == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 30),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (groups.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'No option groups yet.',
              textAlign: TextAlign.center,
              style: AppText.label.copyWith(color: palette.text2),
            ),
          )
        else
          for (final group in groups) _libraryRow(context, group),

        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: AppText.label.copyWith(color: AppColors.error)),
        ],

        const SizedBox(height: 15),
        AppButton(
          label: 'New group',
          icon: Icons.add,
          color: AppColors.secondary,
          onPressed: _busy ? null : _newGroup,
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 14),
        ),
        if (widget.product != null) ...[
          const SizedBox(height: 8),
          AppButton(
            label: 'Save',
            loading: _busy,
            onPressed: _saveAttachments,
            expand: true,
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
        ],
      ],
    );
  }

  Widget _libraryRow(BuildContext context, AddonGroup group) {
    final palette = AppPalette.of(context);
    final ticked = _attached.contains(group.id);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        decoration: BoxDecoration(
          color: palette.bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            if (widget.product != null)
              Checkbox(
                value: ticked,
                activeColor: AppColors.primary,
                onChanged: _busy
                    ? null
                    // Appended rather than inserted, so ticking three groups
                    // asks them in the order they were ticked.
                    : (v) => setState(
                        () => v == true
                            ? _attached.add(group.id)
                            : _attached.remove(group.id),
                      ),
              )
            else
              const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.name,
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    Text(
                      _rule(group),
                      style: AppText.micro.copyWith(color: palette.text2),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Edit this group',
              onPressed: _busy ? null : () => _openGroupById(group.id),
              icon: Icon(Icons.tune, size: 20, color: palette.text2),
            ),
          ],
        ),
      ),
    );
  }

  /// The rule in words. The control type follows from it — one choice is a
  /// radio, several is a set of tick boxes — which is why there is no separate
  /// "type" field to show.
  String _rule(AddonGroup group) {
    if (group.minSelect == 0 && group.maxSelect == 1) {
      return 'Pick one, or none';
    }
    if (group.isExclusiveRequired) return 'Pick one, required';
    if (group.minSelect == 0) return 'Up to ${group.maxSelect}';
    return '${group.minSelect}–${group.maxSelect}, required';
  }

  Future<void> _saveAttachments() async {
    final product = widget.product;
    if (product == null) return;
    final ok = await _run(() async {
      await _controller.setProductAddonGroups(product.id, _attached);
      return true;
    });
    if (ok == true && mounted) widget.onDismiss();
  }

  Future<void> _newGroup() async {
    final name = await _ask(context, 'Group name', 'Choose your size');
    if (name == null || name.trim().isEmpty) return;
    final group = await _run(
      () => _controller.createAddonGroup({
        'name': name.trim(),
        // Optional and single-choice: the mildest rule there is, so a group
        // created by accident cannot block a cart before anyone has set it up.
        'min_select': 0,
        'max_select': 1,
        'is_active': true,
      }),
    );
    if (group == null || !mounted) return;
    setState(() => _groups = [...?_groups, group]);
    await _openGroupById(group.id);
  }

  // --- One group ----------------------------------------------------------

  Widget _groupPane(BuildContext context, AddonGroup group) {
    final palette = AppPalette.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        BackButton2(
          onPressed: widget.openGroupId != null
              ? widget.onDismiss
              : () => setState(() {
                  _openGroupId = null;
                  _openGroup = null;
                }),
          child: Text(
            group.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.title.copyWith(color: palette.text),
          ),
        ),
        const SizedBox(height: 15),

        Row(
          children: [
            Expanded(
              child: Text(
                'Required',
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
            ),
            Switch(
              value: group.minSelect > 0,
              activeThumbColor: AppColors.primary,
              // `is_required` is server-computed from min_select — writing the
              // flag directly would set a field the server recalculates and
              // overwrites, so the switch moves the number it is derived from.
              onChanged: _busy
                  ? null
                  : (v) => _patchGroup(group, {'min_select': v ? 1 : 0}),
            ),
          ],
        ),
        Text(
          group.minSelect > 0
              ? 'The customer cannot add the item without answering.'
              : 'The customer can skip this.',
          style: AppText.micro.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 12),

        Row(
          children: [
            Expanded(
              child: Text(
                'Choices allowed',
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
            ),
            _Stepper(
              value: group.maxSelect,
              min: 1,
              max: group.options.isEmpty ? 1 : group.options.length,
              enabled: !_busy,
              onChanged: (v) => _patchGroup(group, {'max_select': v}),
            ),
          ],
        ),
        const SizedBox(height: 15),

        Text('Options', style: AppText.label.copyWith(color: palette.text2)),
        const SizedBox(height: 6),
        if (group.options.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Nothing to choose from yet.',
              style: AppText.label.copyWith(color: palette.text2),
            ),
          )
        else
          for (final option in group.options) _optionRow(context, option),

        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: AppText.label.copyWith(color: AppColors.error)),
        ],

        const SizedBox(height: 12),
        AppButton(
          label: 'Add an option',
          icon: Icons.add,
          color: AppColors.secondary,
          onPressed: _busy ? null : () => _newOption(group),
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 14),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy ? null : () => _deleteGroup(group),
          child: Text(
            'Delete this group',
            style: AppText.label.copyWith(color: AppColors.error),
          ),
        ),
      ],
    );
  }

  Widget _optionRow(BuildContext context, Addon option) {
    final palette = AppPalette.of(context);
    final delta = option.priceDeltaCents;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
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
                    option.name,
                    style: AppText.body.copyWith(
                      color: palette.text,
                      // Unavailable is struck through, not hidden: a cook needs
                      // to see that "Large" exists and is off today.
                      decoration: option.isAvailable
                          ? null
                          : TextDecoration.lineThrough,
                    ),
                  ),
                  Text(
                    [
                      // A delta may be negative — "No pepper, −R5" is a real
                      // record — so the sign is printed, not assumed.
                      if (delta == 0)
                        'No extra charge'
                      else
                        '${delta > 0 ? '+' : '−'}'
                            '${formatMoney(delta.abs(), widget.currency)}',
                      if (option.isDefault) 'preselected',
                    ].join(' · '),
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: option.isAvailable ? 'Mark sold out' : 'Mark available',
              onPressed: _busy
                  ? null
                  : () async {
                      await _run(
                        () => _controller.updateAddon(option.id, {
                          'is_available': !option.isAvailable,
                        }),
                      );
                      await _openGroupById(option.addonGroupId);
                    },
              icon: Icon(
                option.isAvailable
                    ? Icons.check_circle_outline
                    : Icons.remove_circle_outline,
                size: 20,
                color: option.isAvailable ? AppColors.primary : palette.text2,
              ),
            ),
            IconButton(
              tooltip: 'Remove',
              onPressed: _busy
                  ? null
                  : () async {
                      await _run(() => _controller.deleteAddon(option.id));
                      await _openGroupById(option.addonGroupId);
                    },
              icon: const Icon(Icons.close, size: 18, color: AppColors.error),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _patchGroup(
    AddonGroup group,
    Map<String, dynamic> changes,
  ) async {
    await _run(() => _controller.updateAddonGroup(group.id, changes));
    await _openGroupById(group.id);
    await _load();
  }

  Future<void> _newOption(AddonGroup group) async {
    final result = await showDialog<_OptionDraft>(
      context: context,
      builder: (_) => _OptionDialog(currency: widget.currency),
    );
    if (result == null) return;
    await _run(
      () => _controller.createAddon(group.id, {
        'name': result.name,
        'price_delta_cents': result.deltaCents,
        'is_default': false,
        'is_available': true,
        'max_quantity': 1,
        'sort_order': group.options.length,
      }),
    );
    await _openGroupById(group.id);
  }

  Future<void> _deleteGroup(AddonGroup group) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete "${group.name}"?'),
        content: const Text(
          'It is removed from every item that asks it. Orders already placed '
          'keep the answers they were given.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep it'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await _run(() => _controller.deleteAddonGroup(group.id));
    if (!mounted) return;
    setState(() {
      _openGroupId = null;
      _openGroup = null;
      _groups = [
        for (final g in _groups ?? const <AddonGroup>[])
          if (g.id != group.id) g,
      ];
      _attached.remove(group.id);
    });
  }

  Future<String?> _ask(BuildContext context, String title, String placeholder) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: AppInput(
          controller: controller,
          placeholder: placeholder,
          autofocus: true,
          onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }
}

/// A small −/n/+ control, for a number with a floor and a ceiling.
class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.onChanged,
  });

  final int value;
  final int min;
  final int max;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          onPressed: enabled && value > min ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove, size: 18),
          color: palette.text2,
        ),
        Text('$value', style: AppText.bodyStrong.copyWith(color: palette.text)),
        IconButton(
          onPressed: enabled && value < max ? () => onChanged(value + 1) : null,
          icon: const Icon(Icons.add, size: 18),
          color: palette.text2,
        ),
      ],
    );
  }
}

class _OptionDraft {
  const _OptionDraft(this.name, this.deltaCents);
  final String name;
  final int deltaCents;
}

/// Name and price difference, together, because one without the other is not
/// an option — and because the difference is signed.
class _OptionDialog extends StatefulWidget {
  const _OptionDialog({required this.currency});

  final String currency;

  @override
  State<_OptionDialog> createState() => _OptionDialogState();
}

class _OptionDialogState extends State<_OptionDialog> {
  final _name = TextEditingController();
  final _delta = TextEditingController();
  bool _cheaper = false;

  @override
  void dispose() {
    _name.dispose();
    _delta.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return AlertDialog(
      title: const Text('New option'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppInput(controller: _name, placeholder: 'Large', autofocus: true),
          const SizedBox(height: 10),
          AppInput(
            controller: _delta,
            placeholder: '0.00',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  _cheaper ? 'Takes money off' : 'Adds to the price',
                  style: AppText.micro.copyWith(color: palette.text2),
                ),
              ),
              Switch(
                value: _cheaper,
                activeThumbColor: AppColors.primary,
                onChanged: (v) => setState(() => _cheaper = v),
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) return;
            final cents = parseAmountToCents(_delta.text);
            Navigator.of(context)
                .pop(_OptionDraft(name, _cheaper ? -cents : cents));
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}
