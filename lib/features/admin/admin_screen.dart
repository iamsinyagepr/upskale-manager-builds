import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/brand.dart';
import '../../models/catalogue.dart';
import '../../models/driver.dart';
import '../../models/order.dart';
import '../../models/order_stats.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/avatar.dart';
import '../../widgets/confirm.dart';
import '../../widgets/page_body.dart';
import '../../widgets/pane_fab.dart';
import '../../widgets/states.dart';
import '../../widgets/text_tabs.dart';
import '../orders/status_colour.dart';
import '../stock/admin_stock_pane.dart';
import 'admin_controller.dart';
import 'brands_pane.dart';
import 'dashboard_pane.dart';
import 'staff_pane.dart';
import 'store_editor.dart';
import 'store_location_picker.dart';

/// Onboarding stores and drivers, granting access, and watching every queue.
///
/// **The `/api/v1/admin/*` routes this screen calls are not on the deployed
/// backend yet.** It is built against the `Backend` seam rather than against
/// them, so it runs today on demo data and lights up the moment step A4 of the
/// plan ships — and until then a 404 arrives as "not built yet" rather than as
/// a blank list, which is the difference between a missing endpoint and a shop
/// that has no stores.
class AdminScreen extends ConsumerStatefulWidget {
  const AdminScreen({super.key, this.initialPane});

  /// Jumps straight to a tab instead of landing on whichever one a previous
  /// visit left open — the main nav's Stock/Staff/Franchises shortcuts pass
  /// this rather than making somebody land on Overview and tap again.
  final AdminPane? initialPane;

  @override
  ConsumerState<AdminScreen> createState() => _AdminScreenState();
}

/// Panes with their own destination on the main rail now — see
/// shell_destination.dart — so this screen's own tab switcher never offers
/// them, whichever way it was opened.
const _movedToMainNav = {AdminPane.stock, AdminPane.staff, AdminPane.brands};

class _AdminScreenState extends ConsumerState<AdminScreen> {
  @override
  void initState() {
    super.initState();
    _jumpToInitialPane();
  }

  @override
  void didUpdateWidget(AdminScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // **The bug this exists to fix.** Admin/Stock/Staff/Franchises are all
    // this same widget type, unkeyed, sitting in the same slot in the shell
    // — so tapping between them after the first one mounts does not create
    // a new AdminScreen, it updates the existing one. Flutter never calls
    // initState again for that; without this, only the very first of the
    // four ever actually switched pane, and the rest silently did nothing.
    if (widget.initialPane != oldWidget.initialPane) {
      _jumpToInitialPane();
    }
  }

