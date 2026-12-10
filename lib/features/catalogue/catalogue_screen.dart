import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/states.dart';
import '../../widgets/text_tabs.dart';
import 'catalogue_controller.dart';
import 'menu_import.dart';
import 'options_editor.dart';
import 'options_pane.dart';
import 'product_editor.dart';
import 'menu_source.dart';
import '../../widgets/pane_fab.dart';

/// What the store sells — `Categories.tsx` and `Category.tsx`, doing the other
/// half of their job.
///
/// The reference app uses this pair of panes to *sell* from. The same two panes
/// manage the catalogue here, and the till reuses them again: a grid of
/// categories that slides sideways to a grid of items is the whole navigation,
/// on a phone and a tablet alike.
class CatalogueScreen extends ConsumerStatefulWidget {
  const CatalogueScreen({super.key, this.source});

  /// The menu to edit. Null means the shop the till is signed into, which is
  /// how the Menu tab has always opened it.
  ///
  /// Passed in when an administrator opens a FRANCHISE menu. The screen is the
  /// same either way - the alternative was a second editor that would have
  /// fallen behind this one on every fix.
  final MenuSource? source;

  /// Opens a franchise menu in this editor.
  static Future<void> showBrand(BuildContext context, MenuSource source) =>
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text(source.title)),
            body: SafeArea(child: CatalogueScreen(source: source)),
          ),
        ),
      );

  @override
  ConsumerState<CatalogueScreen> createState() => _CatalogueScreenState();
}

/// A pending deletion, waiting to be confirmed.
///
/// Held as one object rather than a pair of nullable fields so the confirmation
/// sheet cannot be shown without knowing what it is about to destroy.
class _Deletion {
  const _Deletion({
    required this.what,
    required this.name,
    required this.detail,
    required this.onConfirm,
  });

  final String what;
  final String name;

  /// What else happens, said plainly. Deleting a category does not delete its
  /// items, and deleting an item does not rewrite the orders that contain it —
  /// both are worth knowing before pressing the red button, not after.
  final String detail;

  final Future<void> Function() onConfirm;
}

/// The three things a menu is made of.
///
/// Items, the questions they ask, and what they consume. All three are
/// many-to-many with each other — a group is asked by nine burgers, an
/// ingredient is used by twelve items — so each gets a flat list of its own and
/// the linking is done from whichever side is convenient, rather than one
/// nested tree that can only be walked in one direction.
/// **Stock is not here any more.** It was a third tab, which put an
/// ingredient count in front of every cashier who can edit a menu. A count is
/// the shop's money sitting on a shelf and nothing downstream can tell a wrong
/// one from a right one, so it moved to Admin, behind the superuser grant -
/// see AdminStockPane.
enum MenuTab {
  items,
  options;

  String get label => switch (this) {
    items => 'Items',
    options => 'Options',
  };
}

class _CatalogueScreenState extends ConsumerState<CatalogueScreen> {
  final _pages = PageController();

  /// Whether the first frame has reconciled the page with the open category.
  /// See the note in build.
  bool _restoredPage = false;

  MenuTab _tab = MenuTab.items;
  Product? _editing;
  bool _newProduct = false;
  bool _newCategory = false;
  _Deletion? _deleting;

  /// Whether the menu-import walkthrough is open.
  bool _importing = false;

  /// Whose options are open. The item editor hides while it is — one scrim,
  /// one dismiss button, no guessing which panel a tap closes.
  String? _optionsProductId;

  /// Re-reads a product from the menu by id.
  ///
  /// [_editing] holds a value, and every option write reloads the whole menu,
  /// so the copy captured when the editor opened goes stale the moment a group
  /// is attached. Looking it up again is what makes the new group show on the
  /// row behind without closing anything.
  Product? _find(String id) {
    final source = _source;
    if (source == null) return null;
    final menu = ref.read(catalogueControllerProvider(source)).menu;
    for (final p in menu?.allProducts ?? const <Product>[]) {
      if (p.id == id) return p;
    }
    return null;
  }

