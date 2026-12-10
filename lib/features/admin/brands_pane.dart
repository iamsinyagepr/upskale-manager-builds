import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/brand.dart';
import '../../models/catalogue.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/confirm.dart';
import '../../widgets/states.dart';
import 'admin_controller.dart';
import '../catalogue/catalogue_screen.dart';
import '../catalogue/menu_source.dart';
import '../stock/brand_stock_screen.dart';
import '../../widgets/pane_fab.dart';
import '../../widgets/info_note.dart';

/// Franchises: one menu, sold from many locations.
///
/// **The order of operations is the whole design here**, and it is not
/// obvious, so the screen states it rather than assuming an operator will
/// guess:
///
///   1. make a brand,
///   2. take its menu from a shop that already has one,
///   3. open locations from it.
///
/// Nobody types a KFC menu into an empty brand. They have a branch trading
/// already, and a second branch is what raises the question - so step 2 lifts
/// what exists instead of asking anyone to retype it.
class BrandsPane extends ConsumerStatefulWidget {
  const BrandsPane({required this.state, super.key});

  final AdminState state;

  @override
  ConsumerState<BrandsPane> createState() => _BrandsPaneState();
}

class _BrandsPaneState extends ConsumerState<BrandsPane> {
  List<Brand>? _brands;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final brands = await ref.read(backendProvider).brands();
      if (!mounted) return;
      setState(() {
        _brands = brands;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return ErrorState(error: _error!, onRetry: _load);
    }

    final brands = _brands;
    if (brands == null) return const Loading();

    if (brands.isEmpty) {
      return _Empty(onCreate: _createBrand, busy: _busy);
    }

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const InfoNote(
              id: 'brands.what-a-brand-is',
              'A brand holds one menu. Take it from a shop that already has '
              'one, then open locations from it — each keeps its own prices.',
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                padding: EdgeInsets.only(bottom: PaneFab.scrollInset(context)),
                itemCount: brands.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) => _BrandRow(
                  brand: brands[i],
                  stores: widget.state.stores,
                  busy: _busy,
                  onImport: (store) => _import(brands[i], store),
                  onEditMenu: _editMenu,
                  onManageStock: _manageStock,
                ),
              ),
            ),
          ],
        ),
        if (!_busy)
          PaneFab(label: 'New brand', icon: Icons.add, onPressed: _createBrand),
      ],
    );
  }

  Future<void> _createBrand() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _NewBrandModal(),
    );
    if (name == null || name.isEmpty) return;

    setState(() => _busy = true);
    try {
      await ref.read(backendProvider).createBrand(name: name);
      await _load();
    } on ApiException catch (e) {
      _say(e.displayMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Lifts a shop's menu into the brand.
  ///
  /// Confirmed because it is the step that decides what the brand IS, and
  /// picking the wrong shop means a brand full of somebody else's items.
  Future<void> _import(Brand brand, Store store) async {
    final ok = await confirmAction(
      context,
      title: 'Copy this menu into ${brand.name}?',
      detail:
          'Everything on ${store.name} — sections, items, options — '
          'becomes the ${brand.name} menu. ${store.name} itself is not changed '
          'and is not linked to the brand by this.',
      confirmLabel: 'Copy menu',
      destructive: false,
    );
    if (!ok) return;

    await _run(
      () => ref.read(backendProvider).importBrandMenu(brand.id, store.id),
    );
  }

  /// Runs a copy and reports what it moved.
  ///
  /// The report is the point. A copy that matched nothing and a copy that moved
  /// a whole menu both return 200, and only the numbers tell them apart.
  Future<void> _run(Future<CopyReport> Function() copy) async {
    setState(() => _busy = true);
    try {
      final report = await copy();
      await _load();
      _say(report.summary);
    } on ApiException catch (e) {
      _say(e.displayMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Opens the brand's own menu in the app's menu editor.
  ///
  /// **The same editor a till uses**, pointed at a franchise instead of a shop
  /// - see MenuSource. A second editor written for brands would have been the
  /// one that fell behind: every fix, every validation, every keyboard nicety
  /// would land on one of them and nobody would notice until an admin found the
  /// brand editor could not do something a till could.
  ///
  /// Reloads on return, because the editor changes the item count the list
  /// behind it is showing.
  Future<void> _editMenu(Brand brand) async {
    await CatalogueScreen.showBrand(
      context,
      BrandMenuSource(ref.read(backendProvider), brand),
    );
    await _load();
  }

  /// Opens the brand's own stock template — see BrandStockScreen.
  ///
  /// Not the same authority as [_editMenu] in principle, only in practice: a
  /// brand's ingredient list is a template with no count on it, not a shop's
  /// shelf, so there is nothing here for AdminStockPane's superuser gate to
  /// protect the way there is for a store's own stock.
  Future<void> _manageStock(Brand brand) =>
      BrandStockScreen.show(context, brand);

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onCreate, required this.busy});

  final VoidCallback onCreate;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.storefront_outlined, size: 48, color: palette.text2),
            const SizedBox(height: 12),
            Text('No franchises yet', style: AppText.title),
            const SizedBox(height: 8),
            Text(
              'Make a brand, copy a menu into it from a shop that already has '
              'one, then open new locations without typing that menu again. '
              'Each location keeps its own prices.',
              textAlign: TextAlign.center,
              style: AppText.label.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 16),
            AppButton(
              label: 'New brand',
              icon: Icons.add,
              onPressed: busy ? null : onCreate,
            ),
          ],
        ),
      ),
    );
  }
}

