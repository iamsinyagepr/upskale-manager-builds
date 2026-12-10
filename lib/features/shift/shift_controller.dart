import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/backend/api_exception.dart';
import '../../core/config/app_config.dart';
import '../../core/offline_code_cache.dart';
import '../../core/providers.dart';
import '../../core/sync/sync_queue.dart';
import '../../models/shift.dart';
import '../auth/password_session.dart';
import '../cashback/cash_service.dart';
import '../pos/checkout_controller.dart' show syncQueueProvider;
import '../../core/security/hardening.dart';

const _uuid = Uuid();

/// Marks a [Shift.id] this device minted itself, for a shift whose real open
/// has not synced yet — see ShiftController.open. Never sent anywhere; it
/// only has to be recognisable to this device, and prefixed rather than a
/// bare uuid so `mine.id.startsWith(_localShiftPrefix)` is enough to tell
/// the two kinds apart without a separate flag to keep in step.
const _localShiftPrefix = 'local-';

/// Whether cashing up should take the session with it.
///
/// **On a counter it has to.** The session and the shift are one act there -
/// the code that opens the drawer is the credential - so leaving the last
/// cashier signed in after their cash-up would ring the next person's sales up
/// against somebody who has gone home. The keypad coming back IS the handover.
///
/// **Anywhere else it must not.** An administrator clearing a shift that a
/// cashier left open is closing somebody else's drawer from their own device,
/// and they are one of exactly two people the server permits to do it. Signing
/// them out of the app as a reward for tidying up made the only fix for a
/// stranded till cost the person applying it their session.
///
/// [isMine] covers the third case: somebody who took the till on their own
/// tablet by typing a code. That code replaced whatever session the device
/// held, so the cash-up has to end it, exactly as on a counter.
bool cashUpEndsSession({
  required DeviceRole? deviceRole,
  required bool isMine,
}) => deviceRole == DeviceRole.counter || isMine;

/// Who is on the till, from the device's point of view.
///
/// **The till waits rather than assuming.** Before this, a device was signed in
/// as whoever last used it for as long as the token lasted, so the morning
/// cashier inherited the night cashier's identity and every sale they made was
/// recorded against the wrong person. Now the device holds a store and asks who
/// has arrived.
class ShiftState {
  const ShiftState({
    this.current,
    this.mine,
    this.loading = true,
    this.busy = false,
    this.error,
  });

  /// Whoever is on the till, if anybody. Read from the unauthenticated route,
  /// so this is known even when nobody is signed in on this device.
  final CurrentShift? current;

  /// The shift this device opened, once it has. Distinct from [current]: a
  /// device can see that somebody else is on the till without being them.
  final Shift? mine;

  final bool loading;
  final bool busy;
  final Object? error;

  bool get isOpen => current != null;

  /// Whether this device is the one working the open shift.
  bool get isMine => mine != null && current?.id == mine!.id;

  /// Whether the shift this device opened is still only a local record,
  /// queued to become real the next time the network is back — see
  /// ShiftController.open. A cash-up against a pending shift shows a
  /// provisional total rather than the server's, because the server does
  /// not know this shift exists yet.
  bool get pendingSync => mine != null && mine!.id.startsWith(_localShiftPrefix);

  ShiftState copyWith({
    CurrentShift? current,
    Shift? mine,
    bool? loading,
    bool? busy,
    Object? error,
    bool clearCurrent = false,
    bool clearMine = false,
    bool clearError = false,
  }) => ShiftState(
    current: clearCurrent ? null : (current ?? this.current),
    mine: clearMine ? null : (mine ?? this.mine),
    loading: loading ?? this.loading,
    busy: busy ?? this.busy,
    error: clearError ? null : (error ?? this.error),
  );
}

class ShiftController extends StateNotifier<ShiftState> {
  ShiftController(this._ref, this._storeId) : super(const ShiftState()) {
    load();
    // A handover can happen on another device — a manager cashing somebody out
    // from the back office — and this screen would otherwise sit on a keypad
    // for a till that is already open.
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => load());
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
    try {
      final current = await _ref.read(backendProvider).currentShift(_storeId);
      if (!mounted) return;
      state = state.copyWith(
        current: current,
        clearCurrent: current == null,
        loading: false,
        clearError: true,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      state = state.copyWith(loading: false, error: e);
    }
  }

