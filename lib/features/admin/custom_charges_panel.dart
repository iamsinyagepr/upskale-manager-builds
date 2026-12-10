import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/confirm.dart';
import '../../widgets/states.dart';
import '../pos/custom_charges.dart';

/// Every charge a store adds on top of a sale — a flat card surcharge, a
/// rate like "R1 for every R10", or one of the counter-service fees
/// (cashback/flash/airtime) that used to live in their own admin screen.
/// One list, one form, one set of trigger rules; a switch turns any row off
/// without deleting it.
class CustomChargesPanel extends ConsumerStatefulWidget {
  const CustomChargesPanel({
    super.key,
    required this.storeId,
    required this.currency,
  });

  final String storeId;
  final String currency;

  @override
  ConsumerState<CustomChargesPanel> createState() => _CustomChargesPanelState();
}

class _CustomChargesPanelState extends ConsumerState<CustomChargesPanel> {
  List<CustomCharge>? _charges;
  String? _error;
  bool _busy = false;

  CustomCharge? _editing;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await ref
          .read(backendProvider)
          .customCharges(widget.storeId);
      if (mounted) setState(() => _charges = list);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.displayMessage);
    }
  }

  /// The till (checkout_sheet.dart, pos_screen.dart) watches
  /// [customChargesProvider] for the same store, cached independently of
  /// this panel's own [_charges] — a create, edit, toggle or delete here
  /// would otherwise sit invisible at the till until something else
  /// happened to refetch it, possibly not until the app restarted.
  void _invalidateTillCache() =>
      ref.invalidate(customChargesProvider(widget.storeId));

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final charges = _charges;

    if (charges == null && _error == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Loading(size: 26),
      );
    }

    if (_adding || _editing != null) {
      return Stack(
        children: [
          _list(context, palette, charges),
          AppModal(
            open: true,
            onDismiss: () => setState(() {
              _adding = false;
              _editing = null;
            }),
            child: _ChargeForm(
              key: ValueKey(_editing?.id ?? 'new'),
              existing: _editing,
              currency: widget.currency,
              busy: _busy,
              onCancel: () => setState(() {
                _adding = false;
                _editing = null;
              }),
              onSave: _save,
            ),
          ),
        ],
      );
    }

    return _list(context, palette, charges);
  }

  Widget _list(
    BuildContext context,
    AppPalette palette,
    List<CustomCharge>? charges,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 20),
        Text(
          'Charges',
          style: AppText.bodyStrong.copyWith(color: palette.text),
        ),
        const SizedBox(height: 4),
        Text(
          'Cashback, flash, airtime, transfers, and anything else this '
          'store charges on top of a sale — one list, one set of rules.',
          style: AppText.micro.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 12),
        if (_error != null)
          Text(_error!, style: AppText.label.copyWith(color: AppColors.error))
        else if (charges!.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'No custom charges yet.',
              style: AppText.label.copyWith(color: palette.text2),
            ),
          )
        else
          _ChargeTable(
            charges: charges,
            currency: widget.currency,
            busy: _busy,
            onEdit: (c) => setState(() => _editing = c),
            onDelete: _delete,
            onToggle: _toggle,
          ),

        const SizedBox(height: 12),
        AppButton(
          label: 'Add a charge',
          icon: Icons.add,
          color: AppColors.secondary,
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 13),
          onPressed: _busy ? null : () => setState(() => _adding = true),
        ),
      ],
    );
  }

  Future<void> _save(Map<String, dynamic> body) async {
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final backend = ref.read(backendProvider);
      if (_editing != null) {
        await backend.updateCustomCharge(_editing!.id, body);
      } else {
        await backend.createCustomCharge(widget.storeId, body);
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _adding = false;
        _editing = null;
      });
      _invalidateTillCache();
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.isValidation
            ? e.fields.entries.map((f) => '${f.key} ${f.value}').join(', ')
            : e.displayMessage;
      });
    }
  }

  Future<void> _toggle(CustomCharge c, bool enabled) async {
    setState(() => _busy = true);
    try {
      await ref.read(backendProvider).updateCustomCharge(c.id, {
        'enabled': enabled,
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.displayMessage);
    }
    if (mounted) setState(() => _busy = false);
    _invalidateTillCache();
    await _load();
  }

  Future<void> _delete(CustomCharge c) async {
    final go = await confirmAction(
      context,
      title: 'Remove ${c.name}?',
      detail: 'The till stops applying this charge.',
      confirmLabel: 'Remove',
    );
    if (!go) return;

    setState(() => _busy = true);
    try {
      await ref.read(backendProvider).deleteCustomCharge(c.id);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.displayMessage);
    }
    if (mounted) setState(() => _busy = false);
    _invalidateTillCache();
    await _load();
  }
}