  void _jumpToInitialPane() {
    // **Deferred, not called straight from initState/didUpdateWidget.**
    // Both of those run as part of AppShell's own build pass — AppShell.build
    // is what constructs `_bodyFor(active, mode)`, and Flutter mounts or
    // updates this element synchronously inside that same call. Calling
    // `notifier.show(...)` right there modifies adminControllerProvider
    // while its own widget tree is still building, which Riverpod refuses
    // outright ("Tried to modify a provider while the widget tree was
    // building") — the exact exception this used to throw, silently eaten
    // in release builds, which is why tapping Stock/Staff/Franchises looked
    // like it did nothing at all. A post-frame callback runs once this
    // frame has finished, after which mutating state is ordinary.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = ref.read(adminControllerProvider.notifier);

      final pane = widget.initialPane;
      if (pane != null) {
        // AdminController.show is a no-op once already on the target pane,
        // so this costs nothing when the callback fires after a pane change
        // made some other way in between.
        controller.show(pane);
        return;
      }

      // **Plain "Admin".** Stock/Staff/Franchises now live on their own main
      // -nav destinations and are no longer valid tabs from here (see
      // _movedToMainNav) — but AdminState.pane is remembered across the
      // whole session, so landing here right after visiting one of those
      // three left it selected with no tab shown as active and its content
      // still on screen under an "Overview" header that disagreed with it.
      // Reset to Overview whenever that's what's left over; leave any other
      // remembered pane (Stores, Drivers, Orders) exactly where it was.
      final current = ref.read(adminControllerProvider).pane;
      if (_movedToMainNav.contains(current)) {
        controller.show(AdminPane.stores);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(adminControllerProvider);
    final controller = ref.read(adminControllerProvider.notifier);
    final superuser =
        ref.watch(rolesProvider).valueOrNull?.admin?.isSuperuser ?? false;

    return Stack(
      children: [
        _body(context, state, controller, superuser),
        // **Bottom right, over the list.**
        //
        // A full-width "Onboard a store" at the top of a list pushed the list
        // down and put a bar between the tabs and the thing they select. Over
        // the list it costs no layout at all, and it is where a thumb already
        // is. Inside the screen body rather than the Scaffold, so on a phone -
        // where the shell puts its rail at the bottom - it sits above that rail
        // rather than under it.
        if (_AddFab.forPane(state.pane) case final action?)
          Positioned(
            right: PaneFab.margin,
            bottom: PaneFab.margin,
            child: _AddFab(
              label: action.label,
              icon: action.icon,
              onPressed: () => controller.setCreating(true),
            ),
          ),
      ],
    );
  }

  Widget _body(
    BuildContext context,
    AdminState state,
    AdminController controller,
    bool superuser,
  ) {
    return PageBody(
      maxWidth: 760,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Stock, Staff and Franchises each have their own destination on
          // the main rail now — see shell_destination.dart — so they no
          // longer belong in this switcher at all, and a screen reached
          // through one of those has nothing left to switch between: no
          // tabs, no dropdown, just the pane itself.
          if (widget.initialPane == null)
            TextTabs<AdminPane>(
              // A tab nobody may open is a question about permissions that
              // the person reading it cannot answer. Absent beats disabled.
              tabs: [
                for (final pane in AdminPane.values)
                  if (!_movedToMainNav.contains(pane) &&
                      (superuser || !pane.isSuperuserOnly))
                    pane,
              ],
              active: state.pane,
              label: (p) => p.label,
              onSelect: controller.show,
              // Five destinations do not fit a handset as a row of words.
              collapseOnPhone: true,
              // Everything that acts on the pane below, on one line with it.
              // The "onboard" buttons used to sit at the top of their lists,
              // which pushed the list itself down and put a full-width green
              // bar between the tabs and the thing they select; the date range
              // was a second row of pills doing the same to the dashboard.
              trailing: _PaneActions(state: state, controller: controller),
            ),
          if (state.notice != null) ...[
            const SizedBox(height: 10),
            _Notice(
              message: state.notice!,
              onDismiss: controller.dismissNotice,
            ),
          ],
          const SizedBox(height: 12),
          Expanded(
            child: state.loading
                ? const Loading()
                : state.error != null
                ? ErrorState(error: state.error!, onRetry: controller.load)
                : switch (state.pane) {
                    AdminPane.stores => _StoresPane(state: state),
                    AdminPane.dashboard => DashboardPane(state: state),
                    AdminPane.brands => BrandsPane(state: state),
                    AdminPane.staff => StaffPane(state: state),
                    AdminPane.drivers => _DriversPane(
                      state: state,
                      superuser: superuser,
                    ),
                    AdminPane.orders => _OrdersPane(state: state),
                    // Guarded a second time. The tab is not offered, but the
                    // pane is remembered across a session and an account can
                    // lose a grant between one visit and the next.
                    AdminPane.stock =>
                      superuser
                          ? AdminStockPane(stores: state.stores)
                          : const EmptyState(
                              title: 'Not yours to change',
                              detail:
                                  'Stock counts are kept by the account that '
                                  'owns the shops.',
                            ),
                  },
          ),
        ],
      ),
    );
  }
}

/// What the header offers for the pane in view.
///
/// One slot, different contents: a date range where the pane is a report, an
/// "add" where the pane is a list of things an operator creates. Orders shares
/// the dashboard's range because they read the same filter — a figure and the
/// orders behind it must not be able to disagree about which days they cover.
class _PaneActions extends StatelessWidget {
  const _PaneActions({required this.state, required this.controller});

  final AdminState state;
  final AdminController controller;

  @override
  Widget build(BuildContext context) {
    return switch (state.pane) {
      AdminPane.dashboard || AdminPane.orders => _RangeMenu(
        active: state.range,
        onSelect: controller.setRange,
      ),
      // The "add" actions are not here any more - they float bottom-right,
      // over the list they add to. See _AddFab.
      AdminPane.stores ||
      AdminPane.drivers ||
      AdminPane.brands ||
      AdminPane.staff ||
      // Stock carries its own shop picker and add button, because both are
      // meaningless until a shop is chosen.
      AdminPane.stock => const SizedBox.shrink(),
    };
  }
}

class _RangeMenu extends StatelessWidget {
  const _RangeMenu({required this.active, required this.onSelect});

