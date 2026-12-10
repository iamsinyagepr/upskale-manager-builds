import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/providers.dart';
import '../../models/catalogue.dart';
import '../../models/dispatch.dart';

/// Whether this shop is taking orders, and whether anybody can deliver them.
///
/// The two belong together because they are asked together. "Should we still
/// be open?" is answered by the queue in front of the person and by whether a
/// driver exists to carry the next delivery — and until now the second half
/// was invisible from the till, so a shop found out by watching an order sit
/// unassigned.
class StoreStatus {
  const StoreStatus({
    this.store,
    this.availability = DispatchAvailability.none,
    this.driversKnown = false,
    this.loading = true,
    this.busy = false,
    this.error,
  });

  final Store? store;

  /// [DispatchAvailability.none] both when nobody is on shift and when the
  /// count could not be fetched. [driversKnown] separates them, so a missing
  /// answer hides the chip instead of claiming there are no drivers.
  final DispatchAvailability availability;

  final bool driversKnown;

  /// The first load. Distinct from [busy], which is a switch being flipped.
  final bool loading;

  /// A toggle in flight. The switch is disabled while it is true, so a double
  /// tap cannot send two opposite requests.
  final bool busy;

  final Object? error;

  bool get isOpen => store?.isOpen ?? false;

  StoreStatus copyWith({
    Store? store,
    DispatchAvailability? availability,
    bool? driversKnown,
    bool? loading,
    bool? busy,
    Object? error,
    bool clearError = false,
  }) => StoreStatus(
    store: store ?? this.store,
    availability: availability ?? this.availability,
    driversKnown: driversKnown ?? this.driversKnown,
    loading: loading ?? this.loading,
    busy: busy ?? this.busy,
    error: clearError ? null : (error ?? this.error),
  );
}

class StoreStatusController extends StateNotifier<StoreStatus> {
  StoreStatusController(this._ref, this._storeId) : super(const StoreStatus()) {
    load();
    // Drivers go on and off shift while a shop is open, so the count is worth
    // re-asking. A minute is slow enough to be free and quick enough that
    // "nobody can deliver" does not go unnoticed through a lunch rush.
    _poll = Timer.periodic(
      const Duration(minutes: 1),
      (_) => _refreshDrivers(),
    );
  }

  final Ref _ref;
  final String _storeId;
  Timer? _poll;

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    final backend = _ref.read(backendProvider);

    // **Separately, and that matters.** These are two questions with two
    // answers, and one failing must not take the other down with it: a server
    // that cannot count drivers can still say whether the shop is open, and a
    // combined failure would leave the switch rendering "Closed" for a shop
    // that is trading. The driver count is the newer route and so the likelier
    // of the two to be missing.
    final store = await _load(() => backend.store(_storeId));
    final drivers = await _load(() => backend.dispatchAvailability(_storeId));

    if (!mounted) return;
    state = StoreStatus(
      store: store ?? state.store,
      availability: drivers ?? DispatchAvailability.none,
      driversKnown: drivers != null,
      loading: false,
      // Only the store failing is worth reporting: without it there is no
      // switch to show. A missing driver count simply hides that one chip.
      error: store == null ? _lastError : null,
    );
  }

  Object? _lastError;

  /// Runs one call, keeping its failure rather than throwing, so the caller can
  /// decide what a partial answer means.
  Future<T?> _load<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on ApiException catch (e) {
      _lastError = e;
      return null;
    }
  }

  /// Re-reads only the driver count, for the poll. A failure here is dropped:
  /// a stale count is better than an error banner over a working queue.
  Future<void> _refreshDrivers() async {
    try {
      final availability = await _ref
          .read(backendProvider)
          .dispatchAvailability(_storeId);
      if (!mounted) return;
      state = state.copyWith(availability: availability, driversKnown: true);
    } on ApiException {
      // Kept as it was.
    }
  }

  /// Opens or closes the shop.
  ///
  /// The server's answer replaces the local one rather than the requested
  /// value being assumed: a shop can also be closed by its trading hours or
  /// suspended by an operator, and the switch must show what is true rather
  /// than what was asked for.
  Future<void> setOpen(bool open) async {
    if (state.busy) return;
    state = state.copyWith(busy: true, clearError: true);
    try {
      final store = await _ref
          .read(backendProvider)
          .setStoreOpen(_storeId, open);
      if (!mounted) return;
      state = state.copyWith(store: store, busy: false);
    } on ApiException catch (e) {
      if (!mounted) return;
      state = state.copyWith(busy: false, error: e);
    }
  }
}

final storeStatusProvider =
    StateNotifierProvider.family<StoreStatusController, StoreStatus, String>(
      (ref, storeId) => StoreStatusController(ref, storeId),
    );