  @override
  void dispose() {
    _search.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _slideTo(int page) {
    if (!_pages.hasClients) return;
    _pages.animateToPage(
      page,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  /// The menu this screen is editing, or null when there is nothing to edit.
  MenuSource? get _source {
    if (widget.source != null) return widget.source;

    final membership = ref.read(activeStoreProvider);
    if (membership == null) return null;
    return StoreMenuSource(
      ref.read(backendProvider),
      membership.storeId,
      membership.name,
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    if (source == null) {
      return const EmptyState(
        title: 'No store selected',
        detail: 'Pick a store from the account screen to edit its menu.',
      );
    }

    // **Items only: the menu is edited in the console.** Prices, items,
    // categories, option groups and imports are desk work, done in the web
    // console (the owner's Console destination opens it in the app). What a
    // shift needs from this screen is the sold-out switch on each item, which
    // stays for everybody - so there is no Options tab and nothing here opens
    // an editor.
    const tabs = [MenuTab.items];
    if (!tabs.contains(_tab)) _tab = MenuTab.items;

    final storeId = source is StoreMenuSource ? source.storeId : '';
    const canEdit = false;
    final controller = ref.watch(catalogueControllerProvider(source).notifier);
    final state = ref.watch(catalogueControllerProvider(source));

    if (state.loading && state.menu == null) return const Loading();
    if (state.error != null && state.menu == null) {
      return ErrorState(error: state.error!, onRetry: controller.load);
    }

    final menu = state.menu!;

    // **Inside a category, the tabs are one level up.**
    //
    // Opening a section is a drill-down: the screen is that section's items,
    // and the row offering Items / Options / Stock - with "+ Category" on the
    // end - belongs to the list you just left. Leaving it there put a control
    // for adding a SECTION at the top of a screen showing one section's food,
    // and cost a phone a row it does not have to spare. The back button in the
    // pane is the way out.
    final inCategory = _tab == MenuTab.items && state.openCategoryId != null;

    // **The controller outlives this screen, the PageController does not.**
    //
    // catalogueControllerProvider is not auto-disposed, so leaving the Menu tab
    // for Admin and coming back gives a screen whose state still says a
    // category is open - while its PageController is new and sitting on page
    // zero. The header hid for a category the pane was not showing.
    //
    // Corrected ONCE, on the first frame after mounting. Doing it on every
    // build would fire mid-animation, where page is fractional, and jump the
    // PageView to the end of a slide that had just started - so opening a
    // category would snap instead of moving.
    if (!_restoredPage) {
      _restoredPage = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pages.hasClients || !inCategory) return;
        _pages.jumpToPage(1);
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // One tab says nothing a row of tabs is for.
        if (!inCategory && tabs.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: TextTabs<MenuTab>(
              tabs: tabs,
              active: _tab,
              label: (t) => t.label,
              onSelect: (t) => setState(() => _tab = t),
              // Three destinations took a third of a handset's width to say what
              // one line and a chevron says.
              collapseOnPhone: true,
              // **On the tab row, not inside the pane.** These used to sit in the
              // pane's own header, a few pixels below and to the left of the tabs
              // - close enough to look like they belonged to them, misaligned
              // enough to look like a mistake.
              // Every pane's add action, in the same place. They used to be
              // full-width buttons at the top of each pane's own list, so the
              // same gesture lived in three different spots depending on which
              // tab you were on.
              trailing: switch (_tab) {
                MenuTab.items => _itemActions(context, canEdit, controller),
                MenuTab.options => _paneAction(
                  context,
                  canEdit,
                  'New group',
                  () => _optionsPane.currentState?.newGroup(),
                ),
              },
            ),
          ),
        Expanded(
          child: switch (_tab) {
            MenuTab.options => Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: OptionsPane(key: _optionsPane, source: source),
            ),
            MenuTab.items => _itemsTab(
              context,
              source,
              storeId,
              controller,
              state,
              menu,
              canEdit,
            ),
          },
        ),
      ],
    );
  }

  /// The Items tab's own actions, for the tab row.
  ///
  /// Only this tab's: Options and Stock still carry their buttons inside their
  /// panes, because those live on the panes' own state rather than here.
  /// The keys the tab-row buttons reach the panes through.
  ///
  /// Fields rather than locals, so they survive a rebuild - a GlobalKey rebuilt
  /// every frame would detach and remount the pane it points at, losing
  /// whatever was half-typed in it.
  final _search = TextEditingController();
  final _optionsPane = GlobalKey<OptionsPaneState>();

  /// One pane's add action, shaped like the others on the row.
  ///
  /// Null on a phone, where PaneFab floats it instead - leaving it here as well
  /// is how "+ Category" ended up on screen twice.
  Widget? _paneAction(
    BuildContext context,
    bool canEdit,
    String label,
    VoidCallback onPressed,
  ) {
    if (!canEdit || PaneFab.floats(context)) return null;
    return AppButton(
      label: label,
      icon: Icons.add,
      color: AppColors.secondary,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      labelStyle: AppText.label,
      onPressed: onPressed,
    );
  }

  Widget? _itemActions(
    BuildContext context,
    bool canEdit,
    CatalogueController controller,
  ) {
    if (!canEdit) return null;
    // A phone floats these instead - see PaneFab. Leaving them on the tab row
    // as well is how "+ Category" ended up on screen twice.
    if (PaneFab.floats(context)) return null;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // **Search before the actions.** A menu of two hundred items is read
        // far more often than it is added to, and the search is what makes it
        // readable; the add buttons are the rarer thing and sit to its right.
        SizedBox(
          width: 200,
          height: 38,
          child: AppInput(
            controller: _search,
            placeholder: 'Search items',
            fill: AppPalette.of(context).bg2,
            onChanged: controller.setSearch,
          ),
        ),
        const SizedBox(width: 8),
        // Typing forty items in is the alternative, so the way out of it sits
        // next to the way into it.
        IconButton(
          tooltip: 'Import from a photo or PDF',
          onPressed: () => setState(() => _importing = true),
          icon: const Icon(
            Icons.auto_awesome_outlined,
            size: 20,
            color: AppColors.primary,
          ),
        ),
        AppButton(
          label: 'Category',
          icon: Icons.add,
          onPressed: () => setState(() => _newCategory = true),
          color: AppColors.secondary,
          radius: 10,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
      ],
    );
  }