/// The trigger's payment-method vocabulary — the exact list and labels
/// `order_detail.dart` already records a driver's manual payment against, so
/// a condition and a receipt never disagree about what "Transfer" means.
/// `wallet` a till never produces, but an app order can; `online` is
/// forward-looking, ready the moment something can pay that way — see
/// PaymentMethodOnline on the server.
const _triggerPaymentMethods = [
  ('cash', 'Cash'),
  ('card', 'Card'),
  ('mobile_money', 'Transfer'),
  ('wallet', 'Wallet'),
  ('online', 'Online'),
];

/// The counter services a `service_kind` trigger can fire on — the same
/// three [ServiceKind] values the Go model's `Valid()` allows (transfer is
/// deliberately absent: it fires on payment method instead, see
/// [_triggerPaymentMethods]).
const _triggerServiceKinds = [
  ('cashback', 'Cashback'),
  ('flash', 'Flash'),
  ('airtime', 'Airtime'),
];

/// The order types a `fulfilment_type` trigger can fire on — the same
/// [FulfilmentType] values used everywhere else in this app.
const _triggerFulfilmentTypes = [
  ('delivery', 'Delivery'),
  ('pickup', 'Take away'),
  ('dine_in', 'Sit-in'),
];

/// "Card or wallet", "Cash, card or wallet".
String _either(List<String> words) => words.length <= 1
    ? (words.isEmpty ? '' : words.first)
    : '${words.sublist(0, words.length - 1).join(', ')} or ${words.last}';

String _labelOf(List<(String, String)> vocabulary, String value) => vocabulary
    .firstWhere((v) => v.$1 == value, orElse: () => (value, value))
    .$2;

/// A charge's conditions, in words, for the list row — "" for a manual
/// charge. "Auto — Delivery orders · paid by card or wallet". Mirrors the
/// console's conditionsSummary, so a charge reads the same in both.
String _triggerSummary(CustomCharge c) {
  final parts = <String>[
    if (c.serviceKinds.isNotEmpty)
      '${_either([for (final k in c.serviceKinds) _labelOf(_triggerServiceKinds, k)])} sales',
    if (c.fulfilmentTypes.isNotEmpty)
      '${_either([for (final f in c.fulfilmentTypes) _labelOf(_triggerFulfilmentTypes, f)])} orders',
    if (c.paymentMethods.isNotEmpty)
      'paid by ${_either([for (final m in c.paymentMethods) _labelOf(_triggerPaymentMethods, m).toLowerCase()])}',
    if (c.aboveCents != null && c.belowCents != null)
      'order from ${formatMoney(c.aboveCents!, 'ZAR')} to under ${formatMoney(c.belowCents!, 'ZAR')}'
    else if (c.belowCents != null)
      'order under ${formatMoney(c.belowCents!, 'ZAR')}'
    else if (c.aboveCents != null)
      'order at or over ${formatMoney(c.aboveCents!, 'ZAR')}',
    if (c.productMode != null)
      c.productMode == 'contains_unlisted'
          ? 'basket includes products outside the selected list'
          : 'basket contains only selected products',
  ];
  if (parts.isEmpty) return '';
  final text = parts.join(' · ');
  return 'Auto — ${text[0].toUpperCase()}${text.substring(1)}';
}