  final StatsRange active;
  final ValueChanged<StatsRange> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return PopupMenuButton<StatsRange>(
      onSelected: onSelect,
      initialValue: active,
      tooltip: 'Date range',
      color: palette.card,
      position: PopupMenuPosition.under,
      itemBuilder: (context) => [
        for (final range in StatsRange.values)
          PopupMenuItem(
            value: range,
            child: Row(
              children: [
                Icon(
                  range == active ? Icons.check : null,
                  size: 16,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  range.label,
                  style: AppText.body.copyWith(
                    color: range == active ? palette.text : palette.text2,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(AppButton.defaultRadius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.event_outlined, size: 16, color: palette.text2),
            const SizedBox(width: 7),
            Text(
              active.label,
              style: AppText.body.copyWith(color: palette.text),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down, size: 20, color: palette.text2),
          ],
        ),
      ),
    );
  }
}

// --- Stores -----------------------------------------------------------------

class _StoresPane extends ConsumerStatefulWidget {
  const _StoresPane({required this.state});

  final AdminState state;

  @override
  ConsumerState<_StoresPane> createState() => _StoresPaneState();
}

class _StoresPaneState extends ConsumerState<_StoresPane> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Opens one shop on its own page.
  ///
  /// A route rather than an overlay, so the back gesture closes it and the list
  /// is still where it was underneath. Reloaded on the way back, because the
  /// page may have renamed the store or switched it off.
  /// Picks a franchise and puts its menu on this shop.
  ///
  /// The same call the Franchises tab makes, and safe to repeat for the same
  /// reason: it adds what is missing, leaves linked rows alone, and never
  /// touches a price the location has changed.
  Future<void> _linkBrand(Store store) async {
    final List<Brand> brands;
    try {
      brands = await ref.read(backendProvider).brands();
    } on ApiException catch (e) {
      if (mounted) _say(e.displayMessage);
      return;
    }

    if (!mounted) return;
    if (brands.isEmpty) {
      _say('No franchises yet. Make one on the Franchises tab.');
      return;
    }

    // **The one it already has is marked.** A plain list of franchises invites
    // somebody to "set" the one already set, or to pick another - and switching
    // a shop to a different brand is refused by the server, so the list has to
    // say which is which before the tap rather than after.
    final current = store.brandId;

    final brand = await showDialog<Brand>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Franchise menu for ${store.name}'),
        children: [
          for (final brand in brands)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(brand),
              child: Row(
                children: [
                  Icon(
                    brand.id == current
                        ? Icons.check_circle
                        : Icons.circle_outlined,
                    size: 18,
                    color: brand.id == current
                        ? AppColors.primary
                        : AppPalette.of(context).text2,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${brand.name} · ${brand.items} item'
                      '${brand.items == 1 ? '' : 's'}'
                      '${brand.id == current ? '  (current)' : ''}',
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (brand == null || !mounted) return;

    // Three different things can happen, and they are not interchangeable.
    final isCurrent = brand.id == current;
    final isSwitch = current != null && !isCurrent;

    if (isSwitch) {
      // Refused by the server - re-branding a trading shop is a data migration,
      // not a button. Saying so here beats letting them confirm and then
      // reading a 409.
      _say(
        '${store.name} already sells another franchise. Changing that is '
        'not something this screen can do.',
      );
      return;
    }

    final ok = await confirmAction(
      context,
      title: isCurrent
          ? 'Update ${store.name} from ${brand.name}?'
          : 'Put the ${brand.name} menu on ${store.name}?',
      detail: isCurrent
          ? 'Brings in anything added to the franchise since this shop last '
                'took it. Items it already has are left alone, and any price it '
                'has changed is kept.'
          : 'Copies the whole ${brand.name} menu in. After this the shop sets '
                'its own prices and availability, and the items themselves are '
                'edited on the franchise.',
      confirmLabel: isCurrent ? 'Update menu' : 'Apply menu',
      destructive: false,
    );
    if (!ok || !mounted) return;

    try {
      final report = await ref
          .read(backendProvider)
          .applyBrand(brand.id, store.id);
      if (mounted) _say(report.summary);
    } on ApiException catch (e) {
      if (mounted) _say(e.displayMessage);
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _open(Store store) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeContext) => StoreEditor(
          store: store,
          onDismiss: () => Navigator.of(routeContext).maybePop(),
        ),
      ),
    );
    if (mounted) ref.read(adminControllerProvider.notifier).load();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final controller = ref.read(adminControllerProvider.notifier);
    final stores = widget.state.stores;

    return Stack(
      children: [
        ListView(
          children: [
            AppInput(
              controller: _search,
              placeholder: 'Find a store',
              fill: palette.bg2,
              onSubmitted: controller.searchStores,
            ),
            const SizedBox(height: 12),
            if (stores.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'No stores.',
                  textAlign: TextAlign.center,
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              )
            else
              for (final store in stores)
                _StoreRow(
                  store: store,
                  onOpen: () => _open(store),
                  onLinkBrand: () => _linkBrand(store),
                ),
            const SizedBox(height: 20),
          ],
        ),
        if (widget.state.creating)
          _NewStoreModal(
            onDismiss: () => controller.setCreating(false),
            brands: () => ref.read(backendProvider).brands(),
            onCreate: (body, brand) async {
              final created = await controller.createStore(body);
              if (created == null || !mounted) return false;

              // The menu, if one was chosen. A failure here does NOT fail the
              // onboarding: the shop exists and is correct, and putting a menu
              // on it is a button away in two other places. Undoing a created
              // store to report a failed copy would be the worse outcome by
              // far.
              if (brand != null) {
                try {
                  final report = await ref
                      .read(backendProvider)
                      .applyBrand(brand.id, created.id);
                  if (mounted) _say(report.summary);
                } on ApiException catch (e) {
                  if (mounted) {
                    _say(
                      'Store created, but the menu did not copy: '
                      '${e.displayMessage}',
                    );
                  }
                }
              }

              controller.setCreating(false);
              return true;
            },
          ),
      ],
    );
  }
}

/// One shop in the list: enough to pick it out, and a tap to open it.
///
/// Deliberately thin. Everything about a store — its address, its delivery
/// formula, its staff, whether it is trading at all — is in the drawer, because
/// an inline expander had room for about a fifth of it and the fifth it had
/// room for was not the important part.
class _StoreRow extends StatelessWidget {
  const _StoreRow({
    required this.store,
    required this.onOpen,
    required this.onLinkBrand,
  });

  final Store store;
  final VoidCallback onOpen;

  /// Putting a franchise menu on this shop.
  ///
  /// Offered here as well as on the Franchises tab, because the two are the
  /// same operation approached from opposite ends - somebody who has just
  /// onboarded a branch is looking at the store, not at the brand.
  final VoidCallback onLinkBrand;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final live = store.status == 'active';

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(15),
        child: Container(
          padding: const EdgeInsets.all(14),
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
                      store.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    Text(
                      [
                        store.slug,
                        // Two different kinds of off, and the list says which.
                        // A shop closed for the night and a shop that has
                        // stopped trading look nothing alike to an operator.
                        if (!live) store.status,
                        if (live) (store.isOpen ? 'open' : 'closed'),
                        if (store.city != null) store.city!,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.micro.copyWith(
                        color: live ? palette.text2 : AppColors.error,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Put a franchise menu on this store',
                onPressed: onLinkBrand,
                icon: Icon(
                  Icons.storefront_outlined,
                  size: 20,
                  color: palette.text2,
                ),
              ),
              Icon(Icons.chevron_right, color: palette.text2),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewStoreModal extends StatefulWidget {
  const _NewStoreModal({
    required this.onDismiss,
    required this.onCreate,
    required this.brands,
  });

  final VoidCallback onDismiss;

  /// Creates the shop and, where a franchise was chosen, puts its menu on it.
  ///
  /// One callback rather than two: the menu is part of opening the shop, and a
  /// store that exists with nothing to sell is the half-done state this step
  /// exists to avoid.
  final Future<bool> Function(Map<String, dynamic> body, Brand? brand) onCreate;

  /// The franchises to choose from, fetched once the pin is placed.
  final Future<List<Brand>> Function() brands;

  @override
  State<_NewStoreModal> createState() => _NewStoreModalState();
}

class _NewStoreModalState extends State<_NewStoreModal> {
  final _name = TextEditingController();
  final _slug = TextEditingController();
  final _phone = TextEditingController();
  bool _saving = false;
  bool _slugEdited = false;

  /// **The pin comes first, and there is no way past it.**
  ///
  /// A store with no coordinates cannot be measured, priced for delivery, or
  /// offered to a driver, and since the customer app started searching by
  /// radius it is not shown to anybody at all. Four shops were already in that
  /// state before this screen asked - invisible to every customer, with nothing
  /// on the onboarding form to suggest anything was missing. Asking for the
  /// location before the name is what stops a fifth.
  LatLng? _pin;

  /// The franchise this shop will sell, chosen after the pin and before the
  /// name - or skipped.
  ///
  /// **Skippable on purpose.** A shop being onboarded before anybody has
  /// decided what it sells is a real situation, and blocking on it would leave
  /// the operator stuck on a screen they have no answer for. Skipping leaves
  /// the shop with no menu, which the Franchises tab and the store list can
  /// both fix later - the same call, whenever the answer arrives.
  Brand? _brand;
  bool _brandStepDone = false;

  List<Brand> _brands = const [];
  bool _loadingBrands = false;

  @override
  void dispose() {
    _name.dispose();
    _slug.dispose();
    _phone.dispose();
    super.dispose();
  }

  /// Loads the franchises once the pin is down, so the list is ready by the
  /// time the step is reached rather than after it.
  Future<void> _loadBrands() async {
    setState(() => _loadingBrands = true);
    try {
      final brands = await widget.brands();
      if (!mounted) return;
      setState(() => _brands = brands);
    } catch (_) {
      // No list, no step. An operator who cannot reach the franchises should
      // not be held up onboarding a shop over it.
      if (mounted) setState(() => _brandStepDone = true);
    } finally {
      if (mounted) setState(() => _loadingBrands = false);
    }
  }

  /// A slug the URL can carry, derived from the name until somebody overrides
  /// it. Making an operator type "galitos-caltex" by hand is how a store ends
  /// up at `/stores/Galitos%20Caltex`.
  String _slugify(String name) => name
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final pin = _pin;

    return AppModal(
      open: true,
      onDismiss: widget.onDismiss,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          BackButton2(
            // Back steps through the flow rather than closing it - a typo in
            // the name should not cost the pin somebody just placed.
            onPressed: pin == null
                ? widget.onDismiss
                : _brandStepDone
                ? () => setState(() => _brandStepDone = false)
                : () => setState(() => _pin = null),
            child: Text(
              pin == null
                  ? 'Where is it?'
                  : _brandStepDone
                  ? 'New store'
                  : 'What does it sell?',
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 15),
          if (pin == null)
            StoreLocationPicker(
              onPicked: (p) {
                setState(() => _pin = p);
                _loadBrands();
              },
            )
          else if (!_brandStepDone)
            ..._brandStep(palette)
          else
            ..._details(palette, pin),
        ],
      ),
    );
  }

  List<Widget> _brandStep(AppPalette palette) => [
    Text(
      _brands.isEmpty
          ? 'No franchises set up yet. You can put a menu on this shop '
                'later, from the Franchises tab or the store list.'
          : 'Pick the franchise this shop sells. Its menu is copied in when '
                'the shop is created, and the shop can move its own prices '
                'up or down afterwards.',
      style: AppText.micro.copyWith(color: palette.text2),
    ),
    const SizedBox(height: 12),
    if (_loadingBrands)
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Loading(),
      )
    else
      for (final brand in _brands)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: InkWell(
            onTap: () => setState(() {
              _brand = brand;
              _brandStepDone = true;
            }),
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
                    child: Text(
                      brand.name,
                      style: AppText.label.copyWith(color: palette.text),
                    ),
                  ),
                  Text(
                    _itemCount(brand),
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                ],
              ),
            ),
          ),
        ),
    const SizedBox(height: 10),
    AppButton(
      label: _brands.isEmpty ? 'Continue' : 'Skip for now',
      expand: true,
      padding: const EdgeInsets.symmetric(vertical: 14),
      onPressed: () => setState(() {
        _brand = null;
        _brandStepDone = true;
      }),
    ),
  ];

