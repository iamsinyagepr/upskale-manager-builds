import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/providers.dart';
import '../../models/catalogue.dart';
import '../pos/custom_charges.dart';
import '../../core/security/hardening.dart';

/// One movement of physical cash.
class CashMovement {
  const CashMovement({
    required this.cents,
    required this.reason,
    required this.at,
  });

  /// Positive into the drawer, negative out of it.
  final int cents;

  final String reason;
  final DateTime at;

  Map<String, dynamic> toJson() => {
    'cents': cents,
    'reason': reason,
    'at': at.toIso8601String(),
  };

  factory CashMovement.fromJson(Map<String, dynamic> j) => CashMovement(
    cents: (j['cents'] as num?)?.toInt() ?? 0,
    reason: j['reason'] as String? ?? '',
    at: DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.now(),
  );
}

/// What is in the drawer, and how it got there.
class CashDrawer {
  const CashDrawer({this.cents = 0, this.movements = const []});

  final int cents;
  final List<CashMovement> movements;
}

/// The physical cash at this till.
///
/// **Entirely local, and correctly so.** The server records orders and
/// payments; what is in the drawer is a fact about a room, not about the
/// business — two tills at one shop have two drawers, and neither is the
/// company's cash position. The reference keeps it in the session for the same
/// reason.
///
/// It exists to stop one specific mistake: giving cash back that the drawer
/// does not contain. Everything else it enables — a float at the start of a
/// shift, a tally at the end — falls out of keeping the same number honest.
class CashDrawerController extends StateNotifier<CashDrawer> {
  /// [key] is where the total is kept: the plain key, or one per server
  /// (hardened, M-S02), which takes over the plain one's total the first time.
  CashDrawerController(this._prefs, {String key = _plainKey})
    : _key = key,
      super(const CashDrawer()) {
    if (key != _plainKey && _prefs.getString(key) == null) {
      final old = _prefs.getString(_plainKey);
      if (old != null) {
        unawaited(_prefs.setString(key, old));
        unawaited(_prefs.remove(_plainKey));
      }
    }
    _restore();
  }

  final SharedPreferences _prefs;
  static const _plainKey = 'onln.drawer';
  final String _key;

  /// Adds a float, or records a movement. Negative takes cash out.
  Future<void> record(int cents, String reason) async {
    final movement = CashMovement(
      cents: cents,
      reason: reason,
      at: DateTime.now(),
    );
    state = CashDrawer(
      cents: state.cents + cents,
      movements: [...state.movements, movement],
    );
    await _persist();
  }

  /// Starts a fresh drawer for a shift that has just opened, discarding
  /// whatever was left over from before.
  ///
  /// A plain [record] would add the new float on top of whatever this device
  /// still remembered — right after a clean cash-up, but wrong the moment a
  /// shift ends any other way (the app killed, the tablet handed to a
  /// different cashier mid-shift). A new shift's count is a fact about right
  /// now, not about whatever this device happened to be holding.
  Future<void> openWith(int openingFloatCents) async {
    state = CashDrawer(
      cents: openingFloatCents,
      movements: [
        CashMovement(
          cents: openingFloatCents,
          reason: 'Opening float',
          at: DateTime.now(),
        ),
      ],
    );
    await _persist();
  }

  /// Ends the shift: the drawer goes back to nothing and the movements clear.
  ///
  /// The orders themselves are on the server and are not touched — this only
  /// forgets what was in a physical box.
  Future<void> reset() async {
    state = const CashDrawer();
    await _persist();
  }

  void _restore() {
    final raw = _prefs.getString(_key);
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      state = CashDrawer(
        cents: (decoded['cents'] as num?)?.toInt() ?? 0,
        movements: (decoded['movements'] as List? ?? const [])
            .cast<Map<String, dynamic>>()
            .map(CashMovement.fromJson)
            .toList(),
      );
    } on FormatException {
      // A corrupted drawer file is worth losing rather than failing a launch
      // over; the operator counts the notes and adds a float again.
    }
  }

  Future<void> _persist() => _prefs.setString(
    _key,
    jsonEncode({
      'cents': state.cents,
      'movements': [for (final m in state.movements) m.toJson()],
    }),
  );
}

final cashDrawerProvider = StateNotifierProvider<CashDrawerController, CashDrawer>(
  (ref) => CashDrawerController(
    ref.watch(sharedPreferencesProvider),
    key: ref.watch(secretStoreProvider) == null
        ? 'onln.drawer'
        : 'onln.drawer:${originOf(ref.watch(appConfigProvider.select((c) => c.baseUrl)))}',
  ),
);

/// Every one of a store's own custom charges that a counter sale of
/// [service] would trigger, paid by [paymentMethod] — cashback, flash or
/// airtime's own service fee, and separately whatever this shop charges for
/// accepting that payment method (a transfer fee, say). Both can fire on
/// the same sale — a Flash voucher paid by transfer owes both — so this
/// returns every match rather than just one, mirroring priceService in the
/// Go backend, which prices a counter sale exactly the same way.
///
/// [paymentMethod] is null before a tender is chosen (Cash back never asks,
/// it is always card — see cashback_screen.dart), which is fine: a
/// payment-method charge simply cannot match yet.
///
/// Family-keyed on the triple because a shop may charge for cash back and
/// not for a voucher. Built on [customChargesProvider], the same source the
/// till's merchandise checkout reads — cashback/flash/airtime fees used to
/// come from a separate store_service_charges table (see the old
/// ServiceCharge model) until the two were folded into one.
final serviceChargeProvider =
    FutureProvider.family<
      List<CustomCharge>,
      ({String storeId, String service, String? paymentMethod})
    >((ref, key) async {
      final charges = await ref.watch(
        customChargesProvider(key.storeId).future,
      );
      return [
        for (final charge in charges)
          // Every condition together, as priceService: the service's own
          // fee (alone, or only when paid a certain way), and the shop's fee
          // for the payment method alone.
          if (charge.enabled &&
              (charge.serviceKinds.isNotEmpty || charge.paymentOnly) &&
              charge.triggerMatches(
                paymentMethod: key.paymentMethod,
                itemsSubtotalCents: 0,
                serviceKind: key.service,
              ))
            charge,
      ];
    });