/// A charge's amount, in words — a flat figure, the full rate ("R1.00 per
/// R10.00, min R2.00[, max R5.00]") when [CustomCharge.perCents] is set, a
/// percentage when [CustomCharge.percentBp] is set, or a compact band list
/// when [CustomCharge.tiers] is set. See [CustomCharge.feeFor] for the
/// calculation this describes.
String _amountSummary(CustomCharge c, String currency) {
  if (c.tiers.isNotEmpty) {
    return c.tiers
        .map(
          (t) => t.upperBoundCents == null
              ? '${formatMoney(t.feeCents, currency)} above'
              : '${formatMoney(t.feeCents, currency)} up to '
                    '${formatMoney(t.upperBoundCents!, currency)}',
        )
        .join(' · ');
  }
  final percent = c.percentBp;
  if (percent != null) {
    final buffer = StringBuffer('${percent / 100}%');
    final min = c.minFeeCents;
    if (min != null) buffer.write(', min ${formatMoney(min, currency)}');
    final max = c.maxFeeCents;
    if (max != null) buffer.write(', max ${formatMoney(max, currency)}');
    return buffer.toString();
  }
  final per = c.perCents;
  if (per == null) return formatMoney(c.amountCents, currency);
  final buffer = StringBuffer(
    '${formatMoney(c.amountCents, currency)} per ${formatMoney(per, currency)}',
  );
  final min = c.minFeeCents;
  if (min != null) buffer.write(', min ${formatMoney(min, currency)}');
  final max = c.maxFeeCents;
  if (max != null) buffer.write(', max ${formatMoney(max, currency)}');
  return buffer.toString();
}

/// The fixed-width trailing columns every row and the header agree on —
/// wide enough for a [Switch] and a delete [IconButton] at their natural
/// sizes, so the two never drift out of alignment with each other.
const _kToggleColumnWidth = 56.0;
const _kActionsColumnWidth = 40.0;

/// All of a store's custom charges as one bordered block — a header row of
/// column labels over one row per charge, rather than a card each. Replaced
/// the old card list once there were up to a dozen rows to scan at once
/// (the four former built-in service charges plus whatever else a store
/// had already added) and a plain list made none of them easy to compare.
class _ChargeTable extends StatelessWidget {
  const _ChargeTable({
    required this.charges,
    required this.currency,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
    required this.onToggle,
  });

  final List<CustomCharge> charges;
  final String currency;
  final bool busy;
  final ValueChanged<CustomCharge> onEdit;
  final ValueChanged<CustomCharge> onDelete;
  final void Function(CustomCharge charge, bool enabled) onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: Container(
        color: palette.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ChargeTableHeader(palette: palette),
            for (var i = 0; i < charges.length; i++) ...[
              Divider(height: 1, thickness: 1, color: palette.bg2),
              _ChargeTableRow(
                charge: charges[i],
                currency: currency,
                busy: busy,
                onEdit: () => onEdit(charges[i]),
                onDelete: () => onDelete(charges[i]),
                onToggle: (enabled) => onToggle(charges[i], enabled),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChargeTableHeader extends StatelessWidget {
  const _ChargeTableHeader({required this.palette});

  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    final style = AppText.micro.copyWith(color: palette.text2);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(flex: 3, child: Text('NAME', style: style)),
                Expanded(flex: 3, child: Text('AMOUNT', style: style)),
                Expanded(flex: 4, child: Text('TRIGGER', style: style)),
                // Matches the width of the row's trailing chevron, so this
                // header's columns land above the same text the rows show.
                const SizedBox(width: 20),
              ],
            ),
          ),
          SizedBox(
            width: _kToggleColumnWidth,
            child: Text('ON', style: style),
          ),
          const SizedBox(width: _kActionsColumnWidth),
        ],
      ),
    );
  }
}