  static String _itemCount(Brand brand) =>
      brand.items == 1 ? '1 item' : '${brand.items} items';

  List<Widget> _details(AppPalette palette, LatLng pin) => [
    Text(
      [
        'Pinned at ${pin.latitude.toStringAsFixed(5)}, '
            '${pin.longitude.toStringAsFixed(5)}',
        if (_brand != null) 'selling ${_brand!.name}',
      ].join('  ·  '),
      style: AppText.micro.copyWith(color: palette.text2),
    ),
    const SizedBox(height: 10),
    AppInput(
      controller: _name,
      placeholder: 'Name',
      fill: palette.bg,
      autofocus: true,
      onChanged: (v) {
        if (_slugEdited) return;
        _slug.text = _slugify(v);
      },
    ),
    const SizedBox(height: 10),
    AppInput(
      controller: _slug,
      placeholder: 'slug',
      fill: palette.bg,
      onChanged: (_) => _slugEdited = true,
    ),
    const SizedBox(height: 10),
    AppInput(
      controller: _phone,
      placeholder: 'Phone',
      fill: palette.bg,
      keyboardType: TextInputType.phone,
    ),
    const SizedBox(height: 15),
    AppButton(
      label: 'Create',
      loading: _saving,
      expand: true,
      padding: const EdgeInsets.symmetric(vertical: 14),
      onPressed: () async {
        final name = _name.text.trim();
        if (name.isEmpty) return;
        setState(() => _saving = true);
        final ok = await widget.onCreate({
          'name': name,
          'slug': _slug.text.trim().isEmpty
              ? _slugify(name)
              : _slug.text.trim(),
          if (_phone.text.trim().isNotEmpty) 'phone': _phone.text.trim(),
          'latitude': pin.latitude,
          'longitude': pin.longitude,
        }, _brand);
        if (!ok && mounted) setState(() => _saving = false);
      },
    ),
  ];
}

