import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/money.dart';
import '../../core/network/connection.dart';
import '../../core/pricing.dart';
import '../../core/providers.dart';
import '../../core/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../models/order.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/states.dart';
import '../../widgets/text_tabs.dart';
import '../cashback/airtime_screen.dart';
import '../cashback/cash_service.dart';
import '../cashback/cashback_screen.dart';
import '../cashback/till_topup_sheet.dart';
import '../auth/password_session.dart';
import '../printing/printer_setup.dart';
import '../printing/receipt_customiser.dart';
import '../printing/receipt_printer.dart';
import '../printing/receipt_settings.dart';
import 'cart_drawer.dart';
import 'checkout_controller.dart';
import 'checkout_sheet.dart';
import 'custom_charges.dart';
import 'item_sheet.dart';
import 'pos_controller.dart';
import 'product_search_drawer.dart';

/// The till — `pages/dashboard/POS.tsx` and the three panes it composes.
class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});

  @override
  ConsumerState<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends ConsumerState<PosScreen> {
  /// Which cash service is open over the till, if any.
  CashMode? _cash;

  /// Whether the Airtime section is open over the till.
  bool _airtimeOpen = false;

  /// Whether the till top-up sheet is open over the till.
  bool _toppingUp = false;

  /// Whether the receipt customiser is open over the till.

  /// Whether printer pairing is open over the till.
  bool _printersOpen = false;

  /// Whether the sign-in printer check is open over the till: every time
  /// somebody signs in at a till, once per session (printerPromptedForProvider).
  bool _printerCheck = false;

  /// Asks for the printer when a new session has signed in at this till.
  void _askForPrinterOnSignIn() {
    if (ref.read(appConfigProvider).deviceRole != DeviceRole.counter) return;
    final token = ref.read(passwordSessionProvider)?.token;
    if (token == null || ref.read(printerPromptedForProvider) == token) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ref.read(printerPromptedForProvider) == token) return;
      ref.read(printerPromptedForProvider.notifier).state = token;
      setState(() => _printerCheck = true);
    });
  }

  void _runTillAction(_TillAction action) {
    // The receipt layout is a route rather than a sheet: it is half an hour of
    // fiddling with a preview beside it, which is not a thing to do in a box
    // floating over a live till.
    if (action == _TillAction.receipt) {
      ReceiptCustomiser.open(context);
      return;
    }

    setState(() {
      switch (action) {
        case _TillAction.cashback:
          _cash = CashMode.cashback;
        case _TillAction.flash:
          _cash = CashMode.flash;
        case _TillAction.airtime:
          _airtimeOpen = true;
        case _TillAction.topUp:
          _toppingUp = true;
        case _TillAction.receipt:
          break;
        case _TillAction.printer:
          _printersOpen = true;
      }
    });
  }

  /// Prints a completed sale, when the till is set to do that.
  ///
  /// **Nothing here can fail the sale.** The money is in the drawer and the
  /// customer is waiting; a printer that is off or out of paper produces a line
  /// on the receipt sheet, which already has a Print button to try again with.
  ///
  /// A queued sale is skipped: it has no order yet, so there is no order
  /// number and no server-side total to print. It prints when it syncs, from
  /// the orders screen.
  Future<void> _autoPrint(SaleResult result) async {
    final settings = ref.read(receiptSettingsProvider);
    final order = result.order;
    if (!settings.autoPrint || !settings.canPrint || order == null) return;

    final problem = await ReceiptPrinter(settings).print(
      order,
      cashier: ref.read(rolesProvider).valueOrNull?.user.label,
      logoUrl: _currentLogoUrl(),
    );
    if (problem != null && mounted) {
      setState(() => _printProblem = problem);
    }
  }

  /// The current store's logo, if its record has already loaded — read
  /// rather than watched, since a print is a one-off action, not something
  /// that should rebuild this widget as the store query resolves.
  String? _currentLogoUrl() {
    final storeId = ref.read(activeStoreProvider)?.storeId;
    if (storeId == null) return null;
    return ref.read(storeDetailProvider(storeId)).valueOrNull?.logoUrl;
  }

  /// Prints the sale on screen, on request.
  ///
  /// The manual twin of [_autoPrint], and the way back from a printer that was
  /// off when the sale went through.
  Future<void> _printNow() async {
    final order = _lastSale?.order;
    if (order == null) return;

    setState(() => _printProblem = null);
    final problem = await ReceiptPrinter(ref.read(receiptSettingsProvider))
        .print(
          order,
          cashier: ref.read(rolesProvider).valueOrNull?.user.label,
          logoUrl: _currentLogoUrl(),
        );
    if (mounted) setState(() => _printProblem = problem);
  }

  /// What went wrong with the last print, shown on the receipt sheet.
  String? _printProblem;

  final _pages = PageController();

  /// Whether the item-search drawer is over the till.
  bool _searchOpen = false;

  Product? _choosing;
  bool _cartOpen = false;
  bool _checkoutOpen = false;
  SaleResult? _lastSale;

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    // A new cashier signing in (the session changes) asks for the printer.
    ref.watch(passwordSessionProvider);
    _askForPrinterOnSignIn();

    final membership = ref.watch(activeStoreProvider);
    if (membership == null) {
      return const EmptyState(
        title: 'No store selected',
        detail: 'Pick a store from the account screen to open its till.',
      );
    }

    final storeId = membership.storeId;
    final controller = ref.watch(posControllerProvider(storeId).notifier);
    final state = ref.watch(posControllerProvider(storeId));
    // Warmed here so it has resolved by the time a sale prints, rather than
    // being fetched for the first time on the critical path of a receipt.
    ref.watch(storeDetailProvider(storeId));

    // An order-total trigger fires on the food alone, before a tender is
    // even chosen — see TillBasket.chargesCents. Computed here, once, so
    // the floating checkout button and the cart drawer never show two
    // different totals for the same basket; checkout_sheet.dart adds its
    // own on top of the same food-only totalCents it always has, so this
    // must not also be added there.
    final charges =
        ref.watch(customChargesProvider(storeId)).valueOrNull ?? const [];
    final chargesCents = state.active.chargesCents(
      charges,
      paymentMethod: null,
      itemsSubtotalCents: state.activeSubtotal,
    );

    if (state.loading && state.menu == null) return const Loading();
    if (state.error != null && state.menu == null) {
      return ErrorState(error: state.error!, onRetry: controller.load);
    }

    return Stack(
      children: [
        PageView(
          controller: _pages,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            _CategoriesPane(
              state: state,
              controller: controller,
              onAction: _runTillAction,
              onSearch: () => setState(() => _searchOpen = true),
              onOpen: (id) {
                controller.openCategory(id);
                _slideTo(1);
              },
            ),
            _ProductsPane(
              state: state,
              onRefresh: controller.load,
              onBack: () {
                _slideTo(0);
                controller.openCategory(null);
              },
              onPick: (product) => setState(() => _choosing = product),
            ),
          ],
        ),

        // Above BOTH panes, not just the category grid.
        //
        // The moment somebody most wants the checkout is straight after adding
        // the last item, and that happens on the products pane. Putting it on
        // the grid alone would mean going back a screen to pay.
        Positioned(
          right: 16,
          bottom: 16,
          child: _CheckoutButton(
            basketName: state.activeName,
            itemCount: state.active.itemCount,
            totalCents:
                state.activeSubtotal +
                state.active.servicesCents +
                chargesCents,
            currency: state.currency,
            onTap: () => setState(() => _cartOpen = true),
          ),
        ),

        CartDrawer(
          open: _cartOpen,
          basket: state.active,
          currency: state.currency,
          chargesCents: chargesCents,
          onDismiss: () => setState(() => _cartOpen = false),
          onQuantity: controller.setQuantity,
          onRemove: controller.removeLine,
          onRemoveService: controller.removeService,
          onCheckout: () => setState(() {
            _cartOpen = false;
            _checkoutOpen = true;
          }),
        ),

        // Over the till, closing back onto it. Picking here does exactly what
        // a tap on the grid does — the options sheet opens next — so an item
        // with sizes or extras is not quietly rung up without them.
        if (_searchOpen)
          ProductSearchDrawer(
            storeId: storeId,
            onDismiss: () => setState(() => _searchOpen = false),
            onPick: (product) => setState(() {
              _searchOpen = false;
              _choosing = product;
            }),
          ),

        if (_choosing != null)
          ItemSheet(
            product: _choosing!,
            currency: state.currency,
            onDismiss: () => setState(() => _choosing = null),
            onAdd: (quantity, selected, note) {
              controller.addLine(_choosing!, quantity, selected, note: note);
              _slideTo(0);
              setState(() {
                _choosing = null;
                _cartOpen = true;
              });
            },
          ),

        if (_checkoutOpen)
          CheckoutSheet(
            storeId: storeId,
            basket: state.active,
            totalCents: state.activeSubtotal,
            currency: state.currency,
            onDismiss: () => setState(() => _checkoutOpen = false),
            onFulfilment: controller.setFulfilment,
            onToggleCharge: controller.setCustomCharge,
            onSold: (result) {
              controller.closeActive();
              setState(() {
                _checkoutOpen = false;
                _lastSale = result;
              });
              _autoPrint(result);
            },
          ),

        if (_lastSale != null)
          _SaleReceipt(
            result: _lastSale!,
            currency: state.currency,
            problem: _printProblem,
            onPrint: _lastSale!.order == null ? null : () => _printNow(),
            onDismiss: () => setState(() {
              _lastSale = null;
              _printProblem = null;
            }),
          ),

        // **Cashback and Flash live on the till now, not in the rail.**
        //
        // Neither is a place you go: both are things you do while somebody is
        // standing at the counter, usually in the same breath as a sale. As
        // rail destinations they were two of the eight icons a cashier had to
        // learn, for services used a few times a day, and reaching one meant
        // leaving the basket you were part-way through - which the till holds,
        // but which reads as losing it.
        //
        // A sheet over the till instead: the basket stays where it was and the
        // way out is the scrim.
        if (_cash != null)
          AppModal(
            open: true,
            // **Not scrollable, because the keypad lays itself out.**
            //
            // AppModal wraps its child in a SingleChildScrollView by default,
            // which hands it unbounded height - and CashbackScreen is built
            // from Spacer, Flexible and Expanded, every one of which needs a
            // bounded one. With no height to divide up the column collapsed to
            // nothing and the modal rendered as a dark screen with a keypad in
            // it that was zero pixels tall.
            scroll: false,
            onDismiss: () => setState(() => _cash = null),
            child: CashbackScreen(
              mode: _cash!,
              onAdded: () => setState(() {
                _cash = null;
                _cartOpen = true;
              }),
            ),
          ),

        // Same non-scrollable shape as the cash service sheet above, and the
        // same reason: AirtimeScreen lays its grids out from Expanded.
        if (_airtimeOpen)
          AppModal(
            open: true,
            scroll: false,
            onDismiss: () => setState(() => _airtimeOpen = false),
            child: AirtimeScreen(
              onAdded: () => setState(() {
                _airtimeOpen = false;
                _cartOpen = true;
              }),
            ),
          ),

        // Same non-scrollable shape as the cash service sheet above, and the
        // same reason: TillTopUpSheet lays its keypad out from Flexible.
        if (_toppingUp)
          AppModal(
            open: true,
            scroll: false,
            onDismiss: () => setState(() => _toppingUp = false),
            child: TillTopUpSheet(currency: state.currency),
          ),

        // Here rather than in Admin: the printer is paired to THIS tablet, so
        // both settings belong where the device is - which is also where
        // order_detail has been telling people to look for them.
        if (_printersOpen)
          AppModal(
            open: true,
            onDismiss: () => setState(() => _printersOpen = false),
            child: const SizedBox(height: 560, child: PrinterSetup()),
          ),

        // At a till sign-in: which printer this shift prints to, the
        // remembered one already chosen.
        if (_printerCheck)
          AppSheet(
            open: true,
            onDismiss: () => setState(() => _printerCheck = false),
            child: PrinterSetup(
              onContinue: () => setState(() => _printerCheck = false),
            ),
          ),
      ],
    );
  }
}

