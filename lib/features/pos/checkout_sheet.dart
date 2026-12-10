import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/cart.dart';
import '../../models/catalogue.dart';
import '../../models/order.dart';
import '../../models/pos_order.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../cashback/cash_service.dart';
import 'cash_payment_sheet.dart';
import 'checkout_controller.dart';
import 'custom_charges.dart';
import 'split_payment_sheet.dart';

/// Manually adds or removes one custom charge on the active basket. Never
/// called for a charge currently matching its own trigger — see
/// PosController.setCustomCharge, the only implementation, and
/// _ChargeChip, which does not offer a tap for one of those.
typedef CustomChargeToggle = void Function(
  String chargeId, {
  required bool checked,
});

/// Take the money — `pages/dashboard/CheckoutHandler.tsx`.
///
/// Three chips for how the food leaves, four for how it is paid for, and a
/// keypad when the answer is "some of each". The reference's on-screen keypad
/// is kept rather than replaced with a text field on purpose: a till is a
/// touchscreen on a counter, often behind a screen protector, and a 12-key
/// grid is hit accurately in a way a numeric keyboard's row of small keys is
/// not.
class CheckoutSheet extends ConsumerStatefulWidget {
  const CheckoutSheet({
    super.key,
    required this.storeId,
    required this.basket,
    required this.totalCents,
    required this.currency,
    required this.onDismiss,
    required this.onFulfilment,
    required this.onToggleCharge,
    required this.onSold,
  });

  final String storeId;
  final TillBasket basket;

  /// The basket's own total — food and options only, never a charge. See
  /// _grandTotalCents for what actually gets tendered and sent.
  final int totalCents;
  final String currency;
  final VoidCallback onDismiss;
  final ValueChanged<String> onFulfilment;
  final CustomChargeToggle onToggleCharge;

  /// Called once the sale is recorded — queued or sent.
  final void Function(SaleResult result) onSold;

  @override
  ConsumerState<CheckoutSheet> createState() => _CheckoutSheetState();
}

class _CheckoutSheetState extends ConsumerState<CheckoutSheet> {
  /// cash | card | transfer | split
  String _method = 'card';

  /// The store's enabled custom charges, refreshed from [customChargesProvider]
  /// on every build and held here so event handlers (_submit, the toggle
  /// callback) can read the same list a plain getter cannot fetch from —
  /// [ref.watch] belongs to build, not to a tap handler. Keeps the last known
  /// list while a reload is in flight, the same "stale beats blank" choice
  /// the rest of this app makes for a failed refresh.
  List<CustomCharge> _charges = const [];

  /// Where a delivery is going. Only read when the basket says delivery.
  final _addressLine = TextEditingController();
  final _addressCity = TextEditingController();

  /// What a cash customer handed over, as the operator typed it on
  /// [CashPaymentSheet]'s own keypad, so the till can say what change is
  /// owed instead of leaving a cashier to work it out. Empty means "exact
  /// amount" — the till's long-standing default — not zero: see _tender.
  String _cashTyped = '';

  /// Which field the keypad is typing into, while splitting.
  String _keypadField = 'cash';

  /// What has been typed per method, as the operator typed it.
  final _typed = <String, String>{'cash': '', 'card': '', 'transfer': ''};

  /// Whether the split sheet is on top. Its own surface, because a keypad
  /// under three amount rows and a row of chips is a keypad nobody can hit.
  bool _splitOpen = false;

  /// Whether the cash keypad sheet is on top — see CashPaymentSheet.
  bool _cashOpen = false;

  bool _working = false;
  String? _error;

  /// What a typed cash amount comes to, or null on an empty field — the
  /// "take the exact amount" default, not a request for zero cash. Purely
  /// a cashier aid: see _changeCents. It never reaches [_tender] — what the
  /// order records as paid is always the sale total, never what physically
  /// changed hands, the same way [Tender.covers] already treats "over" as
  /// change for the drawer to handle rather than the order.
  int? get _cashReceivedCents {
    return _cashTyped.isEmpty ? null : parseAmountToCents(_cashTyped);
  }

  /// Change owed on a cash sale, or null while nothing has been typed —
  /// there is nothing to report yet, not a change of zero.
  int? get _changeCents {
    final received = _cashReceivedCents;
    if (received == null) return null;
    return received - _grandTotalCents;
  }