  Widget _itemsTab(
    BuildContext context,
    MenuSource source,
    String storeId,
    CatalogueController controller,
    CatalogueState state,
    Menu menu,
    // Computed once in build and passed down, so the tab row's actions and the
    // pane's cannot disagree about who is allowed to press them.
    bool canEdit,
  ) {
    return Stack(
      children: [
        PageView(
          controller: _pages,
          // The panes are driven by taps, not by dragging: a horizontal swipe
          // over a grid of products is how somebody loses their place while
          // reaching for an item.
          physics: const NeverScrollableScrollPhysics(),
          children: [
            _CategoriesPane(
              canEdit: canEdit,
              menu: menu,
              storeName: menu.store.name,
              onRefresh: controller.load,
              onOpen: (id) {
                controller.openCategory(id);
                _slideTo(1);
              },
              onAddCategory: () => setState(() => _newCategory = true),
              onImport: () => setState(() => _importing = true),
              onDeleteCategory: (entry) => setState(
                () => _deleting = _Deletion(
                  what: 'category',
                  name: entry.name,
                  detail: entry.products.isEmpty
                      ? 'It is empty.'
                      : 'The ${entry.products.length} item'
                            '${entry.products.length == 1 ? '' : 's'} in it will '
                            'move to Uncategorised, not be deleted.',
                  onConfirm: () => controller.deleteCategory(entry.id),
                ),
              ),
            ),
            _ProductsPane(
              canEdit: canEdit,
              state: state,
              controller: controller,
              onBack: () {
                _slideTo(0);
                controller.openCategory(null);
              },
              onEdit: (product) => setState(() => _editing = product),
              onAdd: () => setState(() => _newProduct = true),
              onDeleteProduct: (product) => setState(
                () => _deleting = _Deletion(
                  what: 'item',
                  name: product.name,
                  detail:
                      'Orders that already include it keep their own '
                      'copy of the name and price.',
                  onConfirm: () => controller.deleteProduct(product.id),
                ),
              ),
            ),
          ],
        ),
        if ((_editing != null || _newProduct) && _optionsProductId == null)
          ProductEditor(
            product: _editing,
            menu: menu,
            categoryId: state.showingUncategorised
                ? null
                : state.openCategoryId,
            onDismiss: () => setState(() {
              _editing = null;
              _newProduct = false;
            }),
            onSave: (changes) async {
              final product = _editing;
              if (product == null) {
                await controller.createProduct(changes);
              } else {
                await controller.updateProduct(product.id, changes);
              }
              if (mounted) {
                setState(() {
                  _editing = null;
                  _newProduct = false;
                });
              }
            },
            onDelete: _editing == null
                ? null
                : () async {
                    await controller.deleteProduct(_editing!.id);
                    if (mounted) setState(() => _editing = null);
                  },
            onEditOptions: _editing == null
                ? null
                : () => setState(() => _optionsProductId = _editing!.id),
          ),
        if (_importing)
          MenuImportSheet(
            storeId: storeId,
            onDismiss: () {
              setState(() => _importing = false);
              controller.load();
            },
          ),
        if (_optionsProductId != null && _find(_optionsProductId!) != null)
          OptionsEditor(
            source: source,
            product: _find(_optionsProductId!),
            currency: menu.store.currency,
            onDismiss: () => setState(() {
              _editing = _find(_optionsProductId!) ?? _editing;
              _optionsProductId = null;
            }),
          ),
        if (_newCategory)
          _CategoryEditor(
            onDismiss: () => setState(() => _newCategory = false),
            onSave: (name) async {
              await controller.createCategory(name);
              if (mounted) setState(() => _newCategory = false);
            },
          ),
        if (_deleting != null)
          _ConfirmDelete(
            deletion: _deleting!,
            onDismiss: () => setState(() => _deleting = null),
            onDone: () => setState(() => _deleting = null),
          ),
        // The phone form of the tab-row actions. Two of them, so a small
        // column rather than one button: importing a menu and adding a section
        // are both things somebody does when a shop is new, and burying either
        // behind the other would cost a tap on the screen where it matters.
        // Not while a category is open: these add a SECTION, and the pane
        // showing one section's items floats its own "+ Item" instead.
        if (PaneFab.floats(context) &&
            canEdit &&
            state.openCategoryId == null) ...[
          Positioned(
            // Clears the button below it, on the same right edge.
            right: PaneFab.margin,
            bottom: 84,
            child: FloatingActionButton.small(
              heroTag: null,
              tooltip: 'Import from a photo or PDF',
              onPressed: () => setState(() => _importing = true),
              backgroundColor: AppColors.secondary,
              foregroundColor: AppColors.primary,
              child: const Icon(Icons.auto_awesome_outlined),
            ),
          ),
          PaneFab(
            label: 'Category',
            icon: Icons.add,
            onPressed: () => setState(() => _newCategory = true),
          ),
        ],
      ],
    );
  }
}

