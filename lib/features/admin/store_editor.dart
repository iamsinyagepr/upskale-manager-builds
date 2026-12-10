import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geocoding/geocoding.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/catalogue.dart';
import '../../models/roles.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';
import '../../widgets/confirm.dart';
import '../../widgets/page_body.dart';
import '../../widgets/states.dart';
import 'admin_controller.dart';
import 'custom_charges_panel.dart';
import 'delivery_presets_panel.dart';
import 'new_staff_dialog.dart';
import 'shift_history_panel.dart';
import 'store_location_picker.dart';
import 'terminal_panel.dart';

/// Everything about one shop, on its own page.
///
/// **A page rather than a drawer.** A store is five tabs of forms — an address,
/// a delivery formula, opening hours, card machines, staff — and 40% of a
/// tablet is not enough width for a labelled field beside its value: every row
/// wrapped and the tab strip had to scroll to show five words. A drawer is
/// right for something you glance at beside your work; this *is* the work.
///
/// Pushed as a route, so the system back button and the back gesture both close
/// it — which a Stack-toggled overlay silently breaks.
///
/// **Two kinds of off, and they are not the same.**
///
///   - *Taking orders* is `is_open`. The shop is closed for the night, or the
///     fryer broke, or it is Sunday. Flipped daily, by the shop.
///   - *Active* is `status`. The shop is not trading at all — onboarding not
///     finished, suspended, gone. Set by an operator and rare.
///
/// Collapsing them would mean a shop that closes at 9pm disappears from the app
/// entirely, and an operator suspending a store leaves it looking merely shut.
class StoreEditor extends ConsumerStatefulWidget {
  const StoreEditor({super.key, required this.store, required this.onDismiss});

  final Store store;
  final VoidCallback onDismiss;

  @override
  ConsumerState<StoreEditor> createState() => _StoreEditorState();
}

enum _Tab {
  shifts,
  staff,
  details,
  location,
  trading,
  branding,
  delivery,
  payments,
  charges;

  String get label => switch (this) {
    details => 'Details',
    location => 'Location',
    trading => 'Trading',
    branding => 'Branding',
    delivery => 'Delivery',
    payments => 'Payments',
    charges => 'Charges',
    staff => 'Staff',
    shifts => 'Shifts',
  };

  /// Whether this tab has fields the Save button writes.
  ///
  /// Charges, Staff and Shifts manage their own rows (or, for Shifts,
  /// nothing at all — it only reads) through their own routes, so a Save at
  /// the bottom of those would be a button that saves the store you are not
  /// looking at. Delivery and Payments are hybrids: Delivery's mode switch
  /// and Payments' method switches go through the main Save, while the rows
  /// underneath each (delivery presets; the card terminal) manage themselves
  /// the same way Charges does — both stay true here.
  bool get savesTheStore => this != charges && this != staff && this != shifts;
}

class _StoreEditorState extends ConsumerState<StoreEditor> {
  final _Tab _tab = _Tab.shifts;

  late final Map<String, TextEditingController> _fields;
  late String _status;
  late bool _isOpen;
  late bool _autoSyncPrice;
  late String _deliveryMode;
  late bool _acceptsOnline;
  late bool _acceptsCard;
  late bool _acceptsCash;
  late bool _acceptsTransfer;
  late bool _acceptsDelivery;
  late bool _acceptsCollect;

  bool _saving = false;
  String? _error;

  /// True while the geocoder is being asked what is at the dropped pin.
  bool _locating = false;

  AdminController get _controller => ref.read(adminControllerProvider.notifier);

  Store get _store => widget.store;