  /// Takes over the till.
  ///
  /// The session that comes back replaces whatever this device was holding —
  /// which is the whole point: from here on, every sale is recorded against
  /// the person who just typed their code.
  ///
  /// **Falls back to a local, provisional open when the code can't be
  /// checked live.** The server is the only thing that knows whose code this
  /// is — there is no way around calling it — but a code that opened a
  /// shift here before is remembered (see OfflineCodeCache), and replaying
  /// that identity lets the till start working immediately, with the real
  /// open queued for whenever the network is back. See [pendingSync].
  Future<bool> open({
    required String accessCode,
    required int openingFloatCents,
  }) async {
    if (state.busy) return false;
    state = state.copyWith(busy: true, clearError: true);

    try {
      final opened = await _ref
          .read(backendProvider)
          .openShift(
            _storeId,
            accessCode: accessCode,
            openingFloatCents: openingFloatCents,
          );

      await OfflineCodeCache.of(_ref.read(sharedPreferencesProvider), _ref.read(secretStoreProvider), _ref.read(appConfigProvider).baseUrl).remember(
        _storeId,
        accessCode,
        StaffSession(
          token: opened.token,
          expiresAt: opened.expiresAt,
          userId: opened.shift.userId,
          name: opened.shift.cashierName ?? '',
        ),
      );
      _ref.read(offlineAdoptedProvider.notifier).state = false;
      await _adopt(opened.shift, opened.token, opened.expiresAt, openingFloatCents);
      return true;
    } on ApiException catch (e) {
      if (!e.isTransient) {
        if (!mounted) return false;
        state = state.copyWith(busy: false, error: e);
        return false;
      }

      final cached = OfflineCodeCache.of(
        _ref.read(sharedPreferencesProvider),
        _ref.read(secretStoreProvider),
        _ref.read(appConfigProvider).baseUrl,
      ).find(_storeId, accessCode);
      if (cached == null) {
        if (!mounted) return false;
        state = state.copyWith(busy: false, error: e);
        return false;
      }

      return _openOffline(
        accessCode: accessCode,
        openingFloatCents: openingFloatCents,
        identity: cached,
      );
    }
  }

  /// Takes the till over on a code this device has seen work before,
  /// without a network call — see [open].
  Future<bool> _openOffline({
    required String accessCode,
    required int openingFloatCents,
    required StaffSession identity,
  }) async {
    final localShiftId = '$_localShiftPrefix${_uuid.v4()}';
    final now = DateTime.now();

    await _ref.read(syncQueueProvider).enqueue(
      QueuedMutation(
        id: localShiftId,
        kind: MutationKind.shiftOpen,
        body: {
          'store_id': _storeId,
          'access_code': accessCode,
          'opening_float_cents': openingFloatCents,
        },
        attempts: 0,
        status: MutationStatus.pending,
        createdAt: now,
      ),
    );

    _ref.read(offlineAdoptedProvider.notifier).state = true;
    final shift = Shift(
      id: localShiftId,
      storeId: _storeId,
      userId: identity.userId,
      openedAt: now,
      openingFloatCents: openingFloatCents,
      cashierName: identity.name.isEmpty ? null : identity.name,
    );
    // Reuses whatever token this code last issued — still valid, since a
    // session outlives any one shift. The real open queued above will issue
    // a fresh one once it lands, which passwordSessionProvider adopts the
    // same way any other sign-in does.
    await _adopt(shift, identity.token, identity.expiresAt, openingFloatCents);
    return true;
  }

  Future<void> _adopt(
    Shift shift,
    String token,
    DateTime expiresAt,
    int openingFloatCents,
  ) async {
    await _ref
        .read(passwordSessionProvider.notifier)
        .adopt(
          token: token,
          expiresAt: expiresAt,
          userId: shift.userId,
          displayName: shift.cashierName,
        );

    // The till's cash figure starts at the float just counted in, not at
    // whatever this device's drawer last remembered.
    await _ref.read(cashDrawerProvider.notifier).openWith(openingFloatCents);

    if (!mounted) return;
    state = state.copyWith(
      mine: shift,
      current: CurrentShift(
        id: shift.id,
        openedAt: shift.openedAt,
        cashierName: shift.cashierName ?? 'On the till',
      ),
      busy: false,
    );
  }

  /// What the open shift has taken so far, for the cash-up screen.
  Future<ShiftSummary?> summary() async {
    final id = state.current?.id;
    if (id == null) return null;
    // A local placeholder names nothing the server has ever heard of —
    // asking it would just fail. Null here reads to the cash-up screen the
    // same as "nothing to show yet", which is the truth: there is no
    // server-side takings figure until the open itself has synced.
    if (state.pendingSync) return null;
    try {
      return await _ref.read(backendProvider).shiftSummary(id);
    } on ApiException catch (e) {
      if (mounted) state = state.copyWith(error: e);
      return null;
    }
  }

