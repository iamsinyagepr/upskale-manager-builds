import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../widgets/app_button.dart';
import '../../widgets/states.dart';
import '../pos/pos_controller.dart';
import 'cash_service.dart';

/// Which mobile network a voucher is for.
///
/// **One shared preset list for every network, deliberately not real
/// per-network denominations.** A real reseller (Freepaid and others) prices
/// each network from its own live list — that integration is researched and
/// saved for later, but needs a funded account this shop does not have yet.
/// Until then this is a placeholder the till can actually sell against, kept
/// in one place so swapping it for a live price list later touches nothing
/// else in this screen.
enum AirtimeNetwork {
  vodacom,
  mtn,
  telkom,
  cellc,
  anyNetwork;

  String get label => switch (this) {
    vodacom => 'Vodacom',
    mtn => 'MTN',
    telkom => 'Telkom',
    cellc => 'Cell C',
    anyNetwork => 'Any network',
  };

  /// The stable wire value this network is known by — snake_case like every
  /// other enum on this API, not Dart's own auto-derived camelCase `.name`.
  /// Used both as half of a stock variant key (see [variantKey]) and as the
  /// value a network picker submits.
  String get wireValue => switch (this) {
    vodacom => 'vodacom',
    mtn => 'mtn',
    telkom => 'telkom',
    cellc => 'cell_c',
    anyNetwork => 'any_network',
  };

  /// The opaque key that ties a sale of this network at [cents] to the
  /// ingredient stock is deducted from — see migration 0061's
  /// recipe_items.service_variant. Never parsed server-side; both selling
  /// (this screen) and linking (the Stock tab) build it the same way so the
  /// two sides match.
  String variantKey(int cents) => '$wireValue:$cents';

  static AirtimeNetwork? fromWireValue(String value) =>
      AirtimeNetwork.values.where((n) => n.wireValue == value).firstOrNull;

  // Real face values this shop sells, not a round placeholder ladder — R5,
  // R10, R12, R29 and R55, the same for every network. One shared list
  // rather than per-network pricing: see the class doc above.
  static const presetsCents = [500, 1000, 1200, 2900, 5500];
}

/// Airtime vouchers: a network, a face value and how many, added to the
/// till's current sale and paid for at checkout with everything else.
class AirtimeScreen extends ConsumerStatefulWidget {
  const AirtimeScreen({super.key, required this.onAdded});

  /// Called once the vouchers are in the basket.
  final VoidCallback onAdded;

  @override
  ConsumerState<AirtimeScreen> createState() => _AirtimeScreenState();
}

class _AirtimeScreenState extends ConsumerState<AirtimeScreen> {
  static const _maxQuantity = 10;

  AirtimeNetwork? _network;
  int? _amountCents;
  int _quantity = 1;