/// What the till's settings menu offers.
///
/// Cashback and Flash sit beside the printer settings because of what the four
/// have in common from the counter: each is reached for occasionally, none is
/// part of ringing up the sale in front of you, and none earns permanent space
/// on the screen where that happens.
enum _TillAction {
  cashback,
  flash,
  airtime,
  topUp,
  receipt,
  printer;

  String get label => switch (this) {
    cashback => 'Cashback',
    flash => 'Flash',
    airtime => 'Airtime',
    topUp => 'Top up till',
    receipt => 'Receipt layout',
    printer => 'Printer',
  };

  IconData get icon => switch (this) {
    cashback => Icons.account_balance_wallet_outlined,
    flash => Icons.bolt,
    airtime => Icons.sim_card_outlined,
    topUp => Icons.add_card,
    receipt => Icons.receipt_long_outlined,
    printer => Icons.print_outlined,
  };
}

class _CategoriesPane extends ConsumerWidget {
  const _CategoriesPane({
    required this.state,
    required this.controller,
    required this.onOpen,
    required this.onAction,
    required this.onSearch,
  });

  final PosState state;
  final PosController controller;
  final ValueChanged<String> onOpen;

  /// Handles whichever entry of the till menu was chosen.
  final ValueChanged<_TillAction> onAction;