  /// Whether a typed cash amount is short of the total — the one thing
  /// about it worth blocking on. Anything else (nothing typed, or typed
  /// enough) proceeds exactly as a cash sale always has.
  bool get _cashInsufficient {
    final change = _changeCents;
    return change != null && change < 0;
  }

  Tender get _tender {
    if (_method != 'split') {
      final total = _grandTotalCents;
      return Tender(
        cashCents: _method == 'cash' ? total : 0,
        cardCents: _method == 'card' ? total : 0,
        transferCents: _method == 'transfer' ? total : 0,
      );
    }
    return Tender(
      cashCents: parseAmountToCents(_typed['cash'] ?? ''),
      cardCents: parseAmountToCents(_typed['card'] ?? ''),
      transferCents: parseAmountToCents(_typed['transfer'] ?? ''),
    );
  }

  /// The wire-form payment method a charge's trigger should be judged
  /// against, before there is a real order to ask the server about.
  ///
  /// For split, this reads only what has actually been typed so far — never
  /// [_grandTotalCents] — which is what keeps this and [_tender] from
  /// depending on each other: a non-split total already knows its method
  /// from [_method] alone, and a split total is unaffected by any charge
  /// until the split amounts themselves are entered.
  String get _previewPaymentMethod {
    if (_method == 'split') return _tender.dominantMethod;
    return switch (_method) {
      'cash' => 'cash',
      'card' => 'card',
      'transfer' => 'mobile_money',
      _ => 'cash',
    };
  }

  /// Whether c would apply itself without anybody touching it — the same
  /// [CustomCharge.triggerMatches] preview the admin panel's trigger picker
  /// is configuring. [widget.totalCents], not [_grandTotalCents]: an
  /// order_total_below trigger is judged against the food alone, exactly
  /// like the server judges it — see applyCustomCharges.
  bool _chargeMatches(CustomCharge c) => c.triggerMatches(
    paymentMethod: _previewPaymentMethod,
    itemsSubtotalCents: widget.totalCents,
    fulfilmentType: widget.basket.fulfilmentType,
    productIds: widget.basket.lines
        .map((line) => line.product.id)
        .toList(growable: false),
  );

  /// Whether c is checked right now: a cashier's own manual addition, or
  /// whatever its trigger currently says. No exclusion branch — a matching
  /// trigger cannot be turned back off, see _ChargeChip.
  bool _isChargeChecked(CustomCharge c) =>
      widget.basket.selectedCustomChargeIds.contains(c.id) || _chargeMatches(c);

  /// What is actually being charged: the basket plus every checked charge.
  /// This, not [widget.totalCents], is what the tender must cover and what
  /// gets shown as the amount due — a cashier tendering exactly the food
  /// price must see why they are short, not be told so with nothing on
  /// screen to explain it.
  ///
  /// Delegates to [TillBasket.chargesCents] — the same total the till's
  /// own running total (cart_drawer.dart) previews before checkout is even
  /// open, so the two never disagree about what a basket is about to cost.
  int _chargesTotalCents() => widget.basket.chargesCents(
    _charges,
    paymentMethod: _previewPaymentMethod,
    itemsSubtotalCents: widget.totalCents,
  );

  int _chargeFeeCents(CustomCharge charge) {
    final amounts = widget.basket.chargesByIdCents(
      _charges,
      paymentMethod: _previewPaymentMethod,
      itemsSubtotalCents: widget.totalCents,
    );
    final applied = amounts[charge.id];
    if (applied != null) return applied;

    var fee = charge.feeFor(widget.totalCents);
    if (fee < 0) {
      final alreadyDiscounted = amounts.values
          .where((amount) => amount < 0)
          .fold<int>(0, (sum, amount) => sum - amount);
      final remaining = widget.totalCents - alreadyDiscounted;
      if (remaining <= 0) return 0;
      if (fee < -remaining) fee = -remaining;
    }
    return fee;
  }

  /// Disabled charges are never shown, never auto-applied, and never
  /// checked here — [customChargesProvider] returns every charge a store
  /// has configured, enabled or not, and this is the one place that narrows
  /// that down to what a till sale may actually use.
  List<CustomCharge> get _enabledCharges =>
      _charges.where((c) => c.enabled).toList(growable: false);