  void _add(String storeId) {
    final network = _network;
    final unitCents = _amountCents;
    if (network == null || unitCents == null) return;

    // The PER-VOUCHER amount and the real count, separately, so stock
    // deducts once per voucher rather than once per till action -- see
    // ServiceLine.quantity.
    ref
        .read(posControllerProvider(storeId).notifier)
        .addService(
          kind: 'airtime',
          amountCents: unitCents,
          quantity: _quantity,
          variant: network.variantKey(unitCents),
          label: _quantity == 1
              ? '${network.label} airtime'
              : '$_quantity × ${network.label} airtime',
        );
    widget.onAdded();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final membership = ref.watch(activeStoreProvider);

    if (membership == null) {
      return const EmptyState(
        title: 'No store selected',
        detail: 'Pick a store from the account screen first.',
      );
    }

    final pos = ref.watch(posControllerProvider(membership.storeId));
    if (pos.loading && pos.menu == null) return const Loading();

    final currency = pos.currency;
    // Airtime's own fee: a payment-method one is only known at checkout.
    final charges = ref.watch(
      serviceChargeProvider((
        storeId: membership.storeId,
        service: 'airtime',
        paymentMethod: null,
      )),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (_network != null)
                IconButton(
                  onPressed: () => setState(() {
                    _network = null;
                    _amountCents = null;
                    _quantity = 1;
                  }),
                  tooltip: 'Choose a different network',
                  icon: Icon(Icons.arrow_back, color: palette.text),
                )
              else ...[
                const Icon(Icons.sim_card, color: AppColors.primary, size: 22),
                const SizedBox(width: 8),
              ],
              Text(
                _network == null ? 'Airtime' : _network!.label,
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Expanded(
            child: _network == null
                ? _networkGrid()
                : _amountGrid(currency, _network!),
          ),

          if (_network != null) ...[
            if (_amountCents != null) ...[
              const SizedBox(height: 12),
              _quantityRow(currency),
              // What the shop adds, shown before the button rather than
              // after the receipt — same placement as Cashback/Flash's own
              // fee note, and the same arithmetic, run early so nobody is
              // surprised by a total.
              ?_feeNote(context, charges.valueOrNull ?? const [], currency),
            ],
            const SizedBox(height: 12),
            AppButton(
              label: _amountCents == null
                  ? 'Add to cart'
                  : 'Add to cart — '
                        '${formatMoney(_grandTotalCents(charges.valueOrNull ?? const [], _amountCents! * _quantity), currency)}',
              icon: Icons.add_shopping_cart,
              onPressed: _amountCents != null
                  ? () => _add(membership.storeId)
                  : null,
              expand: true,
              padding: const EdgeInsets.symmetric(vertical: 15),
            ),
          ],
        ],
      ),
    );
  }

  /// The stepper that sets how many of the chosen voucher to sell at once,
  /// plus the running total — a card sale, unlike Cashback/Flash's typed
  /// amount, has no other place on screen that shows what it will come to.
  Widget _quantityRow(String currency) {
    final palette = AppPalette.of(context);
    return Row(
      children: [
        Text('Quantity', style: AppText.label.copyWith(color: palette.text2)),
        const Spacer(),
        IconButton(
          onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null,
          icon: const Icon(Icons.remove_circle_outline),
        ),
        Text(
          '$_quantity',
          style: AppText.bodyStrong.copyWith(color: palette.text),
        ),
        IconButton(
          onPressed: _quantity < _maxQuantity
              ? () => setState(() => _quantity++)
              : null,
          icon: const Icon(Icons.add_circle_outline),
        ),
        const SizedBox(width: 8),
        Text(
          formatMoney(_amountCents! * _quantity, currency),
          style: AppText.bodyStrong.copyWith(color: AppColors.primary),
        ),
      ],
    );
  }

  /// What airtime's own charges add on top of [amount]; a payment-method
  /// fee is added at checkout, once the method is known.
  int _feeCents(List<CustomCharge> charges, int amount) =>
      charges.fold(0, (sum, c) => sum + c.feeFor(amount));

  /// [amount] plus whatever this shop charges on top of it — what the sell
  /// button and the receipt actually collect, not just the voucher's own
  /// face value.
  int _grandTotalCents(List<CustomCharge> charges, int amount) =>
      amount + _feeCents(charges, amount);

  /// The charge line under the quantity row, or nothing when this shop does
  /// not charge for airtime — same shape as Cashback/Flash's own fee note
  /// in cashback_screen.dart.
  Widget? _feeNote(
    BuildContext context,
    List<CustomCharge> charges,
    String currency,
  ) {
    if (charges.isEmpty || _amountCents == null) return null;
    final total = _amountCents! * _quantity;
    final fee = _feeCents(charges, total);
    if (fee <= 0) return null;

    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Icon(Icons.receipt_long_outlined, size: 15, color: palette.text2),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Charge ${formatMoney(fee, currency)} — customer pays '
              '${formatMoney(total + fee, currency)}',
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _networkGrid() {
    final palette = AppPalette.of(context);
    return GridView.count(
      crossAxisCount: 2,
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      childAspectRatio: 2.2,
      children: [
        for (final network in AirtimeNetwork.values)
          HighlightTile(
            onTap: () => setState(() => _network = network),
            radius: 12,
            color: palette.bg2,
            border: Border.all(color: palette.divider),
            child: Center(
              child: Text(
                network.label,
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
            ),
          ),
      ],
    );
  }

  Widget _amountGrid(String currency, AirtimeNetwork network) {
    final palette = AppPalette.of(context);
    return GridView.count(
      crossAxisCount: 3,
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      childAspectRatio: 1.6,
      children: [
        for (final cents in AirtimeNetwork.presetsCents)
          HighlightTile(
            onTap: () => setState(() => _amountCents = cents),
            radius: 12,
            color: _amountCents == cents ? AppColors.primary : palette.bg2,
            border: Border.all(
              color: _amountCents == cents
                  ? AppColors.primary
                  : palette.divider,
            ),
            child: Center(
              child: Text(
                formatMoney(cents, currency),
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
            ),
          ),
      ],
    );
  }
}
