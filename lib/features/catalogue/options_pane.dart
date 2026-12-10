import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/states.dart';
import 'catalogue_controller.dart';
import 'options_editor.dart';
import 'menu_source.dart';
import '../../widgets/pane_fab.dart';

/// The store's option groups, and which items ask them.
///
/// **A tab of its own, rather than a page buried inside one product.** The
/// relationship is many-to-many — one group is asked by nine burgers, one
/// burger asks four groups — and a screen that only lets you reach a group
/// through a product hides half of it. From here the link is made in the
/// direction that is usually easier: pick "Choose your size" once and tick the
/// nine items that ask it.
class OptionsPane extends ConsumerStatefulWidget {
  const OptionsPane({super.key, required this.source});

  /// The menu whose option groups these are - a shop's own or a franchise's.
  /// See MenuSource; this pane does not care which it has.
  final MenuSource source;

  @override
  ConsumerState<OptionsPane> createState() => OptionsPaneState();
}

/// Public so the catalogue screen can put "New group" on the tab row.
///
/// A tablet has room beside the tabs, and that is where the other panes' add
/// actions already sit - see catalogue_screen's trailing. Left inside the pane,
/// this one was a full-width button at the top of the list: a whole row above
/// the fold, misaligned with the identical action one tab over.
///
/// Reached through a GlobalKey rather than a callback passed down, because the
/// pane owns the sheet this opens and the state that drives it. Handing the
/// parent a callback would mean lifting both.
class OptionsPaneState extends ConsumerState<OptionsPane> {
  /// Starts the "new group" flow. The tab-row button calls this.
  void newGroup() => _newGroup();

  List<AddonGroup>? _groups;
  String? _editing;
  AddonGroup? _linking;
  String? _error;
  bool _busy = false;