  /// What actually belongs in the chip row right now: a manual charge is
  /// always there for a cashier to add by hand, but an auto-triggered one
  /// only appears once its own condition holds — see _chargeMatches. Before
  /// that it stays out of sight entirely rather than sitting there as a
  /// toggle nobody asked for and nothing is currently charging.
  List<CustomCharge> get _visibleCharges => _enabledCharges
      .where((c) => c.isManual || _chargeMatches(c))
      .toList(growable: false);

  /// The basket's items, its services (cash back, airtime) and every charge.
  int get _grandTotalCents =>
      widget.totalCents + widget.basket.servicesCents + _chargesTotalCents();

  void _key(String key) {
    setState(() {
      var value = _typed[_keypadField] ?? '';
      if (key == 'x') {
        value = value.isEmpty ? '' : value.substring(0, value.length - 1);
      } else if (key == '.') {
        if (!value.contains('.')) value += '.';
      } else {
        value += key;
      }
      _typed[_keypadField] = value;
    });
  }

  /// [CashPaymentSheet]'s own keypad — the same accumulation rules as [_key],
  /// just against a single value rather than one of three.
  void _cashKey(String key) {
    setState(() {
      var value = _cashTyped;
      if (key == 'x') {
        value = value.isEmpty ? '' : value.substring(0, value.length - 1);
      } else if (key == '.') {
        if (!value.contains('.')) value += '.';
      } else {
        value += key;
      }
      _cashTyped = value;
    });
  }

  /// Which button is spinning, so only the pressed one shows it.
  bool? _handedOver;

  Future<void> _submit({required bool handedOver}) async {
    final tender = _tender;
    final grandTotal = _grandTotalCents;

    // The drawer and the order must agree. A split that does not add up is the
    // one arithmetic mistake a till can make that nobody notices until the
    // cashout is short. Checked against the grand total, charges included —
    // a cashier tendering exactly the food price is short by the surcharge,
    // not by nothing.
    if (!tender.covers(grandTotal)) {
      setState(
        () => _error = tender.totalCents < grandTotal
            ? 'Short by ${formatMoney(grandTotal - tender.totalCents, widget.currency)}'
            : 'Over by ${formatMoney(tender.totalCents - grandTotal, widget.currency)}',
      );
      return;
    }

    // Backstop for the same check _actionButtons already disables on —
    // belt and suspenders, the same as SplitPaymentSheet's own disabled
    // state and this method's covers() check above both standing guard.
    if (_cashInsufficient) {
      setState(
        () =>
            _error = 'Short by ${formatMoney(-_changeCents!, widget.currency)}',
      );
      return;
    }

    // Cash back leaves the drawer at this moment, so the drawer must hold it.
    final cashback = widget.basket.cashbackCents;
    final drawer = ref.read(cashDrawerProvider).cents;
    if (cashback > drawer) {
      setState(
        () => _error =
            'Only ${formatMoney(drawer, widget.currency)} in the drawer for '
            '${formatMoney(cashback, widget.currency)} cash back.',
      );
      return;
    }

    // Caught here rather than at the server: a till that has already taken
    // the money and then fails on a missing field is a till with a customer
    // standing at it.
    final delivery = _deliveryAddress;
    if (widget.basket.fulfilmentType == FulfilmentType.delivery &&
        (delivery == null || delivery.isEmpty)) {
      setState(() => _error = 'A delivery needs an address.');
      return;
    }

    setState(() {
      _working = true;
      _handedOver = handedOver;
      _error = null;
    });

    final result = await ref
        .read(checkoutControllerProvider)
        .ringUp(
          storeId: widget.storeId,
          basket: widget.basket,
          localTotalCents: grandTotal,
          tender: tender,
          delivery: delivery,
          handedOver: handedOver,
        );

    if (!mounted) return;
    setState(() {
      _working = false;
      _handedOver = null;
      _splitOpen = false;
    });
    widget.onSold(result);
  }

  /// The typed address, or null when this is not a delivery.
  DeliveryAddress? get _deliveryAddress {
    if (widget.basket.fulfilmentType != FulfilmentType.delivery) return null;
    final city = _addressCity.text.trim();
    return DeliveryAddress(
      line1: _addressLine.text.trim(),
      city: city.isEmpty ? null : city,
    );
  }