  @override
  void initState() {
    super.initState();
    final s = _store;
    _fields = {
      'name': TextEditingController(text: s.name),
      'slug': TextEditingController(text: s.slug),
      'description': TextEditingController(text: s.description ?? ''),
      'phone': TextEditingController(text: s.phone ?? ''),
      'email': TextEditingController(text: s.email ?? ''),
      'address_line1': TextEditingController(text: s.addressLine1 ?? ''),
      'city': TextEditingController(text: s.city ?? ''),
      'region': TextEditingController(text: s.region ?? ''),
      'postal_code': TextEditingController(text: s.postalCode ?? ''),
      'country': TextEditingController(text: s.country ?? ''),
      'latitude': TextEditingController(text: s.latitude?.toString() ?? ''),
      'longitude': TextEditingController(text: s.longitude?.toString() ?? ''),
      'opens_at': TextEditingController(text: s.opensAt ?? ''),
      'closes_at': TextEditingController(text: s.closesAt ?? ''),
      'prep_time_minutes': TextEditingController(text: '${s.prepTimeMinutes}'),
      'min_order': TextEditingController(text: _amount(s.minOrderCents)),
      'delivery_base': TextEditingController(
        text: _amount(s.deliveryBaseFeeCents),
      ),
      'delivery_per_km': TextEditingController(
        text: _amount(s.deliveryPerKmCents),
      ),
      'delivery_min': TextEditingController(
        text: _amount(s.deliveryMinFeeCents),
      ),
      'delivery_max': TextEditingController(
        text: s.deliveryMaxFeeCents == null
            ? ''
            : _amount(s.deliveryMaxFeeCents!),
      ),
      'delivery_radius': TextEditingController(
        text: s.deliveryRadiusKm?.toString() ?? '',
      ),
      'logo_url': TextEditingController(text: s.logoUrl ?? ''),
      'banner_url': TextEditingController(text: s.bannerUrl ?? ''),
      'theme_primary_color': TextEditingController(
        text: s.themePrimaryColor ?? '',
      ),
      'theme_primary_ink_color': TextEditingController(
        text: s.themePrimaryInkColor ?? '',
      ),
      'theme_font_family': TextEditingController(text: s.themeFontFamily ?? ''),
    };
    _status = s.status;
    _isOpen = s.isOpen;
    _autoSyncPrice = s.autoSyncPrice;
    _deliveryMode = s.deliveryMode;
    _acceptsOnline = s.acceptsOnline;
    _acceptsCard = s.acceptsCard;
    _acceptsCash = s.acceptsCash;
    _acceptsTransfer = s.acceptsTransfer;
    _acceptsDelivery = s.acceptsDelivery;
    _acceptsCollect = s.acceptsCollect;
  }