// --- Drivers ----------------------------------------------------------------

class _DriversPane extends ConsumerStatefulWidget {
  const _DriversPane({required this.state, required this.superuser});

  final AdminState state;

  /// Gates seeing an email and changing an existing login — see
  /// requireSuperuser's own reasoning: a support admin sees every phone
  /// number and stops there.
  final bool superuser;

  @override
  ConsumerState<_DriversPane> createState() => _DriversPaneState();
}

class _DriversPaneState extends ConsumerState<_DriversPane> {
  /// Collects an email and password for a driver who has neither, then makes
  /// the account and links it.
  Future<void> _giveLogin(BuildContext context, Driver driver) async {
    final entry = await showDialog<({String email, String password})>(
      context: context,
      builder: (_) => _DriverLoginDialog(name: driver.name),
    );
    if (entry == null || !mounted) return;

    await ref
        .read(adminControllerProvider.notifier)
        .createDriverLogin(
          driver.id,
          email: entry.email,
          password: entry.password,
        );
  }

  /// Changes the email and/or password of a driver who already has an
  /// account — the repair [_giveLogin] does not cover, since that flow
  /// refuses a driver who already has one.
  Future<void> _changeCredentials(BuildContext context, Driver driver) async {
    final entry = await showDialog<({String? email, String? password})>(
      context: context,
      builder: (_) => _DriverCredentialsDialog(
        name: driver.name,
        currentEmail: driver.email,
      ),
    );
    if (entry == null || !mounted) return;
    if (entry.email == null && entry.password == null) return;

    await ref
        .read(adminControllerProvider.notifier)
        .updateDriverCredentials(
          driver.id,
          email: entry.email,
          password: entry.password,
        );
  }