  /// Opens the search drawer.
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final r = Responsive.of(context);
    final menu = state.menu!;
    final pending = ref.watch(pendingSalesProvider).valueOrNull ?? 0;
    final drawer = ref.watch(cashDrawerProvider);

    // "Top up till" changes the count itself, so it is the one till menu
    // entry that has to be someone other than the person being checked
    // against it — see till_topup_sheet.dart's own doc comment. isOwner is
    // not server-enforced (see roles.dart), but nothing security-sensitive
    // sits behind this local, device-only figure either.
    final membership = ref.watch(activeStoreProvider);
    final canTopUp =
        (membership?.isOwner ?? false) ||
        (ref.watch(rolesProvider).valueOrNull?.admin?.isSuperuser ?? false);

    final categories = [...menu.categories.where((c) => c.products.isNotEmpty)];

    return Stack(
      children: [
        Container(
          decoration: BoxDecoration(
            color: palette.bg,
            borderRadius: BorderRadius.circular(25),
          ),
          child: Column(
            children: [
              // The parked-sale tabs are the header now. The store's name was
              // above them and is gone: the rail already says where you are,
              // and a name repeated at the top of every screen is a line of
              // furniture rather than information.
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: _BasketTabs(state: state, controller: controller),
                    ),
                    // Only when there is something to say. A green tick
                    // permanently on a working till is furniture; the state
                    // worth a pixel is the one somebody has to act on.
                    if (ref.watch(connectionProvider).isOffline) ...[
                      const _OfflineBadge(),
                      const SizedBox(width: 8),
                    ],
                    if (pending > 0) ...[
                      _PendingBadge(count: pending),
                      const SizedBox(width: 10),
                    ],
                    // The till's cash count, visible at all times rather
                    // than only inside the Cashback/Flash sheet — this is
                    // the number a cash-up is supposed to match.
                    _DrawerBadge(cents: drawer.cents, currency: state.currency),
                    const SizedBox(width: 10),
                    // **One menu, not three bare glyphs.**
                    //
                    // These were separate icon buttons: a wallet, a lightning
                    // bolt and a receipt, unlabelled, in the corner of a till.
                    // They rendered correctly and still could not be found - a
                    // bolt means "Flash" only to somebody who already knows,
                    // and the tooltip that would have said so needs a hover a
                    // touchscreen has no way to give.
                    //
                    // A menu costs one tap and names every entry.
                    // **An icon, not a box.** A permanent search field spent
                    // 190px of the row a cashier looks at every sale on
                    // something used a few times a day, and typing in it moved
                    // the grid underneath. The drawer it opens is where the
                    // searching happens now.
                    IconButton(
                      onPressed: onSearch,
                      tooltip: 'Find an item',
                      icon: Icon(Icons.search, size: 22, color: palette.text2),
                    ),
                    PopupMenuButton<_TillAction>(
                      tooltip: 'Till settings',
                      position: PopupMenuPosition.under,
                      icon: Icon(Icons.tune, size: 20, color: palette.text2),
                      onSelected: onAction,
                      itemBuilder: (context) => [
                        for (final action in _TillAction.values)
                          if (action != _TillAction.topUp || canTopUp)
                            PopupMenuItem(
                              value: action,
                              child: Row(
                                children: [
                                  Icon(action.icon, size: 18),
                                  const SizedBox(width: 10),
                                  Text(action.label),
                                ],
                              ),
                            ),
                      ],
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
              Expanded(
                // A menu edited from the web dashboard, a brand sync or
                // another till only ever reaches this screen through the SSE
                // nudge in PosController — and that connection can go quiet
                // without anything visibly failing. This is the manual way
                // out, alongside the automatic recovery a resumed app now
                // also tries.
                child: RefreshIndicator(
                  onRefresh: controller.load,
                  child: categories.isEmpty
                      // Still scrollable with nothing in it, so the pull
                      // gesture works on an empty menu too — RefreshIndicator
                      // only fires over a scrollable child.
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            EmptyState(
                              title: 'Nothing to sell',
                              detail: 'Add items from the Menu screen first.',
                            ),
                          ],
                        )
                      : GridView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          // Room at the bottom for the floating checkout, so
                          // the last row of a full grid is not sitting
                          // underneath it.
                          padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            // A tablet turned landscape has the width to spare
                            // for a fourth column; upright, or on a phone, the
                            // old counts still fit an image card comfortably.
                            crossAxisCount: r.isTablet && r.isLandscape
                                ? r.pick(4, 5)
                                : r.pick(2, 3),
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                            // Tall enough for an image over a title, not just
                            // a line of text — the old wide/short ratio suited
                            // an icon beside a name, not a picture above one.
                            childAspectRatio: r.pick(0.95, 0.85),
                          ),
                          itemCount: categories.length,
                          itemBuilder: (context, index) {
                            final entry = categories[index];
                            return HighlightTile(
                              onTap: () => onOpen(entry.category.id),
                              radius: 15,
                              padding: EdgeInsets.zero,
                              child: _CategoryTile(entry: entry),
                            );
                          },
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A rectangle, not a pill — the only one in the app, because it is the only
/// control that floats over content and has to read as a distinct surface
/// rather than as another green lozenge in a row of them.
class _CheckoutButton extends StatelessWidget {
  const _CheckoutButton({
    required this.basketName,
    required this.itemCount,
    required this.totalCents,
    required this.currency,
    required this.onTap,
  });

  final String basketName;
  final int itemCount;
  final int totalCents;
  final String currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // final palette = AppPalette.of(context);
    final empty = itemCount == 0;

    return Material(
      color: Colors.transparent,
      // A shadow, because it is the one thing genuinely floating above the
      // page and needs to look it.
      elevation: 8,
      shadowColor: Colors.black54,
      borderRadius: BorderRadius.circular(12),
      child: HighlightTile(
        onTap: empty ? null : onTap,
        radius: 12,
        color: empty ? AppColors.secondary : AppColors.primary,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppIcon(AppIcons.cart, size: 22, color: AppColors.darkBg2),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  empty ? 'Empty' : formatMoney(totalCents, currency),
                  style: AppText.bodyStrong.copyWith(color: AppColors.darkBg2),
                ),
                Text(
                  empty
                      ? basketName
                      : '$itemCount item${itemCount == 1 ? '' : 's'} · $basketName',
                  style: AppText.micro.copyWith(color: AppColors.darkBg2),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The parked-sale tabs, and the button that opens another.
class _BasketTabs extends StatelessWidget {
  const _BasketTabs({required this.state, required this.controller});

  final PosState state;
  final PosController controller;

  @override
  Widget build(BuildContext context) {
    // Open baskets are tabs — three customers at the counter at once, and you
    // are moving between them — so they read as tabs rather than as a row of
    // filled lozenges that looks like a set of choices.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: TextTabs<String>(
        tabs: state.names,
        active: state.activeName,
        label: (name) => name,
        badge: (name) => state.baskets[name]?.itemCount,
        onSelect: controller.switchBasket,
        scrollable: true,
        trailing: IconButton(
          tooltip: 'Another basket',
          onPressed: controller.newBasket,
          icon: const Icon(Icons.add, color: AppColors.primary),
        ),
      ),
    );
  }
}

/// The till cannot reach the server.
///
/// **Says what still works, not just what is broken.** A cashier seeing a
/// warning on a till mid-queue needs to know in one glance whether to keep
/// serving, and the answer here is yes: sales are written to the device and go
/// out by themselves when the line comes back. Without that sentence somebody
/// stops taking orders, which is the expensive mistake.
class _OfflineBadge extends StatelessWidget {
  const _OfflineBadge();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'No connection. Sales are saved here and sent when it returns.',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: _amber.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: _amber.withValues(alpha: 0.5)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 15, color: _amber),
            SizedBox(width: 6),
            Text('Offline', style: TextStyle(fontSize: 11, color: _amber)),
          ],
        ),
      ),
    );
  }