  static String _amount(int cents) => (cents / 100).toStringAsFixed(2);

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _text(String key) => _fields[key]!.text.trim();

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    // **PageBody already insets by 16.** Everything below used to add another
    // 20 on top of that, so a phone spent 72 of its 360-odd points of width on
    // margins - two full characters of every label - to no purpose. A tablet
    // has the width to spare and reads better with it.
    final inset = Responsive.of(context).pick(2.0, 20.0);

    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        child: PageBody(
          // Wide enough for two fields on a row, not so wide that a label sits
          // under the left thumb with its input at the right hand.
          maxWidth: 760,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BackButton2(
                onPressed: widget.onDismiss,
                child: Text(
                  _store.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.title.copyWith(color: palette.text),
                ),
              ),
              // Padding(
              //   padding: EdgeInsets.symmetric(horizontal: inset),
              //   // Still scrollable: five labels fit a tablet and not a phone.
              //   child: TextTabs<_Tab>(
              //     tabs: _Tab.values,
              //     active: _tab,
              //     label: (t) => t.label,
              //     onSelect: (t) => setState(() => _tab = t),
              //     scrollable: true,
              //   ),
              // ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(inset, 16, inset, 28),
                  children: [
                    ...switch (_tab) {
                      _Tab.details => _detailFields(context),
                      _Tab.location => _locationFields(context),
                      _Tab.trading => _tradingFields(context),
                      _Tab.branding => _brandingFields(context),
                      _Tab.delivery => _deliveryFields(context),
                      _Tab.payments => [
                        ..._paymentMethodFields(context),
                        const SizedBox(height: 20),
                        TerminalPanel(storeId: _store.id),
                      ],
                      _Tab.charges => [
                        CustomChargesPanel(
                          storeId: _store.id,
                          currency: _store.currency,
                        ),
                      ],
                      _Tab.staff => [_StaffPanel(store: _store)],
                      _Tab.shifts => [
                        ShiftHistoryPanel(
                          storeId: _store.id,
                          currency: _store.currency,
                        ),
                      ],
                    },
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: AppText.label.copyWith(color: AppColors.error),
                      ),
                    ],
                  ],
                ),
              ),
              if (_tab.savesTheStore)
                Padding(
                  padding: EdgeInsets.fromLTRB(inset, 0, inset, 20),
                  child: AppButton(
                    label: 'Save changes',
                    loading: _saving,
                    expand: true,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    onPressed: _save,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // --- Details ---------------------------------------------------------------

  List<Widget> _detailFields(BuildContext context) => [
    _field(context, 'Name', 'name'),
    _field(
      context,
      'Slug',
      'slug',
      enabled: false,
      hint:
          'Its address in a URL, fixed when the shop was created. '
          'Every printed code and shared link points at it, so it '
          'cannot be changed.',
    ),
    _field(context, 'Description', 'description', lines: 3),
    _field(context, 'Phone', 'phone', keyboard: TextInputType.phone),
    _field(context, 'Email', 'email', keyboard: TextInputType.emailAddress),
  ];

  // --- Location --------------------------------------------------------------

  List<Widget> _locationFields(BuildContext context) {
    final palette = AppPalette.of(context);
    return [
      // **The map first, the fields under it.**
      //
      // Typing an address and then typing coordinates to match is two chances
      // to be wrong about the same place, and only one of them is checkable -
      // nobody proofreads a latitude. Dropping the pin settles the coordinates,
      // which is what delivery pricing, range checks and dispatch all read, and
      // the address is filled in from it.
      //
      // The fields stay editable afterwards. A geocoder returns what the road
      // network knows, which for a shop in a mall or a spaza on an unnamed
      // street is often close but not what anyone would write down.
      AppButton(
        label: _locating ? 'Finding the address...' : 'Pick on map',
        icon: Icons.map_outlined,
        color: AppColors.secondary,
        expand: true,
        loading: _locating,
        onPressed: _locating ? null : _pickOnMap,
        padding: const EdgeInsets.symmetric(vertical: 13),
      ),
      const SizedBox(height: 14),
      _field(context, 'Street', 'address_line1'),
      _field(context, 'City', 'city'),
      _field(context, 'Province', 'region'),
      _field(context, 'Postal code', 'postal_code'),
      _field(context, 'Country', 'country'),
      const SizedBox(height: 8),
      Text(
        // Not decoration: the delivery fee is per kilometre from this point,
        // and a store with no coordinates quotes every customer the base fee
        // whatever the distance.
        'Coordinates. The delivery fee is measured from here, so a store '
        'without them charges the base fee to everybody.',
        style: AppText.micro.copyWith(color: palette.text2),
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: _field(
              context,
              'Latitude',
              'latitude',
              keyboard: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _field(
              context,
              'Longitude',
              'longitude',
              keyboard: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
            ),
          ),
        ],
      ),
    ];
  }

  /// Drops a pin, then fills the address from it.
  ///
  /// **The coordinates are the answer; the address is a courtesy.** Delivery
  /// pricing, the range check and dispatch all read the pin, so that is what
  /// this sets first and unconditionally. The geocoder is asked afterwards and
  /// is allowed to fail: the platform lookup is missing on some devices and
  /// wrong on plenty of rural addresses, and a shop with a correct pin and a
  /// hand-typed address is in far better shape than one with neither.
  ///
  /// **Only empty fields are filled.** Somebody who has already typed "Shop 14,
  /// Thavhani Mall" should not have it replaced with the street the mall is on,
  /// which is what the geocoder returns and is less useful to a driver.
  Future<void> _pickOnMap() async {
    // **Nearly the whole screen.** A map is the one control where the useful
    // information is what surrounds the pin: at 560x520 a phone showed about
    // two streets, which is enough to confirm a place you have already found
    // and not enough to find one. The margin is there only so it still reads as
    // a layer over the editor rather than a new screen.
    final size = MediaQuery.sizeOf(context);
    final picked = await showDialog<LatLng>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 24),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: StoreLocationPicker(
            onPicked: (p) => Navigator.of(dialogContext).pop(p),
          ),
        ),
      ),
    );

    if (picked == null || !mounted) return;

    setState(() {
      _fields['latitude']!.text = picked.latitude.toString();
      _fields['longitude']!.text = picked.longitude.toString();
      _locating = true;
    });

    try {
      // geocoding 5 moved this off the top level and onto an instance, so the
      // locale can be set per lookup rather than globally.
      final places = await Geocoding().placemarkFromCoordinates(
        picked.latitude,
        picked.longitude,
      );
      if (!mounted) return;

      final place = places.isEmpty ? null : places.first;
      if (place != null) {
        void fill(String key, String? value) {
          final v = (value ?? '').trim();
          if (v.isEmpty) return;
          if (_fields[key]!.text.trim().isNotEmpty) return;
          _fields[key]!.text = v;
        }

        // street is the number and road where the geocoder has both; thoroughfare
        // alone where it does not.
        final street = [
          if ((place.subThoroughfare ?? '').isNotEmpty) place.subThoroughfare!,
          if ((place.thoroughfare ?? '').isNotEmpty) place.thoroughfare!,
        ].join(' ');

        fill('address_line1', street.isEmpty ? place.name : street);
        // locality is the town; subAdministrativeArea catches the rural case
        // where the town name lands there instead.
        fill(
          'city',
          (place.locality ?? '').isNotEmpty
              ? place.locality
              : place.subAdministrativeArea,
        );
        fill('region', place.administrativeArea);
        fill('postal_code', place.postalCode);
        fill('country', place.country);
      }
      setState(() => _locating = false);
    } catch (_) {
      if (!mounted) return;
      // The pin is already set and already saved-able. Nothing to report.
      setState(() => _locating = false);
    }
  }

  // --- Trading ---------------------------------------------------------------

  List<Widget> _tradingFields(BuildContext context) {
    final palette = AppPalette.of(context);
    final currency = _store.currency;

    return [
      // The two switches, together, with the difference spelled out — this is
      // the whole reason the drawer exists.
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Column(
          children: [
            _switchRow(
              context,
              label: _isOpen ? 'Taking orders' : 'Closed',
              detail: _isOpen
                  ? 'Customers can order right now.'
                  : 'Still listed; the app says it is closed. This is the '
                        'one a shop flips at the end of a day.',
              value: _isOpen,
              enabled: _status == 'active',
              onChanged: (v) => setState(() => _isOpen = v),
            ),
            const SizedBox(height: 10),
            _switchRow(
              context,
              label: _status == 'active' ? 'Active' : 'Not trading',
              detail: _status == 'active'
                  ? 'The shop exists on the platform.'
                  : 'Hidden from the app entirely and cannot take orders, '
                        'however the switch above is set. An operator decision.',
              value: _status == 'active',
              onChanged: _setActive,
            ),
            // Only meaningful for a shop selling a franchise's menu — a
            // store with no brand has nothing to sync from.
            if (_store.hasBrand) ...[
              const SizedBox(height: 10),
              _switchRow(
                context,
                label: _autoSyncPrice
                    ? 'Follows brand pricing'
                    : 'Prices locked',
                detail: _autoSyncPrice
                    ? 'A price changed on the brand\'s menu updates here too, '
                          'as long as this shop has never priced that item '
                          'its own way.'
                    : 'Prices here only ever change when somebody here '
                          'changes them — the brand\'s own price edits stop '
                          'here.',
                value: _autoSyncPrice,
                onChanged: (v) => setState(() => _autoSyncPrice = v),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 14),

      Row(
        children: [
          Expanded(child: _field(context, 'Opens', 'opens_at', hint: 'HH:MM')),
          const SizedBox(width: 10),
          Expanded(
            child: _field(context, 'Closes', 'closes_at', hint: 'HH:MM'),
          ),
        ],
      ),
      _field(
        context,
        'Prep time (minutes)',
        'prep_time_minutes',
        keyboard: TextInputType.number,
      ),
      _money(context, 'Minimum order', 'min_order', currency),
    ];
  }

  // --- Branding ------------------------------------------------------------

  /// Logo/banner and the two theme-invariant tokens.css colors, plus a font
  /// — see migration 0053 on live-upskale-labs. Read live by
  /// storefront-template on every load, so a change here reaches a
  /// customer with no rebuild or redeploy — unlike everything the scaffold
  /// skill's tokens.css fallback covers.
  List<Widget> _brandingFields(BuildContext context) {
    return [
      _field(
        context,
        'Logo URL',
        'logo_url',
        hint: 'Shown beside the store name in the storefront\'s header.',
      ),
      _field(
        context,
        'Banner URL',
        'banner_url',
        hint: 'A wide image across the top of the storefront\'s home page.',
      ),
      _field(context, 'Brand color', 'theme_primary_color', hint: '#2563eb'),
      _field(
        context,
        'Text on brand color',
        'theme_primary_ink_color',
        hint: '#ffffff',
      ),
      _field(
        context,
        'Font',
        'theme_font_family',
        hint: 'A CSS font-family value, e.g. ui-sans-serif, system-ui, sans-serif',
      ),
    ];
  }

  // --- Delivery ----------------------------------------------------------

  List<Widget> _deliveryFields(BuildContext context) {
    final palette = AppPalette.of(context);
    final currency = _store.currency;
    final preset = _deliveryMode == 'preset';

    return [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Column(
          children: [
            _switchRow(
              context,
              label: 'Delivery',
              detail: 'Orders sent to the customer.',
              value: _acceptsDelivery,
              onChanged: (v) => setState(() => _acceptsDelivery = v),
            ),
            const SizedBox(height: 14),
            _switchRow(
              context,
              label: 'Pickup',
              detail: 'Orders collected in person.',
              value: _acceptsCollect,
              onChanged: (v) => setState(() => _acceptsCollect = v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),

      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(15),
        ),
        child: _switchRow(
          context,
          label: preset ? 'Named places' : 'Distance formula',
          detail: preset
              ? 'Every place below has its own fixed fee — no distance, no '
                    'calculation.'
              : 'Base + per km, held between the floor and the cap, worked '
                    'out from how far the delivery is.',
          value: preset,
          onChanged: (v) =>
              setState(() => _deliveryMode = v ? 'preset' : 'distance'),
        ),
      ),
      const SizedBox(height: 14),

      if (preset)
        DeliveryPresetsPanel(storeId: _store.id, currency: currency)
      else ...[
        _money(context, 'Base fee', 'delivery_base', currency),
        _money(context, 'Per kilometre', 'delivery_per_km', currency),
        _money(context, 'Never below', 'delivery_min', currency),
        _money(
          context,
          'Never above (blank for no cap)',
          'delivery_max',
          currency,
        ),
        _field(
          context,
          'Delivers within (km)',
          'delivery_radius',
          keyboard: const TextInputType.numberWithOptions(decimal: true),
        ),
      ],
    ];
  }

  // --- Payments ------------------------------------------------------------

  // No enclosing card here, unlike the switches on Trading and Delivery —
  // Payments sits directly above the card-machine list below it (itself
  // unboxed, like Charges, Staff and Shifts), and a big coloured block around
  // just these four rows read as its own separate section when it is really
  // the top of the same one.
  List<Widget> _paymentMethodFields(BuildContext context) {
    return [
      _switchRow(
        context,
        label: 'Online',
        detail: 'Paid in the app through PayFast, once it is switched on '
            'under Payments in Tillset.',
        value: _acceptsOnline,
        onChanged: (v) => setState(() => _acceptsOnline = v),
      ),
      const SizedBox(height: 14),
      _switchRow(
        context,
        label: 'Card',
        detail: 'Paid on the card machine below.',
        value: _acceptsCard,
        onChanged: (v) => setState(() => _acceptsCard = v),
      ),
      const SizedBox(height: 14),
      _switchRow(
        context,
        label: 'Cash',
        detail: 'Paid over the counter, into the till drawer.',
        value: _acceptsCash,
        onChanged: (v) => setState(() => _acceptsCash = v),
      ),
      const SizedBox(height: 14),
      _switchRow(
        context,
        label: 'Transfer',
        detail: 'Paid by bank transfer, confirmed by staff.',
        value: _acceptsTransfer,
        onChanged: (v) => setState(() => _acceptsTransfer = v),
      ),
    ];
  }

  Future<void> _setActive(bool active) async {
    if (!active) {
      final go = await confirmAction(
        context,
        title: 'Stop ${_store.name} trading?',
        detail:
            'It disappears from the customer app and cannot take an '
            'order until somebody turns it back on. Orders already in the '
            'kitchen are unaffected.',
        confirmLabel: 'Stop trading',
      );
      if (!go) return;
    }
    setState(() {
      _status = active ? 'active' : 'inactive';
      // A shop that is not trading is not open, whatever the other switch
      // said a moment ago.
      if (!active) _isOpen = false;
    });
  }

  // --- Saving ----------------------------------------------------------------

  /// Sends only what changed.
  ///
  /// PATCH is three-state — absent leaves the column, null clears it, a value
  /// sets it — so an empty text box means "clear this", and an unchanged one
  /// means "do not mention it". Sending the whole object would clobber an edit
  /// somebody else made while this drawer was open.
  Future<void> _save() async {
    final changes = <String, dynamic>{};

    void text(String key, String? current, [String? field]) {
      final now = _text(key);
      if (now == (current ?? '')) return;
      changes[field ?? key] = now.isEmpty ? null : now;
    }

    void required(String key, String current) {
      final now = _text(key);
      if (now.isEmpty || now == current) return;
      changes[key] = now;
    }

    void number(String key, double? current, [String? field]) {
      final raw = _text(key);
      final now = raw.isEmpty ? null : double.tryParse(raw);
      if (now == current) return;
      changes[field ?? key] = now;
    }

    void cents(String key, int current, String field) {
      final now = parseAmountToCents(_text(key));
      if (now == current) return;
      changes[field] = now;
    }

    final s = _store;
    required('name', s.name);
    // No slug. The field is read-only above and the server refuses the key
    // outright, so sending an unchanged one would only be a 422 waiting for
    // the day somebody makes the field editable again.
    text('description', s.description);
    text('phone', s.phone);
    text('email', s.email);
    text('address_line1', s.addressLine1);
    text('city', s.city);
    text('region', s.region);
    text('postal_code', s.postalCode);
    text('country', s.country);
    number('latitude', s.latitude);
    number('longitude', s.longitude);
    text('opens_at', s.opensAt);
    text('closes_at', s.closesAt);
    number('delivery_radius', s.deliveryRadiusKm, 'delivery_radius_km');
    text('logo_url', s.logoUrl);
    text('banner_url', s.bannerUrl);
    text('theme_primary_color', s.themePrimaryColor);
    text('theme_primary_ink_color', s.themePrimaryInkColor);
    text('theme_font_family', s.themeFontFamily);

    final prep = int.tryParse(_text('prep_time_minutes'));
    if (prep != null && prep != s.prepTimeMinutes) {
      changes['prep_time_minutes'] = prep;
    }

    cents('min_order', s.minOrderCents, 'min_order_cents');
    cents('delivery_base', s.deliveryBaseFeeCents, 'delivery_base_fee_cents');
    cents('delivery_per_km', s.deliveryPerKmCents, 'delivery_per_km_cents');
    cents('delivery_min', s.deliveryMinFeeCents, 'delivery_min_fee_cents');

    // Blank means no cap, which is a null rather than a zero — zero would cap
    // every delivery at nothing.
    final maxRaw = _text('delivery_max');
    final maxCents = maxRaw.isEmpty ? null : parseAmountToCents(maxRaw);
    if (maxCents != s.deliveryMaxFeeCents) {
      changes['delivery_max_fee_cents'] = maxCents;
    }

    if (_status != s.status) changes['status'] = _status;
    if (_isOpen != s.isOpen) changes['is_open'] = _isOpen;
    if (_autoSyncPrice != s.autoSyncPrice) {
      changes['auto_sync_price'] = _autoSyncPrice;
    }
    if (_deliveryMode != s.deliveryMode) {
      changes['delivery_mode'] = _deliveryMode;
    }
    if (_acceptsOnline != s.acceptsOnline) {
      changes['accepts_online'] = _acceptsOnline;
    }
    if (_acceptsCard != s.acceptsCard) changes['accepts_card'] = _acceptsCard;
    if (_acceptsCash != s.acceptsCash) changes['accepts_cash'] = _acceptsCash;
    if (_acceptsDelivery != s.acceptsDelivery) {
      changes['accepts_delivery'] = _acceptsDelivery;
    }
    if (_acceptsCollect != s.acceptsCollect) {
      changes['accepts_collect'] = _acceptsCollect;
    }
    if (_acceptsTransfer != s.acceptsTransfer) {
      changes['accepts_transfer'] = _acceptsTransfer;
    }

    if (changes.isEmpty) {
      widget.onDismiss();
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await _controller.updateStore(s.id, changes);
      if (mounted) widget.onDismiss();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.isValidation
            ? e.fields.entries.map((f) => '${f.key} ${f.value}').join(', ')
            : e.displayMessage;
      });
    }
  }

  // --- Small pieces ----------------------------------------------------------

  Widget _field(
    BuildContext context,
    String label,
    String key, {
    String? hint,
    int lines = 1,
    TextInputType? keyboard,
    bool enabled = true,
  }) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.label.copyWith(color: palette.text2)),
          const SizedBox(height: 5),
          AppInput(
            controller: _fields[key]!,
            fill: palette.bg2,
            maxLines: lines,
            keyboardType: keyboard,
            enabled: enabled,
          ),
          if (hint != null) ...[
            const SizedBox(height: 3),
            Text(hint, style: AppText.micro.copyWith(color: palette.text2)),
          ],
        ],
      ),
    );
  }

  Widget _money(
    BuildContext context,
    String label,
    String key,
    String currency,
  ) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: AppText.label.copyWith(color: palette.text2),
                ),
                const SizedBox(height: 5),
                AppInput(
                  controller: _fields[key]!,
                  fill: palette.bg2,
                  placeholder: '0.00',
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
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              currency,
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _switchRow(
    BuildContext context, {
    required String label,
    required String detail,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool enabled = true,
  }) {
    final palette = AppPalette.of(context);
    return Row(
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
              Text(detail, style: AppText.micro.copyWith(color: palette.text2)),
            ],
          ),
        ),
        Switch(
          value: value,
          activeThumbColor: AppColors.primary,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}