/// Whether the person looking may change the price list.
///
/// **Not decoration.** store_staff has carried an `owner` role since the schema
/// was written and nothing read it, so hiding these buttons would once have
/// been a lie a determined cashier could walk straight through. The server
/// refuses these writes now, and the buttons come down because the refusal is
/// real -- a control that exists and 403s is worse than one that is not there.
///
/// Marking an item out of stock is NOT in here. Running out of chips mid
/// service is the cashier's job, and it stays theirs.
class _CategoriesPane extends StatelessWidget {
  const _CategoriesPane({
    required this.canEdit,
    required this.menu,
    required this.storeName,
    required this.onRefresh,
    required this.onOpen,
    required this.onAddCategory,
    required this.onImport,
    required this.onDeleteCategory,
  });

  final bool canEdit;
  final Menu menu;
  final String storeName;

  /// Pull-to-refresh. A menu edited from the franchise editor, the web
  /// dashboard or another till only ever reaches this screen through the SSE
  /// nudge — see CatalogueController._listen — and that connection can go
  /// quiet without anything visibly failing. This is the manual way out,
  /// alongside the automatic recovery a resumed app now also tries.
  final Future<void> Function() onRefresh;

  final ValueChanged<String> onOpen;
  final VoidCallback onAddCategory;
  final VoidCallback onImport;
  final ValueChanged<_Entry> onDeleteCategory;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final r = Responsive.of(context);