  /// Amber, not red. Being off the network is a condition to work around, not
  /// a fault - the till keeps taking money either way, and red here would say
  /// the opposite.
  static const _amber = Color(0xFFFFB300);
}

class _PendingBadge extends ConsumerWidget {
  const _PendingBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    return HighlightTile(
      // Tapping tries again. A count that only goes down when the network
      // decides to come back leaves nothing for an anxious cashier to do.
      onTap: () async {
        final result = await ref.read(checkoutControllerProvider).retry();
        if (!context.mounted) return;
        showToast(
          context,
          result.isComplete
              ? 'All sales sent.'
              : result.needsAttention
              ? 'A sale needs attention: ${result.reason?.displayMessage}'
              : 'Still no connection. They are safe here.',
          isError: result.needsAttention,
        );
      },
      radius: AppButton.defaultRadius,
      color: AppColors.error,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Text(
        '$count unsent',
        style: AppText.micro.copyWith(color: palette.text),
      ),
    );
  }
}

/// The till's current cash count, always on screen rather than only inside
/// the Cashback/Flash sheet — see `cash_service.dart`'s `CashDrawerController`
/// for what moves it.
class _DrawerBadge extends StatelessWidget {
  const _DrawerBadge({required this.cents, required this.currency});

  final int cents;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return HighlightTile(
      radius: AppButton.defaultRadius,
      color: palette.bg2,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.payments_outlined, size: 14, color: palette.text2),
          const SizedBox(width: 6),
          Text(
            formatMoney(cents, currency),
            style: AppText.micro.copyWith(color: palette.text2),
          ),
        ],
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.entry});

  final MenuCategory entry;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    // Image over name, not an icon beside it — a picture a cashier
    // recognises at a glance beats a name they have to read across a
    // counter, which is the whole reason this changed from a row to a card.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _TileImage(
            url: entry.category.imageUrl,
            fallback: const Opacity(
              opacity: 0.3,
              child: AppIcon(AppIcons.folder, size: 28),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
          child: Column(
            children: [
              Text(
                entry.category.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
              Text(
                '${entry.products.length} item${entry.products.length == 1 ? '' : 's'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppText.label.copyWith(color: palette.text2),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A product or category picture, or a fallback glyph when there is none —
/// used by both till tiles so the image-or-icon logic exists exactly once.
class _TileImage extends StatelessWidget {
  const _TileImage({required this.url, required this.fallback});

  final String? url;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final url = this.url;

    // Only the top corners: the tile itself has no padding any more, so this
    // sits flush against its top, left and right edges and has to follow the
    // card's own rounding there. The bottom edge meets the title underneath,
    // inside the card, where a rounded corner would look like a stray notch.
    return ClipRRect(
      borderRadius: const BorderRadius.only(
        topLeft: Radius.circular(15),
        topRight: Radius.circular(15),
      ),
      child: Container(
        color: palette.bg2,
        alignment: Alignment.center,
        width: double.infinity,
        height: double.infinity,
        child: url == null || url.isEmpty
            ? fallback
            : Image.network(
                url,
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                errorBuilder: (context, error, stackTrace) => fallback,
              ),
      ),
    );
  }
}

class _ProductsPane extends StatelessWidget {
  const _ProductsPane({
    required this.state,
    required this.onRefresh,
    required this.onBack,
    required this.onPick,
  });

  final PosState state;

  /// Pull-to-refresh — see _CategoriesPane's identical field for why this
  /// screen needs a manual way out of a silently-dropped SSE connection.
  final Future<void> Function() onRefresh;

  final VoidCallback onBack;
  final ValueChanged<Product> onPick;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final r = Responsive.of(context);

    final products = state.openProducts;

    return Container(
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(25),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 15, 10, 10),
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
          Expanded(
            child: RefreshIndicator(
              onRefresh: onRefresh,
              child: products.isEmpty
                  // Still scrollable with nothing in it, so the pull gesture
                  // works on an empty category too — RefreshIndicator only
                  // fires over a scrollable child.
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        EmptyState(
                          title: 'Nothing here',
                          detail: 'This section has no items yet.',
                        ),
                      ],
                    )
                  : GridView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(8),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: r.isTablet && r.isLandscape
                            ? r.pick(4, 5)
                            : r.pick(2, 3),
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        // Same ratio on phone and tablet: an image-over-title
                        // card wants roughly this shape regardless of column
                        // count, unlike the old wide text row.
                        childAspectRatio: 0.85,
                      ),
                      itemCount: products.length,
                      itemBuilder: (context, index) => _ProductTile(
                        product: products[index],
                        currency: state.currency,
                        onTap: () => onPick(products[index]),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile({
    required this.product,
    required this.currency,
    required this.onTap,
  });

  final Product product;
  final String currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final available = product.isAvailable;

    return Opacity(
      opacity: available ? 1 : 0.45,
      child: HighlightTile(
        // A sold-out item is shown and NOT sellable. Hiding it would leave a
        // cashier hunting for something that is simply out, and telling them
        // so is faster than letting them find out at the checkout.
        onTap: available ? onTap : null,
        radius: 15,
        padding: EdgeInsets.zero,
        border: available ? null : Border.all(color: AppColors.error, width: 2),
        // Image over name over price — a picture a cashier recognises at a
        // glance beats reading a name across a busy counter.
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _TileImage(
                url: product.imageUrl,
                fallback: Icon(
                  Icons.fastfood_outlined,
                  size: 30,
                  color: palette.text2,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
              child: Column(
                children: [
                  Text(
                    product.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                  Text(
                    available
                        ? product.hasRequiredOptions && product.priceCents == 0
                              // The reference's "Choose Options" — an item
                              // whose price only exists once the questions
                              // are answered.
                              ? 'Choose options'
                              // Priced at what the merchant charges: a till
                              // sale is zero-rated, and this is the same rule
                              // the server applies when it recomputes the
                              // total.
                              : formatMoney(
                                  unitPriceCents(product, OrderChannel.pos),
                                  currency,
                                )
                        : 'Sold out',
                    textAlign: TextAlign.center,
                    style: AppText.bodyStrong.copyWith(
                      color: available ? palette.text : AppColors.error,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What happened to the sale that was just rung up.
class _SaleReceipt extends StatelessWidget {
  const _SaleReceipt({
    required this.result,
    required this.currency,
    required this.onDismiss,
    this.onPrint,
    this.problem,
  });

  final SaleResult result;
  final String currency;
  final VoidCallback onDismiss;

  /// Null for a queued sale, which has no order number to print yet.
  final VoidCallback? onPrint;

  /// What the last print attempt said, if it failed.
  final String? problem;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final order = result.order;

    return AppModal(
      open: true,
      onDismiss: onDismiss,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            result.isQueued ? 'Saved on this till' : 'Sale complete',
            textAlign: TextAlign.center,
            style: AppText.title.copyWith(color: palette.text),
          ),
          const SizedBox(height: 10),
          Text(
            formatMoney(order?.totalCents ?? result.localTotalCents, currency),
            textAlign: TextAlign.center,
            style: AppText.title.copyWith(color: palette.text),
          ),

          if (order != null) ...[
            const SizedBox(height: 8),
            Text(
              order.orderNumber,
              textAlign: TextAlign.center,
              style: AppText.label.copyWith(color: palette.text2),
            ),
          ],

          if (result.totalChanged) ...[
            const SizedBox(height: 15),
            const Rule(),
            const SizedBox(height: 15),
            // **The server is authoritative on money.** A sale priced against
            // a stale catalogue comes back different, and the till has already
            // said a number out loud — so the difference is shown rather than
            // swallowed.
            Text(
              'The server priced this at '
              '${formatMoney(order!.totalCents, currency)}, not '
              '${formatMoney(result.localTotalCents, currency)}. '
              '${result.differenceCents > 0 ? "Collect" : "Refund"} '
              '${formatMoney(result.differenceCents.abs(), currency)}.',
              style: AppText.body.copyWith(color: AppColors.error),
            ),
          ],

          if (result.isQueued) ...[
            const SizedBox(height: 15),
            Text(
              result.error?.displayMessage ?? 'No connection to the server.',
              textAlign: TextAlign.center,
              style: AppText.label.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 6),
            Text(
              'It is stored on this device and will be sent when the '
              'connection comes back. The total may change when it does.',
              textAlign: TextAlign.center,
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          ],

          const SizedBox(height: 20),
          if (problem != null) ...[
            Text(
              problem!,
              textAlign: TextAlign.center,
              style: AppText.micro.copyWith(color: AppColors.error),
            ),
            const SizedBox(height: 8),
          ],

          // Always offered, whether or not the till prints automatically: a
          // customer who asks for a receipt after the fact, and the way back
          // from a printer that was off when the sale went through.
          if (onPrint != null) ...[
            AppButton(
              label: 'Print receipt',
              icon: Icons.print_outlined,
              color: AppColors.secondary,
              expand: true,
              onPressed: onPrint,
              padding: const EdgeInsets.symmetric(vertical: 13),
            ),
            const SizedBox(height: 8),
          ],

          AppButton(
            label: 'Next customer',
            onPressed: onDismiss,
            expand: true,
            padding: const EdgeInsets.symmetric(vertical: 15),
          ),
        ],
      ),
    );
  }
}