/// One brand, with the two things you can do to it.
class _BrandRow extends StatelessWidget {
  const _BrandRow({
    required this.brand,
    required this.stores,
    required this.busy,
    required this.onImport,
    required this.onEditMenu,
    required this.onManageStock,
  });

  final Brand brand;
  final List<Store> stores;
  final bool busy;
  final ValueChanged<Store> onImport;
  final ValueChanged<Brand> onEditMenu;
  final ValueChanged<Brand> onManageStock;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      brand.name,
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${brand.currency} · '
                      '${brand.locations} location'
                      '${brand.locations == 1 ? '' : 's'} · '
                      '${brand.items} item${brand.items == 1 ? '' : 's'}',
                      style: AppText.micro.copyWith(color: palette.text2),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: AppButton(
                  label: 'Stock',
                  icon: Icons.inventory_2_outlined,
                  color: AppColors.secondary,
                  onPressed: busy ? null : () => onManageStock(brand),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AppButton(
                  label: 'Edit menu',
                  icon: Icons.restaurant_menu,
                  onPressed: busy ? null : () => onEditMenu(brand),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              // **Only until the brand has a menu.** Copying a second shop's
              // catalogue over an existing one merges two menus into a mess
              // that has to be untangled by hand, and it is almost never what
              // somebody means by pressing a button twice. Once there is a
              // menu, the way to change it is the editor.
              if (!brand.hasMenu) ...[
                Expanded(
                  child: _StorePicker(
                    label: 'Copy menu from',
                    hint: 'a shop with the menu',
                    stores: stores,
                    enabled: !busy,
                    onSelected: onImport,
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// A labelled store chooser.
///
/// A menu of every shop rather than a typed id: the two actions here rewrite a
/// catalogue, and an operator pasting a UUID into a box has no way to tell
/// they have the wrong one until it is done.
class _StorePicker extends StatelessWidget {
  const _StorePicker({
    required this.label,
    required this.hint,
    required this.stores,
    required this.enabled,
    required this.onSelected,
  });

  final String label;
  final String hint;
  final List<Store> stores;
  final bool enabled;
  final ValueChanged<Store> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppText.micro.copyWith(color: palette.text2)),
        const SizedBox(height: 4),
        PopupMenuButton<Store>(
          enabled: enabled && stores.isNotEmpty,
          onSelected: onSelected,
          itemBuilder: (context) => [
            for (final store in stores)
              PopupMenuItem(value: store, child: Text(store.name)),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.divider),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    stores.isEmpty ? 'No stores' : hint,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(color: palette.text2),
                  ),
                ),
                Icon(Icons.arrow_drop_down, color: palette.text2),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _NewBrandModal extends StatefulWidget {
  const _NewBrandModal();

  @override
  State<_NewBrandModal> createState() => _NewBrandModalState();
}

class _NewBrandModalState extends State<_NewBrandModal> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New brand'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppInput(
            controller: _name,
            placeholder: 'Brand name, e.g. KFC',
            autofocus: true,
            onSubmitted: (_) => _save(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(onPressed: _save, child: const Text('Create')),
      ],
    );
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }
}