    // Every category, including the empty ones. The customer app hides those —
    // an empty heading is not worth a scroll — but this screen is where
    // somebody fills them, so hiding them here would hide the work.
    final entries = <_Entry>[
      for (final c in menu.categories)
        _Entry(id: c.category.id, name: c.category.name, products: c.products),
      if (menu.uncategorised.isNotEmpty)
        _Entry(
          id: CatalogueState.uncategorisedId,
          name: 'Uncategorised',
          products: menu.uncategorised,
        ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(25),
      ),
      child: Column(
        children: [
          // The header is gone. It held the store name - a label for the one
          // thing on screen that could not have been anything else - and the
          // two actions, which now live on the tab row or in the floating
          // button. Leaving it as an empty row left both buttons on screen
          // twice.
          Expanded(
            child: RefreshIndicator(
              onRefresh: onRefresh,
              child: entries.isEmpty
                  // Still scrollable with nothing in it, so the pull gesture
                  // that refreshes a full menu also works on an empty one —
                  // RefreshIndicator only fires over a scrollable child.
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        EmptyState(
                          title: 'Nothing on the menu',
                          detail: 'Add a category, then put items in it.',
                        ),
                      ],
                    )
                  : GridView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        10,
                        10,
                        10,
                        10 + PaneFab.scrollInset(context),
                      ),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: r.pick(1, 3),
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 10,
                        // **Tall enough for what is in it.**
                        //
                        // A one-column phone cell at 5.5 came out around 62dp
                        // high; the tile spends 40 of those on padding and then
                        // asks two lines of text to fit in what is left, which
                        // overflowed. The tablet is unchanged -- three columns
                        // make a cell wide enough that 2.6 was never tight.
                        childAspectRatio: r.pick(3.4, 2.6),
                      ),
                      itemCount: entries.length,
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        return HighlightTile(
                          onTap: () => onOpen(entry.id),
                          // Hold to delete.
                          //
                          // A card with no visible delete control cannot be
                          // deleted by a mis-tap, and a catalogue is browsed far
                          // more often than it is edited — so the destructive
                          // action is the one that costs a deliberate second.
                          onLongPress:
                              !canEdit ||
                                  entry.id == CatalogueState.uncategorisedId
                              ? null
                              : () => onDeleteCategory(entry),
                          radius: 15,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: _CategoryTile(entry: entry),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Entry {
  const _Entry({required this.id, required this.name, required this.products});

  final String id;
  final String name;
  final List<Product> products;

  int get soldOut => products.where((p) => !p.isAvailable).length;
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.entry});

  final _Entry entry;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    final detail = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          entry.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.bodyStrong.copyWith(color: palette.text),
        ),
        const SizedBox(height: 4),
        Text(
          entry.products.isEmpty
              ? 'Empty'
              : entry.products.map((p) => p.name).join(', '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.label.copyWith(color: palette.text2),
        ),
        if (entry.soldOut > 0) ...[
          const SizedBox(height: 6),
          Text(
            '${entry.soldOut} sold out',
            style: AppText.micro.copyWith(color: AppColors.error),
          ),
        ],
      ],
    );

    // One layout for both, matching the till. Short cards fit more of the menu
    // on screen, and a short card wants its icon beside the text.
    return Row(
      children: [
        const Opacity(opacity: 0.3, child: AppIcon(AppIcons.folder, size: 28)),
        const SizedBox(width: 16),
        Expanded(child: detail),
      ],
    );
  }
}