  /// Turns an application down, with a note the driver reads in their app.
  Future<void> _reject(BuildContext context, Driver driver) async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => _RejectDialog(name: driver.name),
    );
    if (note == null || !mounted) return;
    await ref
        .read(adminControllerProvider.notifier)
        .reviewDriver(driver.id, approve: false, note: note);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final controller = ref.read(adminControllerProvider.notifier);
    // Applicants first, then who may work. See migration 0086 on the tenant.
    final applications = [
      for (final d in widget.state.drivers)
        if (d.approval == DriverApproval.pending) d,
    ];
    final drivers = [
      for (final d in widget.state.drivers)
        if (d.approval == DriverApproval.approved) d,
    ];

    return Stack(
      children: [
        ListView(
          children: [
            if (applications.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Text(
                  'Applications',
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
              ),
              for (final driver in applications)
                _ApplicationRow(
                  driver: driver,
                  busy: widget.state.busy,
                  onApprove: () =>
                      controller.reviewDriver(driver.id, approve: true),
                  onReject: () => _reject(context, driver),
                ),
              const SizedBox(height: 12),
            ],
            if (drivers.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'No approved drivers. Drivers apply from the driver '
                  'app with your business code, and you approve them here.',
                  textAlign: TextAlign.center,
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              )
            else
              for (final driver in drivers)
                _DriverRow(
                  driver: driver,
                  busy: widget.state.busy,
                  superuser: widget.superuser,
                  onGiveLogin: () => _giveLogin(context, driver),
                  onChangeCredentials: () =>
                      _changeCredentials(context, driver),
                  onSuspend: () => controller.updateDriver(driver.id, {
                    'status': driver.status == DriverStatus.suspended
                        ? DriverStatus.offline.wire
                        : DriverStatus.suspended.wire,
                  }),
                ),
            const SizedBox(height: 20),
          ],
        ),
      ],
    );
  }
}

class _DriverRow extends StatelessWidget {
  const _DriverRow({
    required this.driver,
    required this.busy,
    required this.superuser,
    required this.onSuspend,
    required this.onGiveLogin,
    required this.onChangeCredentials,
  });

  final Driver driver;
  final bool busy;
  final bool superuser;
  final VoidCallback onSuspend;

  /// Opened for a driver who has no account. Null-op otherwise: the button is
  /// not shown at all.
  final VoidCallback onGiveLogin;