class _ChargeTableRow extends StatelessWidget {
  const _ChargeTableRow({
    required this.charge,
    required this.currency,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
    required this.onToggle,
  });

  final CustomCharge charge;
  final String currency;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final trigger = _triggerSummary(charge);
    final textColor = charge.enabled ? palette.text : palette.text2;
    // The switch and the delete button sit outside the tappable info area
    // rather than sharing it — a HighlightTile wrapping the whole row would
    // put its GestureDetector as an ancestor of theirs, and Flutter fires
    // both an ancestor's onTap and a descendant's own tap handler on the
    // same touch, so tapping delete would edit-and-remove in one motion.
    return Row(
      children: [
        Expanded(
          child: HighlightTile(
            onTap: busy ? null : onEdit,
            radius: 0,
            color: Colors.transparent,
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Text(
                    charge.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label.copyWith(
                      color: textColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(
                    _amountSummary(charge, currency),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.micro.copyWith(color: textColor),
                  ),
                ),
                Expanded(
                  flex: 4,
                  child: Text(
                    trigger.isEmpty ? 'Manual' : trigger,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.micro.copyWith(
                      color: trigger.isEmpty
                          ? palette.text2
                          : AppColors.primary,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right, color: palette.text2, size: 20),
              ],
            ),
          ),
        ),
        SizedBox(
          width: _kToggleColumnWidth,
          child: Switch(
            value: charge.enabled,
            activeThumbColor: AppColors.primary,
            onChanged: busy ? null : onToggle,
          ),
        ),
        SizedBox(
          width: _kActionsColumnWidth,
          child: IconButton(
            tooltip: 'Remove',
            onPressed: busy ? null : onDelete,
            icon: const Icon(Icons.close, size: 18, color: AppColors.error),
          ),
        ),
      ],
    );
  }
}

/// One editable band of a range charge — a controller pair rather than raw
/// state, matching every other amount field in this form. [upperBound] is
/// ignored for the last row in the list: that one is always open-ended.
class _TierRow {
  _TierRow()
    : upperBound = TextEditingController(),
      fee = TextEditingController();

  _TierRow.fromTier(CustomChargeTier t)
    : upperBound = TextEditingController(
        text: t.upperBoundCents == null
            ? ''
            : (t.upperBoundCents! / 100).toStringAsFixed(2),
      ),
      fee = TextEditingController(text: (t.feeCents / 100).toStringAsFixed(2));

  final TextEditingController upperBound;
  final TextEditingController fee;

  void dispose() {
    upperBound.dispose();
    fee.dispose();
  }
}

class _ChargeForm extends StatefulWidget {
  const _ChargeForm({
    super.key,
    required this.existing,
    required this.currency,
    required this.busy,
    required this.onCancel,
    required this.onSave,
  });

  final CustomCharge? existing;
  final String currency;
  final bool busy;
  final VoidCallback onCancel;
  final Future<void> Function(Map<String, dynamic> body) onSave;

  @override
  State<_ChargeForm> createState() => _ChargeFormState();
}

class _ChargeFormState extends State<_ChargeForm> {
  late final TextEditingController _name;
  late final TextEditingController _amount;
  late final TextEditingController _above;
  late final TextEditingController _below;
  late final TextEditingController _perAmount;
  late final TextEditingController _minFee;
  late final TextEditingController _maxFee;
  late final TextEditingController _percent;
  late List<_TierRow> _tiers;

  /// Its conditions (the server's migration 0080): every one that's set
  /// must match, and within one any value chosen will do. Nothing chosen
  /// anywhere is a manual charge. A product set, which only the console
  /// edits (it needs the menu), is never sent from here, so left alone.
  late Set<String> _payments;
  late Set<String> _fulfilments;
  late Set<String> _services;