/// Who can open this store, and adding somebody.
class _StaffPanel extends ConsumerStatefulWidget {
  const _StaffPanel({required this.store});

  final Store store;

  @override
  ConsumerState<_StaffPanel> createState() => _StaffPanelState();
}

class _StaffPanelState extends ConsumerState<_StaffPanel> {
  @override
  void initState() {
    super.initState();
    ref.read(adminControllerProvider.notifier).loadStaff(widget.store.id);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final state = ref.watch(adminControllerProvider);
    final controller = ref.read(adminControllerProvider.notifier);
    final staff = state.staff[widget.store.id];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (staff == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Loading(size: 26),
          )
        else if (staff.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'Nobody can open this store yet.',
              style: AppText.label.copyWith(color: palette.text2),
            ),
          )
        else
          for (final member in staff)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          member.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body.copyWith(color: palette.text),
                        ),
                        Text(
                          member.role,
                          style: AppText.micro.copyWith(color: palette.text2),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Till access code',
                    onPressed: state.busy
                        ? null
                        : () => _setCode(context, member),
                    icon: Icon(Icons.dialpad, size: 18, color: palette.text2),
                  ),
                  IconButton(
                    tooltip: 'Remove',
                    onPressed: state.busy
                        ? null
                        : () async {
                            final go = await confirmAction(
                              context,
                              title: 'Remove ${member.label}?',
                              detail:
                                  'They lose the queue, the till and the '
                                  'menu for this store the next time the app '
                                  'checks their roles.',
                              confirmLabel: 'Remove',
                            );
                            if (go) {
                              await controller.revokeStaff(
                                widget.store.id,
                                member.userId,
                              );
                            }
                          },
                    icon: const Icon(
                      Icons.person_remove_outlined,
                      size: 18,
                      color: AppColors.error,
                    ),
                  ),
                ],
              ),
            ),

        const SizedBox(height: 14),

        // **A button, not a form sitting open.**
        //
        // The form was five fields and a role picker permanently below the
        // staff list, so the thing this panel is FOR — seeing who can open
        // this shop — was a footnote under the thing you do occasionally.
        AppButton(
          label: 'Add a staff member',
          icon: Icons.person_add_alt,
          color: AppColors.secondary,
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 13),
          onPressed: state.busy ? null : () => _add(context),
        ),

        if (state.notice != null) ...[
          const SizedBox(height: 10),
          Text(
            state.notice!,
            style: AppText.label.copyWith(color: palette.text2),
          ),
        ],
      ],
    );
  }

  /// Gives one member the code they use to take the till.
  ///
  /// Four to eight digits, and unique within this shop — that is what makes
  /// "who typed this?" answerable from the code alone. It is stored as a keyed
  /// MAC rather than as the digits, so nobody, including an operator looking at
  /// the database, can read it back; the only way to change it is to set a new
  /// one, which is what this does.
  Future<void> _setCode(BuildContext context, StoreStaff member) async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => _AccessCodeDialog(name: member.label),
    );
    if (code == null || !mounted) return;

    await ref
        .read(adminControllerProvider.notifier)
        .setAccessCode(widget.store.id, member.userId, code);
  }

  /// Collects the new member, then grants.
  ///
  /// A dialog rather than the app's own AppModal: that one sizes itself from
  /// the box its parent hands it, and this panel lives inside the editor's
  /// scrolling list -- so a sheet here would be laid out inside a column of
  /// staff rows rather than over the page.
  Future<void> _add(BuildContext context) async {
    final entry = await showDialog<NewStaff>(
      context: context,
      builder: (_) => const NewStaffDialog(),
    );
    if (entry == null || !mounted) return;

    await ref
        .read(adminControllerProvider.notifier)
        .grantStaff(
          widget.store.id,
          email: entry.email,
          role: entry.role,
          password: entry.password,
          name: entry.name,
        );
  }
}