  @override
  void dispose() {
    _addressLine.dispose();
    _addressCity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    // ref.watch belongs here, not in a getter a tap handler might call —
    // stashed on the field so _submit and the toggle callback can read the
    // same list outside a build.
    _charges =
        ref.watch(customChargesProvider(widget.storeId)).valueOrNull ??
        _charges;
    final tender = _tender;
    // Loading or failed reads as false — hiding "Send to kitchen" for a
    // moment is the safe direction here, not offering to send an order into
    // a kitchen that turns out to be empty.
    final kitchenActive =
        ref.watch(kitchenActiveProvider(widget.storeId)).valueOrNull ?? false;

    return Stack(
      children: [
        _sheet(context, palette, tender, kitchenActive),
        if (_splitOpen)
          SplitPaymentSheet(
            totalCents: _grandTotalCents,
            currency: widget.currency,
            typed: _typed,
            field: _keypadField,
            onField: (f) => setState(() => _keypadField = f),
            onKey: _key,
            working: _working,
            error: _error,
            kitchenActive: kitchenActive,
            onComplete: _submit,
            onDismiss: () => setState(() {
              _splitOpen = false;
              // Backing out of the split leaves nothing half-entered behind:
              // a checkout that still says "Split" while the amounts have
              // been abandoned is how a sale gets rung up short.
              _method = 'cash';
              _typed.updateAll((_, _) => '');
              _error = null;
            }),
          ),
        if (_cashOpen)
          CashPaymentSheet(
            totalCents: _grandTotalCents,
            currency: widget.currency,
            typed: _cashTyped,
            onKey: _cashKey,
            working: _working,
            error: _error,
            kitchenActive: kitchenActive,
            onComplete: _submit,
            // Just closes — unlike split, there is no "other" tender for
            // cash to fall back to, and whatever was typed stays put, the
            // same as tapping away from any other field would leave it.
            onDismiss: () => setState(() {
              _cashOpen = false;
              _error = null;
            }),
          ),
      ],
    );
  }