  /// A counter sale has no basket: with a service chosen, the basket's
  /// conditions don't apply (and aren't sent).
  bool get _counterSale => _services.isNotEmpty;

  /// Which formula computes the fee — independent of the conditions, since
  /// any of these can sit behind any of them (or none). See
  /// [CustomCharge.feeFor].
  String _amountMode = 'flat';
  bool get _isRate => _amountMode == 'rate';
  bool get _isPercentage => _amountMode == 'percentage';
  bool get _isRange => _amountMode == 'range';

  @override
  void initState() {
    super.initState();
    final c = widget.existing;
    _name = TextEditingController(text: c?.name ?? '');
    _amount = TextEditingController(
      text: c == null ? '' : (c.amountCents / 100).toStringAsFixed(2),
    );
    String cents(int? v) => v == null ? '' : (v / 100).toStringAsFixed(2);
    _above = TextEditingController(text: cents(c?.aboveCents));
    _below = TextEditingController(text: cents(c?.belowCents));
    _perAmount = TextEditingController(
      text: c?.perCents == null ? '' : (c!.perCents! / 100).toStringAsFixed(2),
    );
    _minFee = TextEditingController(
      text: c?.minFeeCents == null
          ? ''
          : (c!.minFeeCents! / 100).toStringAsFixed(2),
    );
    _maxFee = TextEditingController(
      text: c?.maxFeeCents == null
          ? ''
          : (c!.maxFeeCents! / 100).toStringAsFixed(2),
    );
    _percent = TextEditingController(
      text: c?.percentBp == null ? '' : (c!.percentBp! / 100).toString(),
    );
    _tiers = c != null && c.tiers.isNotEmpty
        ? c.tiers.map((t) => _TierRow.fromTier(t)).toList()
        : [_TierRow(), _TierRow()];
    _payments = {...?c?.paymentMethods};
    _fulfilments = {...?c?.fulfilmentTypes};
    _services = {...?c?.serviceKinds};
    _amountMode = c != null && c.tiers.isNotEmpty
        ? 'range'
        : c?.percentBp != null
        ? 'percentage'
        : c?.perCents != null
        ? 'rate'
        : 'flat';
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _above.dispose();
    _below.dispose();
    _perAmount.dispose();
    _minFee.dispose();
    _maxFee.dispose();
    _percent.dispose();
    for (final t in _tiers) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final c = widget.existing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Name', style: AppText.label.copyWith(color: palette.text2)),
        const SizedBox(height: 5),
        AppInput(
          controller: _name,
          placeholder: 'Card surcharge',
          fill: palette.bg2,
          autofocus: true,
        ),
        if (!_isRange) ...[
          const SizedBox(height: 12),
          Text(
            _isRate
                ? 'Fee (${widget.currency})'
                : 'Amount (${widget.currency})',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 5),
          AppInput(
            controller: _amount,
            placeholder: '0.00',
            fill: palette.bg2,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Text('How much?', style: AppText.label.copyWith(color: palette.text2)),
        const SizedBox(height: 4),
        Text(
          'A flat amount, a rate like "R1 for every R10", a straight '
          'percentage of the order, or a flat fee per order-total band.',
          style: AppText.micro.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final (value, label) in const [
              ('flat', 'Flat'),
              ('rate', 'Rate'),
              ('percentage', 'Percent'),
              ('range', 'Range'),
            ]) ...[
              Expanded(
                child: AppButton(
                  label: label,
                  radius: 10,
                  labelStyle: AppText.label,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  color: _amountMode == value
                      ? AppColors.primary
                      : AppColors.secondary,
                  onPressed: () => setState(() => _amountMode = value),
                ),
              ),
              if (value != 'range') const SizedBox(width: 6),
            ],
          ],
        ),
        if (_isRate) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Per (${widget.currency})',
                      style: AppText.label.copyWith(color: palette.text2),
                    ),
                    const SizedBox(height: 5),
                    AppInput(
                      controller: _perAmount,
                      placeholder: '10.00',
                      fill: palette.bg2,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Minimum fee (${widget.currency})',
                      style: AppText.label.copyWith(color: palette.text2),
                    ),
                    const SizedBox(height: 5),
                    AppInput(
                      controller: _minFee,
                      placeholder: '0.00',
                      fill: palette.bg2,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Maximum fee (${widget.currency}) — optional',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 5),
          AppInput(
            controller: _maxFee,
            placeholder: 'No cap',
            fill: palette.bg2,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
          ),
        ],
        if (_isPercentage) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Percent',
                      style: AppText.label.copyWith(color: palette.text2),
                    ),
                    const SizedBox(height: 5),
                    AppInput(
                      controller: _percent,
                      placeholder: '2.5',
                      fill: palette.bg2,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Minimum fee (${widget.currency}) — optional',
                      style: AppText.label.copyWith(color: palette.text2),
                    ),
                    const SizedBox(height: 5),
                    AppInput(
                      controller: _minFee,
                      placeholder: '0.00',
                      fill: palette.bg2,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Maximum fee (${widget.currency}) — optional',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 5),
          AppInput(
            controller: _maxFee,
            placeholder: 'No cap',
            fill: palette.bg2,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
          ),
        ],
        if (_isRange) ...[
          const SizedBox(height: 10),
          Text('Bands', style: AppText.label.copyWith(color: palette.text2)),
          const SizedBox(height: 4),
          Text(
            "Each band's \"up to\" is its own upper edge; the last band has "
            'none — it covers everything above the one before it.',
            style: AppText.micro.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < _tiers.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        i == _tiers.length - 1
                            ? 'Up to (none: and above)'
                            : 'Up to (${widget.currency})',
                        style: AppText.label.copyWith(color: palette.text2),
                      ),
                      const SizedBox(height: 5),
                      AppInput(
                        controller: _tiers[i].upperBound,
                        placeholder: '100.00',
                        enabled: i != _tiers.length - 1,
                        fill: palette.bg2,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Fee (${widget.currency})',
                        style: AppText.label.copyWith(color: palette.text2),
                      ),
                      const SizedBox(height: 5),
                      AppInput(
                        controller: _tiers[i].fee,
                        placeholder: '5.00',
                        fill: palette.bg2,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Remove band',
                  onPressed: _tiers.length <= 1
                      ? null
                      : () => setState(() {
                          _tiers.removeAt(i).dispose();
                        }),
                  icon: const Icon(
                    Icons.close,
                    size: 18,
                    color: AppColors.error,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          AppButton(
            label: 'Add a band',
            icon: Icons.add,
            color: AppColors.secondary,
            padding: const EdgeInsets.symmetric(vertical: 11),
            onPressed: () => setState(() => _tiers.add(_TierRow())),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          'When does this apply?',
          style: AppText.label.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 4),
        Text(
          "Choose nothing and it's manual: the till chooses, always there "
          "to add by hand. Choose any and it applies itself once every row "
          "with a choice is met (within a row, any choice will do) — a "
          "cashier can't add it early or switch it off once it does.",
          style: AppText.micro.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 10),
        _conditionRow(palette, 'Paid by', _triggerPaymentMethods, _payments),
        _conditionRow(
          palette,
          'Order type',
          _triggerFulfilmentTypes,
          _fulfilments,
          enabled: !_counterSale,
        ),
        _conditionRow(
          palette,
          'Counter sale',
          _triggerServiceKinds,
          _services,
          enabled: !_basketConditions,
        ),
        Opacity(
          opacity: _counterSale ? 0.4 : 1,
          child: IgnorePointer(
            ignoring: _counterSale,
            child: Row(
              children: [
                Expanded(
                  child: _boundInput(
                    palette,
                    'Items at or over (${widget.currency})',
                    _above,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _boundInput(
                    palette,
                    'Items under (${widget.currency})',
                    _below,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: 'Cancel',
                color: AppColors.secondary,
                onPressed: widget.onCancel,
                padding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: AppButton(
                label: c == null ? 'Add' : 'Save',
                loading: widget.busy,
                padding: const EdgeInsets.symmetric(vertical: 13),
                onPressed: () => widget.onSave({
                  'name': _name.text.trim(),
                  'amount_cents': parseAmountToCents(_amount.text),
                  // Every amount-mode field is sent explicitly every save,
                  // value or null/empty, same reasoning as trigger_type
                  // below: switching mode must clear whichever one it
                  // replaced, not just leave the old columns sitting there
                  // unread.
                  'per_cents': _isRate
                      ? parseAmountToCents(_perAmount.text)
                      : null,
                  'percent_bp': _isPercentage
                      ? ((double.tryParse(_percent.text.trim()) ?? 0) * 100)
                            .round()
                      : null,
                  'min_fee_cents': _isRate
                      ? parseAmountToCents(_minFee.text)
                      : _isPercentage && _minFee.text.trim().isNotEmpty
                      ? parseAmountToCents(_minFee.text)
                      : null,
                  'max_fee_cents':
                      (_isRate || _isPercentage) &&
                          _maxFee.text.trim().isNotEmpty
                      ? parseAmountToCents(_maxFee.text)
                      : null,
                  'tiers': _isRange
                      ? [
                          for (var i = 0; i < _tiers.length; i++)
                            {
                              'upper_bound_cents': i == _tiers.length - 1
                                  ? null
                                  : parseAmountToCents(
                                      _tiers[i].upperBound.text,
                                    ),
                              'fee_cents': parseAmountToCents(
                                _tiers[i].fee.text,
                              ),
                            },
                        ]
                      : <Map<String, dynamic>>[],
                  // Every condition sent, a value or null: one emptied is
                  // cleared, and none at all is manual again. See
                  // conditionsRequest on the backend.
                  ..._conditionsBody(),
                }),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Whether a basket condition (order type, a bound) is set: then a
  /// counter sale can't be.
  bool get _basketConditions =>
      _fulfilments.isNotEmpty ||
      _above.text.trim().isNotEmpty ||
      _below.text.trim().isNotEmpty;

  Map<String, dynamic> _conditionsBody() {
    List<String>? list(Set<String> s) => s.isEmpty ? null : s.toList();
    int? bound(TextEditingController c) =>
        c.text.trim().isEmpty ? null : parseAmountToCents(c.text);
    return {
      'trigger_payment_methods': list(_payments),
      'trigger_service_kinds': list(_services),
      'trigger_fulfilment_types': _counterSale ? null : list(_fulfilments),
      'trigger_above_cents': _counterSale ? null : bound(_above),
      'trigger_below_cents': _counterSale ? null : bound(_below),
    };
  }

  /// One kind of condition: its choices as toggles, several at once.
  Widget _conditionRow(
    AppPalette palette,
    String label,
    List<(String, String)> options,
    Set<String> selected, {
    bool enabled = true,
  }) {
    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: IgnorePointer(
        ignoring: !enabled,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                selected.isEmpty ? '$label — any' : label,
                style: AppText.label.copyWith(color: palette.text2),
              ),
              const SizedBox(height: 5),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (value, text) in options)
                    AppButton(
                      label: text,
                      radius: 10,
                      labelStyle: AppText.label,
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 14,
                      ),
                      color: selected.contains(value)
                          ? AppColors.primary
                          : AppColors.secondary,
                      onPressed: () => setState(() {
                        if (!selected.remove(value)) selected.add(value);
                      }),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _boundInput(
    AppPalette palette,
    String label,
    TextEditingController controller,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: AppText.label.copyWith(color: palette.text2)),
        const SizedBox(height: 5),
        AppInput(
          controller: controller,
          placeholder: 'none',
          fill: palette.bg2,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }
}