  CatalogueController get _controller =>
      ref.read(catalogueControllerProvider(widget.source).notifier);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final groups = await _controller.addonGroups();
      if (mounted) setState(() => _groups = groups);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.displayMessage);
    }
  }

  /// Which products ask a group, read off the menu already in hand.
  ///
  /// No request: the menu payload resolves every product's groups, so the
  /// reverse index is a walk over data the catalogue screen has loaded anyway.
  Map<String, List<Product>> _askedBy(Menu menu) {
    final out = <String, List<Product>>{};
    for (final p in menu.allProducts) {
      for (final g in p.addonGroups) {
        (out[g.id] ??= []).add(p);
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final state = ref.watch(catalogueControllerProvider(widget.source));
    final menu = state.menu;
    final groups = _groups;

    if (groups == null && _error == null) return const Loading();

    final askedBy = menu == null ? <String, List<Product>>{} : _askedBy(menu);

    return Stack(
      children: [
        ListView(
          // 24 was the gap at the end of a list with nothing over it. A
          // floating action needs its own height on top of that.
          padding: EdgeInsets.only(bottom: 24 + PaneFab.scrollInset(context)),
          children: [
            if (_error != null)
              Text(
                _error!,
                style: AppText.label.copyWith(color: AppColors.error),
              )
            else if (groups!.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 30),
                child: Column(
                  children: [
                    Text(
                      'No option groups yet.',
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'A group is a question the customer answers — a size, a '
                      'sauce, extras. Write it once and tick the items that '
                      'ask it.',
                      textAlign: TextAlign.center,
                      style: AppText.label.copyWith(color: palette.text2),
                    ),
                  ],
                ),
              )
            else
              for (final g in groups)
                _GroupRow(
                  group: g,
                  askedBy: askedBy[g.id] ?? const [],
                  busy: _busy,
                  onEdit: () => setState(() => _editing = g.id),
                  onLink: () => setState(() => _linking = g),
                ),
          ],
        ),

        if (_editing != null)
          OptionsEditor(
            source: widget.source,
            product: null,
            currency: menu?.store.currency ?? 'ZAR',
            openGroupId: _editing,
            onDismiss: () {
              setState(() => _editing = null);
              _load();
            },
          ),

        if (_linking != null && menu != null)
          _LinkSheet(
            group: _linking!,
            menu: menu,
            asking: askedBy[_linking!.id] ?? const [],
            onDismiss: () => setState(() => _linking = null),
            onApply: _applyLinks,
          ),
        if (PaneFab.floats(context))
          PaneFab(
            label: 'New group',
            icon: Icons.add,
            onPressed: _busy ? null : _newGroup,
          ),
      ],
    );
  }

  Future<void> _newGroup() async {
    final name = await _askName(context);
    if (name == null || name.trim().isEmpty) return;

    setState(() => _busy = true);
    try {
      final group = await _controller.createAddonGroup({
        'name': name.trim(),
        // Optional and single-choice: the mildest rule there is, so a group
        // made by accident cannot block a cart before anyone sets it up.
        'min_select': 0,
        'max_select': 1,
        'is_active': true,
      });
      if (!mounted) return;
      setState(() {
        _busy = false;
        _groups = [...?_groups, group];
        _editing = group.id;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.displayMessage;
      });
    }
  }

  /// Applies a whole set of attach/detach decisions, one product at a time.
  ///
  /// `setProductAddonGroups` is a whole-list write per product — the order of
  /// the questions is part of the answer — so ticking five items is five calls.
  /// Made in sequence rather than in parallel so a failure stops there rather
  /// than leaving four of five products changed and no way to say which.
  Future<void> _applyLinks(
    AddonGroup group,
    Set<String> wanted,
    Menu menu,
  ) async {
    setState(() => _busy = true);

    try {
      for (final product in menu.allProducts) {
        final has = product.addonGroups.any((g) => g.id == group.id);
        final want = wanted.contains(product.id);
        if (has == want) continue;

        final ids = [
          for (final g in product.addonGroups)
            if (g.id != group.id) g.id,
          if (want) group.id,
        ];
        await _controller.setProductAddonGroups(product.id, ids);
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _linking = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.displayMessage;
      });
    }
  }

  Future<String?> _askName(BuildContext context) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Group name'),
        content: AppInput(
          controller: controller,
          placeholder: 'Choose your size',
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

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.group,
    required this.askedBy,
    required this.busy,
    required this.onEdit,
    required this.onLink,
  });

  final AddonGroup group;
  final List<Product> askedBy;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onLink;

  String get _rule {
    if (group.minSelect == 0 && group.maxSelect == 1) {
      return 'Pick one, or none';
    }
    if (group.isExclusiveRequired) return 'Pick one, required';
    if (group.minSelect == 0) return 'Up to ${group.maxSelect}';
    return '${group.minSelect}–${group.maxSelect}, required';
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.name,
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                  Text(
                    [
                      _rule,
                      // The count is the useful half: a group nothing asks is
                      // a question nobody will ever be shown.
                      if (askedBy.isEmpty)
                        'Not asked by anything'
                      else
                        '${askedBy.length} item'
                            '${askedBy.length == 1 ? '' : 's'}',
                    ].join(' · '),
                    style: AppText.micro.copyWith(
                      color: askedBy.isEmpty ? AppColors.error : palette.text2,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Which items ask this',
              onPressed: busy ? null : onLink,
              icon: const Icon(Icons.link, size: 20, color: AppColors.primary),
            ),
            IconButton(
              tooltip: 'Edit the options',
              onPressed: busy ? null : onEdit,
              icon: Icon(Icons.tune, size: 20, color: palette.text2),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tick the items that ask this group.
class _LinkSheet extends StatefulWidget {
  const _LinkSheet({
    required this.group,
    required this.menu,
    required this.asking,
    required this.onDismiss,
    required this.onApply,
  });

  final AddonGroup group;
  final Menu menu;
  final List<Product> asking;
  final VoidCallback onDismiss;
  final Future<void> Function(AddonGroup group, Set<String> wanted, Menu menu)
  onApply;

  @override
  State<_LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends State<_LinkSheet> {
  late Set<String> _wanted;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _wanted = {for (final p in widget.asking) p.id};
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final products = widget.menu.allProducts.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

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
              widget.group.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Which items ask this?',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final p in products)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _wanted.contains(p.id),
                    activeColor: AppColors.primary,
                    title: Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.label.copyWith(color: palette.text),
                    ),
                    onChanged: _saving
                        ? null
                        : (v) => setState(
                            () => v == true
                                ? _wanted.add(p.id)
                                : _wanted.remove(p.id),
                          ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          AppButton(
            label: 'Save',
            loading: _saving,
            expand: true,
            padding: const EdgeInsets.symmetric(vertical: 14),
            onPressed: () async {
              setState(() => _saving = true);
              await widget.onApply(widget.group, _wanted, widget.menu);
              if (mounted) setState(() => _saving = false);
            },
          ),
        ],
      ),
    );
  }
}