class _ProductsPane extends ConsumerWidget {
  const _ProductsPane({
    required this.canEdit,
    required this.state,
    required this.controller,
    required this.onBack,
    required this.onEdit,
    required this.onAdd,
    required this.onDeleteProduct,
  });

  final bool canEdit;
  final CatalogueState state;
  final CatalogueController controller;
  final VoidCallback onBack;
  final ValueChanged<Product> onEdit;
  final VoidCallback onAdd;
  final ValueChanged<Product> onDeleteProduct;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final products = state.openProducts;
    final currency = state.menu?.store.currency ?? 'ZAR';

    // Uncategorised is a view of items that have lost their section, not a
    // section - there is nothing to add an item TO.
    final canAdd = canEdit && !state.showingUncategorised;

    return Stack(
      children: [
        Container(
          decoration: BoxDecoration(
            color: palette.bg,
            borderRadius: BorderRadius.circular(25),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 15, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: BackButton2(
                        onPressed: onBack,
                        child: Text(
                          state.openTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.title.copyWith(color: palette.text),
                        ),
                      ),
                    ),
                    // On a tablet only: a phone floats it, over the grid it adds
                    // to, rather than spending header width beside a section name
                    // that already has to ellipsise.
                    if (canAdd && !PaneFab.floats(context))
                      AppButton(
                        label: 'Item',
                        icon: Icons.add,
                        onPressed: onAdd,
                        color: AppColors.secondary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 10,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: controller.load,
                  child: products.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            EmptyState(
                              title: 'Nothing in here yet',
                              detail: 'Add an item to this category.',
                            ),
                          ],
                        )
                    // **A column, not a grid.**
                    //
                    // A grid gave every item the same small box whatever its
                    // name, so "Wicked Zinger Box Lrg Buddy (With Colonel
                    // Burger)" was two ellipsised lines beside a price with no
                    // room, and the sold-out control had to shrink to fit. One
                    // item per row gives the name the width it needs and the
                    // switch a fixed place at the end, which is where the eye
                    // goes to check what is off today.
                    : ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          10,
                          10,
                          10,
                          10 + PaneFab.scrollInset(context),
                        ),
                        itemCount: products.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) => _ProductTile(
                          product: products[index],
                          // Only in results, where the heading no longer says
                          // which section you are looking at - and where an
                          // item filed in the WRONG section is often the thing
                          // being hunted for.
                          category: state.isSearching
                              ? state.categoryNameOf(products[index])
                              : null,
                          currency: currency,
                          canEdit: canEdit,
                          busy: state.busyProductIds.contains(
                            products[index].id,
                          ),
                          onEdit: () => onEdit(products[index]),
                          onDelete: () => onDeleteProduct(products[index]),
                          onToggle: () => _toggle(context, products[index]),
                        ),
                      ),
                ),
              ),
            ],
          ),
        ),
        if (canAdd && PaneFab.floats(context))
          PaneFab(label: 'Item', icon: Icons.add, onPressed: onAdd),
      ],
    );
  }

  Future<void> _toggle(BuildContext context, Product product) async {
    try {
      await controller.toggleAvailability(product);
    } on ApiException catch (e) {
      if (context.mounted) showToast(context, e.displayMessage, isError: true);
    }
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile({
    required this.product,
    this.category,
    required this.currency,
    required this.canEdit,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
    required this.onToggle,
  });

  final Product product;
  final String currency;

  /// Which section it is filed under, shown only in search results.
  final String? category;

  /// Whether this person may change the item. The availability toggle is not
  /// covered by it: running out of chips is a cashier's job.
  final bool canEdit;

  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return HighlightTile(
      // A cashier can still open nothing here: the tile does not lead to the
      // editor, and holding it deletes nothing. The stock toggle below stays
      // theirs.
      onTap: canEdit ? onEdit : null,
      // Hold to delete, the same gesture as a category. The editor still has
      // its own delete button — this is the shortcut for somebody clearing out
      // a menu, not the only way.
      onLongPress: canEdit ? onDelete : null,
      radius: 15,
      padding: const EdgeInsets.all(10),
      // The reference marks an unavailable item with a coloured outline. Kept,
      // because across a list an outline reads faster than any amount of text
      // on the row.
      border: product.isAvailable
          ? null
          : Border.all(color: AppColors.error, width: 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  product.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.body.copyWith(color: palette.text),
                ),
                if (category != null)
                  Text(
                    category!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                const SizedBox(height: 2),
                Text(
                  product.hasRequiredOptions && product.priceCents == 0
                      ? 'Options'
                      : formatMoney(product.priceCents, currency),
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // **A switch, at the end of the row.**
          //
          // A kitchen marks something sold out twenty times a service, so this
          // has to stay one gesture - it was already a button for that reason.
          // A switch also says the current state, which the button could not:
          // "Sold out" is the ACTION on an available item and the STATE on an
          // unavailable one, and the two read identically down a list.
          //
          // On is available; off is sold out.
          if (busy)
            const SizedBox(
              width: 48,
              height: 24,
              child: Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            Switch(value: product.isAvailable, onChanged: (_) => onToggle()),
        ],
      ),
    );
  }
}