  /// Opened for a driver who already has an account, and only for a
  /// superuser — absent rather than disabled for a support admin, the same
  /// "absent beats disabled" call the Stock tab already makes.
  final VoidCallback onChangeCredentials;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final suspended = driver.status == DriverStatus.suspended;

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
            // The face a shop looks for at the counter. Initials until there
            // is a photo to put here.
            PersonAvatar(name: driver.name, size: 38),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    driver.name,
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                  Text(
                    [
                      driver.phone,
                      if (driver.email != null) driver.email!,
                      driver.status.label,
                      if (driver.vehicleMake != null ||
                          driver.vehicleModel != null)
                        [
                          driver.vehicleMake,
                          driver.vehicleModel,
                        ].whereType<String>().join(' ')
                      else if (driver.vehicleType != null)
                        driver.vehicleType!,
                      // A driver with no user id has been onboarded but cannot
                      // yet open the app — worth seeing before wondering why
                      // they never answer an offer.
                      if (driver.userId == null) 'never signed in',
                    ].join(' · '),
                    style: AppText.micro.copyWith(
                      color: suspended ? AppColors.error : palette.text2,
                    ),
                  ),
                ],
              ),
            ),
            // **The one that unsticks a driver nobody can explain.**
            //
            // A driver with no account sits offline forever — only they can
            // set themselves available — so they never reach dispatch while
            // looking healthy on this list. The row already says "never signed
            // in"; this is what does something about it.
            if (driver.userId == null)
              IconButton(
                tooltip: 'Give them a login',
                onPressed: busy ? null : onGiveLogin,
                icon: const Icon(
                  Icons.key_outlined,
                  size: 18,
                  color: AppColors.primary,
                ),
              )
            else if (superuser)
              IconButton(
                tooltip: 'Change their sign-in details',
                onPressed: busy ? null : onChangeCredentials,
                icon: Icon(Icons.edit_outlined, size: 18, color: palette.text2),
              ),
            IconButton(
              tooltip: suspended ? 'Reinstate' : 'Suspend',
              onPressed: busy
                  ? null
                  : () async {
                      // Reinstating is not asked about. It hands something
                      // back, and the person on the other end is already
                      // stopped — the cost of a mis-tap runs one way.
                      if (suspended) {
                        onSuspend();
                        return;
                      }
                      final go = await confirmAction(
                        context,
                        title: 'Suspend ${driver.name}?',
                        detail: driver.status == DriverStatus.busy
                            ? 'They are carrying an order right now. '
                                  'Suspending stops them being offered anything '
                                  'further; the job in their hands still has to '
                                  'be dealt with.'
                            : 'They stop being offered work immediately and '
                                  'cannot put themselves back on shift. Only an '
                                  'operator can undo it.',
                        confirmLabel: 'Suspend',
                      );
                      if (go) onSuspend();
                    },
              icon: Icon(
                suspended ? Icons.lock_open : Icons.block,
                size: 20,
                color: suspended ? AppColors.primary : palette.text2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Giving an existing driver a way in.
///
/// The same two fields the create form takes, and required for the same
/// reason: half a credential leaves the driver exactly as stuck as they were.
/// One application: who, what they drive, and the decision.
class _ApplicationRow extends StatelessWidget {
  const _ApplicationRow({
    required this.driver,
    required this.busy,
    required this.onApprove,
    required this.onReject,
  });

  final Driver driver;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final vehicle = [
      driver.vehicleColor,
      driver.vehicleMake,
      driver.vehicleModel,
    ].whereType<String>().join(' ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          children: [
            PersonAvatar(name: driver.name, size: 38),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    driver.name,
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                  Text(
                    [
                      driver.phone,
                      if (driver.email != null) driver.email!,
                      if (vehicle.isNotEmpty)
                        vehicle
                      else if (driver.vehicleType != null)
                        driver.vehicleType!.replaceAll('_', ' '),
                      if (driver.vehicleRegistration != null)
                        driver.vehicleRegistration!,
                    ].join(' · '),
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: busy ? null : onReject,
              child: Text(
                'Reject',
                style: AppText.label.copyWith(color: palette.text2),
              ),
            ),
            TextButton(
              onPressed: busy ? null : onApprove,
              child: Text(
                'Approve',
                style: AppText.label.copyWith(color: AppColors.primary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for the note a rejected driver reads. Pops with the note (possibly
/// empty), or null when cancelled.
class _RejectDialog extends StatefulWidget {
  const _RejectDialog({required this.name});

  final String name;

  @override
  State<_RejectDialog> createState() => _RejectDialogState();
}

class _RejectDialogState extends State<_RejectDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return AlertDialog(
      title: Text('Reject ${widget.name}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'They see your note in the driver app and can apply again.',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 12),
          AppInput(
            controller: _note,
            placeholder: 'Note for the driver (optional)',
            fill: palette.bg,
            autofocus: true,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_note.text.trim()),
          child: const Text('Reject'),
        ),
      ],
    );
  }
}

class _DriverLoginDialog extends StatefulWidget {
  const _DriverLoginDialog({required this.name});

  final String name;

  @override
  State<_DriverLoginDialog> createState() => _DriverLoginDialogState();
}

class _DriverLoginDialogState extends State<_DriverLoginDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    final email = _email.text.trim();
    final password = _password.text;

    final problem = switch (true) {
      _ when email.isEmpty => 'An email is needed to sign in with.',
      _ when !email.contains('@') =>
        'That does not look like an email address.',
      _ when password.length < 8 =>
        'A password of at least 8 characters is needed.',
      _ => null,
    };
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }

    Navigator.of(context).pop((email: email, password: password));
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return AlertDialog(
      backgroundColor: palette.card,
      title: Text(
        'Give ${widget.name} a login',
        style: AppText.bodyStrong.copyWith(color: palette.text),
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'They have no account, so they cannot go online and dispatch '
              'never sees them. This makes one.',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 12),
            AppInput(
              controller: _email,
              placeholder: 'Email',
              fill: palette.bg2,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 10),
            AppInput(
              controller: _password,
              placeholder: 'Password (at least 8 characters)',
              fill: palette.bg2,
              obscure: true,
            ),
            if (_problem != null) ...[
              const SizedBox(height: 10),
              Text(
                _problem!,
                style: AppText.micro.copyWith(color: AppColors.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Cancel',
            style: AppText.body.copyWith(color: palette.text2),
          ),
        ),
        AppButton(
          label: 'Create login',
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          onPressed: _submit,
        ),
      ],
    );
  }
}

/// Changing an existing login — the repair [_DriverLoginDialog] does not
/// cover, since /login refuses a driver who already has an account.
///
/// Both fields optional and independent: leaving one untouched keeps it as
/// it is, so fixing a typo'd email does not force a password reset in the
/// same breath, and resetting a forgotten password does not require
/// re-typing an email that was never wrong.
class _DriverCredentialsDialog extends StatefulWidget {
  const _DriverCredentialsDialog({required this.name, this.currentEmail});

  final String name;
  final String? currentEmail;

  @override
  State<_DriverCredentialsDialog> createState() =>
      _DriverCredentialsDialogState();
}

class _DriverCredentialsDialogState extends State<_DriverCredentialsDialog> {
  late final _email = TextEditingController(text: widget.currentEmail ?? '');
  final _password = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    final email = _email.text.trim();
    final password = _password.text;

    final emailChanged =
        email.isNotEmpty && email != (widget.currentEmail ?? '');
    final passwordChanged = password.isNotEmpty;

    final problem = switch (true) {
      _ when email.isNotEmpty && !email.contains('@') =>
        'That does not look like an email address.',
      _ when passwordChanged && password.length < 8 =>
        'A password of at least 8 characters is needed.',
      _ when !emailChanged && !passwordChanged =>
        'Change the email, the password, or both.',
      _ => null,
    };
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }

    Navigator.of(context).pop((
      email: emailChanged ? email : null,
      password: passwordChanged ? password : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return AlertDialog(
      backgroundColor: palette.card,
      title: Text(
        "Change ${widget.name}'s sign-in",
        style: AppText.bodyStrong.copyWith(color: palette.text),
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Leave a field as it is to keep it unchanged.',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 12),
            AppInput(
              controller: _email,
              placeholder: 'Email',
              fill: palette.bg2,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 10),
            AppInput(
              controller: _password,
              placeholder: 'New password (at least 8 characters)',
              fill: palette.bg2,
              obscure: true,
            ),
            if (_problem != null) ...[
              const SizedBox(height: 10),
              Text(
                _problem!,
                style: AppText.micro.copyWith(color: AppColors.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Cancel',
            style: AppText.body.copyWith(color: palette.text2),
          ),
        ),
        AppButton(
          label: 'Save',
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          onPressed: _submit,
        ),
      ],
    );
  }
}

// --- Orders -----------------------------------------------------------------

/// Every store's queue at once, read-only.
///
/// Deliberately not actionable: an admin moving somebody else's order between
/// statuses is a support action taken without standing in the kitchen, and the
/// shop's own screen is where that decision belongs.
class _OrdersPane extends StatelessWidget {
  const _OrdersPane({required this.state});

  final AdminState state;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (state.orders.isEmpty) {
      return Center(
        child: Text(
          'No orders.',
          style: AppText.label.copyWith(color: palette.text2),
        ),
      );
    }

    return ListView(
      children: [
        for (final order in state.orders) _AdminOrderRow(order: order),
        const SizedBox(height: 20),
      ],
    );
  }
}

class _AdminOrderRow extends StatelessWidget {
  const _AdminOrderRow({required this.order});

  final Order order;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.all(14),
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
                    '#${order.orderNumber} · ${order.storeName ?? 'store'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                  Text(
                    [
                      order.customerName,
                      order.fulfilmentType.replaceAll('_', ' '),
                      // markup_cents is already inside subtotal_cents. This is
                      // the platform's cut, not the store's takings, and it is
                      // the number an operator is here to see.
                      if (order.markupCents > 0)
                        'fee ${formatMoney(order.markupCents, order.currency)}',
                    ].join(' · '),
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  formatMoney(order.totalCents, order.currency),
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
                Text(
                  order.status.label,
                  style: AppText.micro.copyWith(color: colourFor(order.status)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: AppText.label.copyWith(color: palette.text),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: Icon(Icons.close, size: 18, color: palette.text2),
          ),
        ],
      ),
    );
  }
}