  Widget _sheet(
    BuildContext context,
    AppPalette palette,
    Tender tender,
    bool kitchenActive,
  ) {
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
              formatMoney(_grandTotalCents, widget.currency),
              style: AppText.title.copyWith(color: palette.text),
            ),
          ),
          const SizedBox(height: 15),

          Text(
            'Order type',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final entry in const {
                FulfilmentType.pickup: 'Take away',
                FulfilmentType.dineIn: 'Sit-in',
                FulfilmentType.delivery: 'Delivery',
              }.entries) ...[
                Expanded(
                  child: AppButton(
                    label: entry.value,
                    radius: 10,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    color: widget.basket.fulfilmentType == entry.key
                        ? AppColors.primary
                        : AppColors.secondary,
                    onPressed: () => widget.onFulfilment(entry.key),
                  ),
                ),
                if (entry.key != FulfilmentType.delivery)
                  const SizedBox(width: 8),
              ],
            ],
          ),

          if (widget.basket.fulfilmentType == FulfilmentType.delivery) ...[
            const SizedBox(height: 10),
            // **Asked for here, because there was nowhere else.**
            //
            // This used to say "add them from the order once it is in the
            // queue", which was not true of anything: the order screen cannot
            // set an address either, and the server refuses a delivery
            // without one — so a counter delivery could not be rung up at all.
            //
            // No map pin. A cashier taking an address over a counter has a
            // street and a suburb; dispatch measures an order with no
            // coordinates from the store instead, which is where the pickup is.
            AppInput(
              controller: _addressLine,
              placeholder: 'Delivery address',
              fill: palette.bg2,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            AppInput(
              controller: _addressCity,
              placeholder: 'Suburb or town (optional)',
              fill: palette.bg2,
            ),
          ],

          const SizedBox(height: 20),
          Text('Payment', style: AppText.label.copyWith(color: palette.text2)),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final method in const [
                'card',
                'cash',
                'transfer',
                'split',
              ]) ...[
                Expanded(
                  child: AppButton(
                    label: _label(method),
                    radius: 10,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    labelStyle: AppText.bodyStrong,
                    color: _method == method
                        ? AppColors.primary
                        : AppColors.secondary,
                    // Cash back is paid for by card: it's the card payment
                    // the cash comes out of.
                    onPressed: widget.basket.hasCashback && method != 'card'
                        ? null
                        : () => setState(() {
                            _method = method;
                            _error = null;
                            // Cash and split both get their own surface rather
                            // than unfolding here — a keypad under a row of chips
                            // is a keypad nobody can hit. Tapping the chip again
                            // once already selected reopens it, the same way its
                            // own summary tile below does.
                            _splitOpen = method == 'split';
                            _cashOpen = method == 'cash';
                            // Leaving cash behind loses nothing except a number
                            // that has stopped meaning anything — a customer who
                            // switches to card was never handing over notes.
                            if (method != 'cash') _cashTyped = '';
                          }),
                  ),
                ),
                if (method != 'split') const SizedBox(width: 6),
              ],
            ],
          ),

          if (widget.basket.hasCashback) ...[
            const SizedBox(height: 8),
            Text(
              'Card only: the cash back comes out of the card payment.',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          ],

          // Cash is the one tender where a customer hands over more than
          // the price and expects something back — card and transfer both
          // move the exact amount, so neither needs this. Left blank, a
          // sale still completes for the exact total exactly as it always
          // has; typing an amount on CashPaymentSheet's keypad is purely so
          // the till does the subtraction instead of the cashier.
          //
          // A one-line summary once something has been typed, mirroring the
          // split summary below — the keypad itself lives on its own
          // surface, not squeezed in here.
          if (_method == 'cash' && _cashTyped.isNotEmpty) ...[
            const SizedBox(height: 12),
            HighlightTile(
              onTap: () => setState(() => _cashOpen = true),
              radius: 10,
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
              color: palette.bg,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Cash received',
                    style: AppText.label.copyWith(color: palette.text2),
                  ),
                  Text(
                    formatMoney(_cashReceivedCents!, widget.currency),
                    style: AppText.bodyStrong.copyWith(color: palette.text),
                  ),
                ],
              ),
            ),
            if (_changeCents != null) ...[
              const SizedBox(height: 6),
              Text(
                _changeCents! >= 0
                    ? 'Change: ${formatMoney(_changeCents!, widget.currency)}'
                    : 'Short by ${formatMoney(-_changeCents!, widget.currency)}',
                style: AppText.label.copyWith(
                  color: _changeCents! >= 0
                      ? AppColors.primary
                      : AppColors.error,
                ),
              ),
            ],
          ],

          if (_visibleCharges.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              'Charges',
              style: AppText.label.copyWith(color: palette.text2),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in _visibleCharges)
                  _ChargeChip(
                    charge: c,
                    // The charge's actual fee against this order — not
                    // charge.amountCents, which for a rate-based charge is
                    // just the per-slice fee, not what it comes to here.
                    feeCents: _chargeFeeCents(c),
                    currency: widget.currency,
                    checked: _isChargeChecked(c),
                    auto: _chargeMatches(c),
                    // A matching trigger is not the cashier's to turn off —
                    // see TillBasket.selectedCustomChargeIds — so it gets no
                    // tap at all rather than one that would be rejected or,
                    // worse, silently waive it.
                    onTap: _chargeMatches(c)
                        ? null
                        : () => widget.onToggleCharge(
                            c.id,
                            checked: !_isChargeChecked(c),
                          ),
                  ),
              ],
            ),
          ],

          // What the split came to, once it has been entered. A one-line
          // summary rather than the whole keypad again: the sheet's job at this
          // point is to say what is about to be charged and to whom.
          if (_method == 'split' && tender.totalCents > 0) ...[
            const SizedBox(height: 12),
            HighlightTile(
              onTap: () => setState(() => _splitOpen = true),
              radius: 10,
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
              color: palette.bg,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      _splitSummary(tender),
                      style: AppText.label.copyWith(color: palette.text2),
                    ),
                  ),
                  Text(
                    formatMoney(tender.totalCents, widget.currency),
                    style: AppText.bodyStrong.copyWith(
                      color: tender.covers(_grandTotalCents)
                          ? AppColors.primary
                          : AppColors.error,
                    ),
                  ),
                ],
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

          // **Two sales, two buttons.** A till rings up food a kitchen still
          // has to make and a cold drink that is in the customer's hand before
          // the drawer shuts, and one button could only ever be right for one
          // of them. Every counter sale used to be born mid-preparation and
          // left there, so a shop selling over the counter grew a queue of
          // orders that were finished hours ago.
          //
          // Bigger than a normal button and side by side on tablet — this is
          // the one tap that cannot be a mis-tap, on a screen wide enough to
          // give each half a real target instead of stacking two thin ones.
          _actionButtons(context, kitchenActive),
          const SizedBox(height: 6),
          Text(
            'Handed over now — nothing for the kitchen to do.',
            textAlign: TextAlign.center,
            style: AppText.micro.copyWith(color: palette.text2),
          ),
        ],
      ),
    );
  }

  /// "Send to kitchen" and "Complete transaction", side by side on a tablet
  /// wide enough to give each one a real target, stacked on a phone that is
  /// not — or just "Complete transaction" alone, full width, when
  /// [kitchenActive] says there is nobody to send an order to.
  Widget _actionButtons(BuildContext context, bool kitchenActive) {
    // A typed cash amount that falls short is the one new way this sheet
    // can know before a tap that a sale should not go through — the same
    // disable-rather-than-error-after choice SplitPaymentSheet already
    // makes for the same reason.
    final blocked = widget.basket.isEmpty || _working || _cashInsufficient;

    final completeTransaction = AppButton(
      label: 'Complete transaction',
      icon: Icons.check_circle_outline,
      color: AppColors.secondary,
      loading: _working && _handedOver == true,
      onPressed: blocked ? null : () => _submit(handedOver: true),
      expand: true,
      padding: const EdgeInsets.symmetric(vertical: 20),
    );

    // A basket of services alone (cash back, airtime) has nothing for a
    // kitchen to make.
    if (!kitchenActive || widget.basket.lines.isEmpty) {
      return completeTransaction;
    }

    final sendToKitchen = AppButton(
      label: 'Send to kitchen',
      icon: Icons.soup_kitchen,
      loading: _working && _handedOver == false,
      onPressed: blocked ? null : () => _submit(handedOver: false),
      expand: true,
      padding: const EdgeInsets.symmetric(vertical: 20),
    );

    return Responsive.of(context).isTablet
        ? Row(
            children: [
              Expanded(child: sendToKitchen),
              const SizedBox(width: 10),
              Expanded(child: completeTransaction),
            ],
          )
        : Column(
            children: [
              sendToKitchen,
              const SizedBox(height: 8),
              completeTransaction,
            ],
          );
  }

  /// "R40,00 cash · R30,00 transfer" — only the methods actually used.
  String _splitSummary(Tender tender) {
    final parts = <String>[
      if (tender.cashCents > 0)
        '${formatMoney(tender.cashCents, widget.currency)} cash',
      if (tender.cardCents > 0)
        '${formatMoney(tender.cardCents, widget.currency)} card',
      if (tender.transferCents > 0)
        '${formatMoney(tender.transferCents, widget.currency)} transfer',
    ];
    return parts.isEmpty ? 'Nothing entered yet' : parts.join(' · ');
  }

  static String _label(String method) => switch (method) {
    'cash' => 'Cash',
    'card' => 'Card',
    'transfer' => 'Transfer',
    _ => 'Split',
  };
}

/// One custom charge, toggled on or off for this sale.
///
/// Every enabled charge gets a chip, manual and auto-triggered alike — but
/// only a manual one, or a trigger that is not currently matching, is ever
/// tappable. [onTap] null is what enforces that: a matching trigger is
/// mandatory, not a cashier's to waive, so it renders checked with nothing
/// to press. [auto] marks a chip that is on (or would be) because of its
/// own trigger rather than a tap, so a cashier can tell "this is on because
/// of how they're paying" from "I chose this" at a glance.
class _ChargeChip extends StatelessWidget {
  const _ChargeChip({
    required this.charge,
    required this.feeCents,
    required this.currency,
    required this.checked,
    required this.auto,
    required this.onTap,
  });

  final CustomCharge charge;
  final int feeCents;
  final String currency;
  final bool checked;
  final bool auto;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return AppButton(
      label:
          '${charge.name} · ${formatMoney(feeCents, currency)}'
          '${auto ? ' · auto' : ''}',
      icon: checked ? Icons.check : null,
      radius: 20,
      labelStyle: AppText.label,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      color: checked ? AppColors.primary : AppColors.secondary,
      onPressed: onTap,
    );
  }
}