  /// Counts out and hands the till back.
  ///
  /// The session goes with it where the session WAS the shift — see
  /// [cashUpEndsSession]. A cashier who has cashed out must not still be able
  /// to ring up a sale, and leaving the token behind on the counter is exactly
  /// how the next person's takings land on the last person's cash-up.
  ///
  /// **Queued, not called live, whenever the server cannot be asked right
  /// now — including when the shift itself is still [pendingSync].** The
  /// summary that comes back in that case is [ShiftCloseResult.provisional]:
  /// the real totals live on the server and are not known until the close
  /// (and, if it hadn't already, the open before it) actually reaches it.
  Future<ShiftCloseResult?> close({
    required int countedCashCents,
    String? notes,
  }) async {
    final id = state.current?.id;
    if (id == null || state.busy) return null;

    state = state.copyWith(busy: true, clearError: true);

    // A shift still pendingSync has no real id to close live yet — see
    // open() — so it skips straight to the queue below. Anything else tries
    // live first, exactly like open() does: there is no reliable "we are
    // definitely offline" read to act on ahead of time (the connection
    // watcher's own state starts unknown, not offline), so the attempt
    // itself is what tells us.
    if (!state.pendingSync) {
      try {
        final summary = await _ref
            .read(backendProvider)
            .closeShift(id, countedCashCents: countedCashCents, notes: notes);
        await _finishClose();
        return ShiftCloseResult(summary: summary, provisional: false);
      } on ApiException catch (e) {
        if (!e.isTransient) {
          if (!mounted) return null;
          state = state.copyWith(busy: false, error: e);
          return null;
        }
        // Fall through to the queued path below: the attempt just made is
        // exactly as good as one made offline from the start.
      }
    }

    // A provisional close needs this device's own record of the shift — its
    // opening float, who it belongs to — to build a summary from. An admin
    // closing a shift THEY did not open on THIS device has no such record
    // (state.mine is somebody else's), and nothing local to estimate from,
    // so that case waits for the network rather than guessing at a
    // stranger's takings.
    final shift = state.mine;
    if (shift == null) {
      if (!mounted) return null;
      state = state.copyWith(
        busy: false,
        error: ApiException(
          0,
          'offline',
          'No connection to the server.',
          const {},
        ),
      );
      return null;
    }

    // Captured now, before _finishClose signs this device out — the queued
    // close still needs a token that authorises it as this shift's cashier
    // whenever it actually reaches the server, which may be well after this
    // device (or a completely different cashier on it) has moved on. See
    // TipTapBackend.closeShift's authToken.
    final authToken = _ref.read(passwordSessionProvider)?.token;

    final localCloseId = _uuid.v4();
    await _ref.read(syncQueueProvider).enqueue(
      QueuedMutation(
        id: localCloseId,
        kind: MutationKind.shiftClose,
        body: {
          'shift_id': state.pendingSync
              ? SyncQueue.pendingShiftRef(shift.id)
              : id,
          'counted_cash_cents': countedCashCents,
          'notes': notes,
          'auth_token': authToken,
        },
        attempts: 0,
        status: MutationStatus.pending,
        createdAt: DateTime.now(),
      ),
    );

    // The expected figure is exact even offline — see cash_service.dart's
    // CashDrawer, which has been tracking the float plus every cash
    // movement since this shift opened. What's missing is everything the
    // server would otherwise add: card/other takings, items sold, stock
    // moved. That is real information, not a rounding gap, which is why
    // this is shown as provisional rather than as the answer.
    final expected = _ref.read(cashDrawerProvider).cents;
    final closedShift = Shift(
      id: shift.id,
      storeId: shift.storeId,
      userId: shift.userId,
      openedAt: shift.openedAt,
      closedAt: DateTime.now(),
      openingFloatCents: shift.openingFloatCents,
      countedCashCents: countedCashCents,
      notes: notes,
      cashierName: shift.cashierName,
    );
    final provisional = ShiftSummary(
      shift: closedShift,
      takings: const ShiftTakings(),
      expectedCashCents: expected,
      varianceCents: countedCashCents - expected,
    );

    await _finishClose();
    return ShiftCloseResult(summary: provisional, provisional: true);
  }

  /// The bookkeeping every close shares, whether it just happened live or
  /// was only just queued: the session and the local drawer both belong to
  /// this shift, and both end the moment it does, regardless of whether the
  /// server has heard about it yet.
  Future<void> _finishClose() async {
    if (cashUpEndsSession(
      deviceRole: _ref.read(appConfigProvider).deviceRole,
      isMine: state.isMine,
    )) {
      await _ref.read(passwordSessionProvider.notifier).signOut();
    }

    // Handed back. Whatever this drawer counted belongs to the shift that
    // just closed, not to whoever opens the till next.
    await _ref.read(cashDrawerProvider.notifier).reset();

    if (!mounted) return;
    state = state.copyWith(busy: false, clearCurrent: true, clearMine: true);
  }
}

/// What closing a shift produced.
class ShiftCloseResult {
  const ShiftCloseResult({required this.summary, required this.provisional});

  final ShiftSummary summary;

  /// True when [summary] was computed on this device because the close
  /// (and possibly the open before it) is still queued rather than
  /// confirmed by the server — see ShiftController.close.
  final bool provisional;
}

final shiftControllerProvider =
    StateNotifierProvider.family<ShiftController, ShiftState, String>(
      (ref, storeId) => ShiftController(ref, storeId),
    );