/// The floating "add" for a pane that creates things.
///
/// Extended rather than a bare plus: "onboard a store" and "add a driver" are
/// not actions anybody should have to guess from an icon, and there is room.
class _AddFab extends StatelessWidget {
  const _AddFab({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  /// What this pane creates, or null where it creates nothing.
  ///
  /// A single place that answers it, so the fab and the pane cannot disagree
  /// about whether there is something to add.
  static ({String label, IconData icon})? forPane(AdminPane pane) =>
      switch (pane) {
        AdminPane.stores => (
          label: 'Onboard a store',
          icon: Icons.add_business_outlined,
        ),
        // Drivers apply from Upskale Driver and are approved on the pane
        // itself; nobody is added from here.
        // Franchises keep their own button beside the sentence explaining what
        // a brand is for, which is where somebody meeting the idea will look.
        // Staff are added from a store, or from a person's own row here -
        // there is nothing to create in the abstract.
        AdminPane.brands || AdminPane.staff || AdminPane.drivers => null,
        AdminPane.dashboard || AdminPane.orders => null,
        // The stock pane floats its own, from inside StockPane, so that it can
        // be absent until a shop is picked.
        AdminPane.stock => null,
      };

  @override
  Widget build(BuildContext context) => FloatingActionButton.extended(
    onPressed: onPressed,
    backgroundColor: AppColors.primary,
    foregroundColor: Colors.black,
    icon: Icon(icon),
    label: Text(label),
  );
}