class _CategoryEditor extends StatefulWidget {
  const _CategoryEditor({required this.onDismiss, required this.onSave});

  final VoidCallback onDismiss;
  final Future<void> Function(String name) onSave;

  @override
  State<_CategoryEditor> createState() => _CategoryEditorState();
}

class _CategoryEditorState extends State<_CategoryEditor> {
  final _name = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Give the category a name.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_name.text.trim());
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.displayMessage;
        });
      }
    }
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
              'New category',
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 20),
          AppInput(
            controller: _name,
            placeholder: 'Burgers',
            fill: palette.bg2,
            autofocus: true,
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: AppText.label.copyWith(color: AppColors.error),
            ),
          ],
          const SizedBox(height: 20),
          AppButton(
            label: 'Add category',
            loading: _saving,
            onPressed: _save,
            expand: true,
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
        ],
      ),
    );
  }
}

/// "Delete X?" — the sheet a long press opens.
///
/// Deliberately plain: the name of the thing, one line on what else happens,
/// and two buttons where only the destructive one is red. No icon, no "are you
/// sure", nothing to read past.
class _ConfirmDelete extends StatefulWidget {
  const _ConfirmDelete({
    required this.deletion,
    required this.onDismiss,
    required this.onDone,
  });

  final _Deletion deletion;
  final VoidCallback onDismiss;
  final VoidCallback onDone;

  @override
  State<_ConfirmDelete> createState() => _ConfirmDeleteState();
}

class _ConfirmDeleteState extends State<_ConfirmDelete> {
  bool _working = false;
  String? _error;

  Future<void> _confirm() async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await widget.deletion.onConfirm();
      widget.onDone();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.displayMessage;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final d = widget.deletion;

    return AppModal(
      open: true,
      onDismiss: widget.onDismiss,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Delete ${d.name}?',
            style: AppText.title.copyWith(color: palette.text),
          ),
          const SizedBox(height: 8),
          Text(d.detail, style: AppText.label.copyWith(color: palette.text2)),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: AppText.label.copyWith(color: AppColors.error),
            ),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Keep it',
                  color: AppColors.secondary,
                  onPressed: _working ? null : widget.onDismiss,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppButton(
                  label: 'Delete ${d.what}',
                  icon: Icons.delete_outline,
                  destructive: true,
                  loading: _working,
                  onPressed: _confirm,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