/// Setting somebody's till code.
class _AccessCodeDialog extends StatefulWidget {
  const _AccessCodeDialog({required this.name});

  final String name;

  @override
  State<_AccessCodeDialog> createState() => _AccessCodeDialogState();
}

class _AccessCodeDialogState extends State<_AccessCodeDialog> {
  final _code = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  /// Mirrors the server's rule, so an operator is told before a round trip
  /// rather than after one. The weak list is short on both sides on purpose:
  /// it stops the reflexive choices, not a determined one.
  static const _weak = {
    '0000',
    '1111',
    '2222',
    '3333',
    '4444',
    '5555',
    '6666',
    '7777',
    '8888',
    '9999',
    '1234',
    '4321',
    '0123',
    '1212',
    '6969',
    '123456',
    '12345678',
    '87654321',
    '00000000',
  };

  void _submit() {
    final code = _code.text.trim();

    final problem = switch (true) {
      _ when code.length < 4 || code.length > 8 => 'A code is 4 to 8 digits.',
      _ when !RegExp(r'^[0-9]+$').hasMatch(code) =>
        'Digits only — it is typed on a number pad.',
      _ when _weak.contains(code) =>
        'That code is too easy to guess. Pick another.',
      _ => null,
    };
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }

    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return AlertDialog(
      backgroundColor: palette.card,
      title: Text(
        'Till code for ${widget.name}',
        style: AppText.bodyStrong.copyWith(color: palette.text),
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AppInput(
              controller: _code,
              placeholder: '4 to 8 digits',
              fill: palette.bg2,
              autofocus: true,
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 8),
            Text(
              'They type this to take the till at the start of a shift. Give '
              'it to them directly — it cannot be read back afterwards, only '
              'replaced.',
              style: AppText.micro.copyWith(color: palette.text2),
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
          label: 'Set code',
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          onPressed: _submit,
        ),
      ],
    );
  }
}

/// What the dialog collects.
