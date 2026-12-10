import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/backend/backend.dart';
import '../../core/providers.dart';
import '../../models/driver.dart';
import '../../models/order.dart';
import '../../models/ride.dart';
import '../orders/order_alert.dart';
import 'navigation.dart';

import 'package:shared_preferences/shared_preferences.dart';

/// One entry in the combined offer queue.
///
/// A job is a job whether it is a delivery or a ride, and a driver checks one
/// list rather than two — but an [OrderAssignment] and a [RideAssignment] are
/// unrelated wire shapes with nothing in common to render generically, so this
/// exists purely so [JobsState.jobOffers] can merge and sort them before
/// `jobs_screen.dart` renders each variant as its own card.
sealed class JobOffer {
  const JobOffer();

  const factory JobOffer.order(OrderAssignment assignment) = OrderJobOffer;
  const factory JobOffer.ride(RideAssignment assignment) = RideJobOffer;

  DateTime get offeredAt;
}

/// One order offer, wrapped for the combined queue — `jobs_screen.dart`
/// pattern-matches on this to render an `_OfferCard`.
class OrderJobOffer extends JobOffer {
  const OrderJobOffer(this.assignment);
  final OrderAssignment assignment;
  @override
  DateTime get offeredAt => assignment.offeredAt;
}

/// One ride offer, wrapped for the combined queue — `jobs_screen.dart`
/// pattern-matches on this to render a `_RideOfferCard`.
class RideJobOffer extends JobOffer {
  const RideJobOffer(this.assignment);
  final RideAssignment assignment;
  @override
  DateTime get offeredAt => assignment.offeredAt;
}

/// A driver's own screen: who they are, what they have been offered, what they
/// are carrying.
class JobsState {
  const JobsState({
    this.me,
    this.allOffers = const [],
    this.orders = const [],
    this.allRideOffers = const [],
    this.currentRide,
    this.loading = true,
    this.error,
    this.busyId,
    this.notice,
    this.live = false,
  });

  final Driver? me;

  /// Everything the server is offering this driver right now.
  ///
  /// Read [offers] instead nearly everywhere — this is the unfiltered list, and
  /// it can contain offers made moments before the driver accepted something
  /// else. `ForDriver` on the server filters on `status = 'offered'` and an
  /// unexpired `expires_at`, neither of which knows that this driver's hands
  /// are now full.
  final List<OrderAssignment> allOffers;

  /// Jobs this driver holds, newest first. Includes finished ones — a driver
  /// asking "did that one go through?" is asking about a delivered order.
  final List<Order> orders;

  /// Ride offers waiting for an answer — [allOffers]'s ride twin. Read
  /// [rideOffers] instead nearly everywhere, for the same reason.
  final List<RideAssignment> allRideOffers;

  /// The ride this driver is carrying right now, if any.
  ///
  /// Unlike [orders] this is not a list a "current" is computed from — rides
  /// have no bulk driver-scoped history endpoint yet, so the server is asked
  /// this question directly. See Backend.driverCurrentRide.
  final Ride? currentRide;

  final bool loading;
  final Object? error;

  /// Which offer has a call in flight, so a second tap cannot double-accept.
  final String? busyId;

  /// A one-line outcome worth saying out loud — most often "somebody else took
  /// it", which is an ordinary result rather than a failure.
  final String? notice;

  /// Whether the offer feed is connected.
  ///
  /// A driver with a dead stream sees exactly what a driver with no work sees:
  /// an empty screen. This is the difference, and the reason it is on screen at
  /// all - see LivePill.
  final bool live;

  /// What the driver can actually take.
  ///
  /// **Empty while a job is in hand — an order OR a ride.** A driver carrying
  /// either cannot accept a second one of either kind — one set of hands, one
  /// `busy` status shared by both pipelines — so an offer shown here is a
  /// button that can only fail. Filtering in one getter rather than at each
  /// call site means no screen can forget.
  List<OrderAssignment> get offers =>
      current == null && currentRide == null ? allOffers : const [];

  /// [offers]'s ride twin.
  List<RideAssignment> get rideOffers =>
      current == null && currentRide == null ? allRideOffers : const [];

  /// Every open offer, order and ride alike, oldest first — one queue, since
  /// a driver checks one list rather than two. See [JobOffer].
  List<JobOffer> get jobOffers =>
      [
          for (final o in offers) JobOffer.order(o),
          for (final r in rideOffers) JobOffer.ride(r),
        ]
        ..sort((a, b) => a.offeredAt.compareTo(b.offeredAt));

  /// The order being carried right now.
  ///
  /// A driver holds at most one job at a time: the server sets them `busy` on
  /// accept, and the sweeper offers nothing to a busy driver. That one job
  /// may be this or [currentRide], never both in practice.
  Order? get current {
    for (final o in orders) {
      if (!o.status.isTerminal) return o;
    }
    return null;
  }

  /// Jobs finished today, which is what the section above them claims.
  ///
  /// **The server returns the last thirty, not the last day.** A driver who did
  /// four yesterday and two today was shown all six under "Done today", and on
  /// a quiet morning the list was entirely yesterday's work - which reads as
  /// having already been paid for something you have not done yet.
  ///
  /// Finished-at rather than placed-at: an order taken at 23:40 and delivered
  /// at 00:10 belongs to the day it was delivered, which is the day the driver
  /// counts it in.
  List<Order> get past => [
    for (final o in orders)
      if (o.status.isTerminal &&
          // Cancelled counts as finished, and falls back to when it was
          // placed: an order cancelled before anybody touched it has no
          // other timestamp, and dropping it would hide work that was
          // started and then called off.
          _isToday(o.deliveredAt ?? o.cancelledAt ?? o.createdAt))
        o,
  ];

  static bool _isToday(DateTime? at) {
    if (at == null) return false;
    // Local, not UTC: "today" is the driver's day, and the timestamps arrive
    // as UTC. At 01:00 in Johannesburg those disagree about the date.
    final now = DateTime.now();
    final local = at.toLocal();
    return local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
  }

  JobsState copyWith({
    Driver? me,
    List<OrderAssignment>? allOffers,
    List<Order>? orders,
    List<RideAssignment>? allRideOffers,
    Ride? currentRide,
    bool clearCurrentRide = false,
    bool? loading,
    Object? error,
    bool clearError = false,
    String? busyId,
    bool clearBusy = false,
    String? notice,
    bool clearNotice = false,
    bool? live,
  }) => JobsState(
    me: me ?? this.me,
    allOffers: allOffers ?? this.allOffers,
    orders: orders ?? this.orders,
    allRideOffers: allRideOffers ?? this.allRideOffers,
    currentRide: clearCurrentRide ? null : (currentRide ?? this.currentRide),
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
    busyId: clearBusy ? null : (busyId ?? this.busyId),
    notice: clearNotice ? null : (notice ?? this.notice),
    live: live ?? this.live,
  );
}

class JobsController extends StateNotifier<JobsState>
    with WidgetsBindingObserver {
  JobsController(this._backend, this._prefs, this._alert)
    : _reporter = DriverLocationReporter(_backend),
      super(const JobsState()) {
    load();
    _listen();
    // **The poll is the safety net, not the mechanism.** /drivers/me/events
    // says the moment an offer is made or withdrawn, and the push that rings
    // refreshes this list too (see offerNudgeProvider), so an offer normally
    // lands within a round trip of being made.
    //
    // The timer stays because neither is a delivery guarantee: FCM drops
    // messages and a token can go stale, while an SSE connection can die
    // without either end noticing until a write fails. Two minutes is the
    // worst case for a driver whose stream is dead but whose screen is not, and
    // it costs 240 requests over an eight-hour shift instead of the 960 the
    // thirty-second poll was spending to do the stream's job badly.
    _poll = Timer.periodic(const Duration(minutes: 2), (_) {
      refreshOffers();
      refreshRideOffers();
    });
    // A push that arrives while the app is backgrounded never reaches
    // onMessage, and a Dart timer is not reliable there either. So returning
    // to the app - including by tapping the notification - refreshes too.
    WidgetsBinding.instance.addObserver(this);
  }

  final Backend _backend;
  final SharedPreferences _prefs;
  final OrderAlert _alert;
  final DriverLocationReporter _reporter;

  /// The day the driver last went available, as yyyy-mm-dd.
  static const _shiftDayKey = 'onln.driver_shift_day';
  Timer? _poll;
  StreamSubscription<OrderEvent>? _events;
  Timer? _retry;
  int _attempt = 0;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _retry?.cancel();
    _events?.cancel();
    _reporter.stop();
    super.dispose();
  }

  /// Opens the offer feed, and keeps it open.
  ///
  /// **Reconnection is this controller's job**, because the transport reports a
  /// clean close as the stream simply ending - which is what a proxy timing out
  /// an idle connection looks like, and a driver's feed is idle by definition
  /// between jobs. Without this a phone would go quiet after the first such
  /// timeout and look exactly like a shift with no work in it.
  ///
  /// Every frame refreshes rather than being applied: the frame is a nudge, and
  /// the offer it points at needs its order to be worth showing. That also
  /// means a withdrawal takes the job off the screen by the same path an offer
  /// puts it there, with no second way for the list to be wrong.
  void _listen() {
    _events?.cancel();
    _events = _backend.driverEvents().listen(
      _onEvent,
      onError: (Object _) => _scheduleReconnect(),
      onDone: _scheduleReconnect,
      cancelOnError: true,
    );
    state = state.copyWith(live: true);
  }

  /// One connection carries both offer kinds — see Backend.driverEvents —
  /// so this is the one place that tells them apart.
  Future<void> _onEvent(OrderEvent event) async {
    _attempt = 0;
    if (!state.live) state = state.copyWith(live: true);
    // The frame is a nudge, never the offer itself: what it points at needs
    // its order or ride to be worth showing, and a withdrawal has to leave
    // by the same path an offer arrives on or the list has two ways to be
    // wrong.
    switch (event) {
      // Rings here too, not just from the push handler — a driver with the
      // Jobs screen open sees the offer over this stream well before any
      // push arrives (if one arrives at all; FCM is not guaranteed), and
      // until now nothing made a sound for that case. `isOffer` excludes the
      // accepted/declined/expired frames this same event type carries,
      // which are refreshes, not something new to ring for.
      case DriverOfferEvent(:final isOffer):
        await refreshOffers();
        if (isOffer) await _alert.ring(untilStopped: true);
      case RideOfferEvent(:final isOffer):
        await refreshRideOffers();
        if (isOffer) await _alert.ring(untilStopped: true);
      // The ride already accepted moving under the driver without them
      // touching it — a customer's cancel, chiefly. Without this the app had
      // no way to hear about it beyond the two-minute poll, so a cancelled
      // trip sat on screen looking exactly like a live one.
      case RideStatusEvent(:final rideId, :final status):
        if (state.currentRide?.id == rideId) {
          await refreshCurrentRide();
          if (status == RideStatus.cancelled) {
            state = state.copyWith(notice: 'The customer cancelled this ride.');
          }
        }
      case OrderStatusEvent():
      case DriverLocationEvent():
      // Not this stream's concern in practice — handleDriverEvents only
      // ever sends `offer`/`ride_offer` frames on this connection; these
      // two belong to the per-order tracking stream. Handled here only
      // because OrderEvent is sealed and the switch must be exhaustive.
    }
  }

  /// Backs off up to 30 seconds, the same ladder the store feed climbs.
  ///
  /// A driver's phone drops its connection every time they walk into a
  /// building; reconnecting instantly and forever turns a shift through a mall
  /// into a request storm.
  void _scheduleReconnect() {
    if (!mounted) return;
    state = state.copyWith(live: false);
    _attempt = (_attempt + 1).clamp(1, 6);
    final delay = Duration(seconds: [1, 2, 4, 8, 16, 30][_attempt - 1]);
    _retry?.cancel();
    _retry = Timer(delay, () {
      if (!mounted) return;
      _listen();
      // Reconnecting is itself evidence the list may have moved on while
      // nothing was listening.
      refreshOffers();
      refreshRideOffers();
    });
  }

  // Named `lifecycle` rather than the `state` the override declares, because
  // StateNotifier.state is what this method reads two lines down - matching the
  // signature would shadow it and quietly change what `state.error` means.
  @override
  // ignore: avoid_renaming_method_parameters
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle != AppLifecycleState.resumed) return;

    // After a failed load, refreshOffers is guarded and would do nothing -
    // and coming back to the app is exactly when a driver expects a retry.
    if (state.error != null) {
      load();
      return;
    }
    refreshOffers();
    refreshRideOffers();
  }

  /// Reports position only while something is being carried — an order or a
  /// ride.
  ///
  /// Driven off the state rather than off the accept and deliver taps, so it
  /// is also right after a cold start with a job already in hand — a driver
  /// whose phone died mid-delivery comes back reporting.
  void _syncReporting() {
    if (state.current != null || state.currentRide != null) {
      _reporter.start();
    } else {
      _reporter.stop();
    }
  }

  /// Silences the ring the moment nothing is left to answer.
  ///
  /// [OrderAlert.ring] was made to run until told to stop specifically for a
  /// driver's offer (see the `untilStopped: true` calls in [_onEvent]), so
  /// something has to be the one telling it — accepting, declining, an
  /// offer's own countdown running out, or somebody else taking it first all
  /// end here, since each one already means a fresh read of [JobsState.jobOffers].
  void _syncRinging() {
    if (state.jobOffers.isEmpty) _alert.stop();
  }

  Future<void> load() async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final me = await _backend.driverMe();
      final offers = await _backend.driverOffers();
      final orders = await _backend.driverOrders(limit: 30);
      final rideOffers = await _backend.driverRideOffers();
      final currentRide = await _backend.driverCurrentRide();
      state = state.copyWith(
        me: me,
        allOffers: offers,
        orders: orders.data,
        allRideOffers: rideOffers,
        currentRide: currentRide,
        clearCurrentRide: currentRide == null,
        loading: false,
      );
      _syncReporting();
      _syncRinging();
      await _endYesterdaysShift();
    } catch (error) {
      state = state.copyWith(loading: false, error: error);
    }
  }

  /// Re-reads the offers list.
  ///
  /// Public because the offer push calls it too: a notification arriving while
  /// the app was backgrounded is a signal the stream, which does not run down
  /// there, could not give.
  Future<void> refreshOffers() async {
    if (state.loading || state.error != null) return;
    try {
      final offers = await _backend.driverOffers();
      state = state.copyWith(allOffers: offers);
      _syncRinging();
    } on ApiException {
      // A failed refresh is not worth a red screen — the next event or poll
      // will do it again, and the list on screen is still the last known truth.
    }
  }

  /// [refreshOffers]'s ride twin.
  Future<void> refreshRideOffers() async {
    if (state.loading || state.error != null) return;
    try {
      final offers = await _backend.driverRideOffers();
      state = state.copyWith(allRideOffers: offers);
      _syncRinging();
    } on ApiException {
      // Same call: the last known list stays on screen.
    }
  }

  /// Re-reads the ride being carried right now.
  ///
  /// Public so a [RideStatusEvent] for it can pick up the change without
  /// waiting for the two-minute poll. Re-read rather than trusted off the
  /// wire, same as [refreshOffers] — the event is a nudge, not the update
  /// itself.
  Future<void> refreshCurrentRide() async {
    if (state.loading || state.error != null) return;
    try {
      final ride = await _backend.driverCurrentRide();
      state = state.copyWith(
        currentRide: ride,
        clearCurrentRide: ride == null || ride.status.isTerminal,
      );
      _syncReporting();
    } on ApiException {
      // Last known state stays on screen; the next event or poll retries.
    }
  }

  /// Drops an offer the instant its own countdown runs out.
  ///
  /// **Local only — nothing is sent to the server.** The sweeper is still
  /// what actually marks an assignment expired, and it does that on its own
  /// schedule (see [_CountdownFill]'s doc comment), which would otherwise
  /// leave a dead offer's card sitting on screen, buttons and all, for as
  /// long as that schedule takes to catch up. This just stops showing it
  /// the moment the driver's own clock says it is over; [Accept]'s own
  /// expiry check on the server is what actually stops it being answered,
  /// exactly as it already did before this existed.
  void expireOffer(String id) {
    state = state.copyWith(
      allOffers: [for (final o in state.allOffers) if (o.id != id) o],
    );
    _syncRinging();
  }

  /// [expireOffer]'s ride twin.
  void expireRideOffer(String id) {
    state = state.copyWith(
      allRideOffers: [for (final o in state.allRideOffers) if (o.id != id) o],
    );
    _syncRinging();
  }

  /// Closes a shift nobody ever closed.
  ///
  /// **Nothing sets a driver offline.** They tap the switch when they start and
  /// go home without tapping it again, so the app opens the next morning still
  /// saying Available - a shift from yesterday, still running. The switch reads
  /// as a live state and is in fact a leftover, and dispatch spends the night
  /// offering work to a phone on a bedside table.
  ///
  /// The day the shift began is kept on the device rather than read off the
  /// driver row, because the server records no such thing: `status` has no
  /// timestamp, so there is nothing to ask it. That makes this a client-side
  /// patch on a server-side problem, and it has the gap you would expect -
  /// between going home and next opening the app, the shift is still live as
  /// far as dispatch is concerned. Closing that properly needs the server to
  /// know when a status was set.
  Future<void> _endYesterdaysShift() async {
    final me = state.me;
    if (me == null || me.status != DriverStatus.available) return;

    final today = _dayStamp(DateTime.now());
    final began = _prefs.getString(_shiftDayKey);

    if (began == today) return;
    if (began == null) {
      // Available with no record of when it started: an install or a sign-in
      // on a new device. Adopt today rather than ending a shift that may well
      // be real - the harm this guards against is a stale switch, and there is
      // no evidence of one here.
      await _prefs.setString(_shiftDayKey, today);
      return;
    }

    await setStatus(DriverStatus.offline);
    state = state.copyWith(
      notice: 'Your shift from $began was still on. You are offline now.',
    );
  }

  static String _dayStamp(DateTime at) =>
      '${at.year}-${at.month.toString().padLeft(2, '0')}'
      '-${at.day.toString().padLeft(2, '0')}';

  Future<void> setStatus(DriverStatus status) async {
    // The server refuses busy and suspended from this route; offering them
    // would be offering a button that always fails.
    if (!status.isSelfSettable) return;
    try {
      final me = await _backend.setOwnDriverStatus(status);
      state = state.copyWith(me: me, clearNotice: true);
      // Which day this shift belongs to, so tomorrow can tell it is over.
      if (status == DriverStatus.available) {
        await _prefs.setString(_shiftDayKey, _dayStamp(DateTime.now()));
      } else {
        await _prefs.remove(_shiftDayKey);
      }
      if (status == DriverStatus.available) {
        await refreshOffers();
        await refreshRideOffers();
      }
    } on ApiException catch (e) {
      state = state.copyWith(notice: e.displayMessage);
    }
  }

  Future<void> accept(OrderAssignment offer) async {
    state = state.copyWith(busyId: offer.id, clearNotice: true);
    try {
      await _backend.acceptOffer(offer.id);
      await load();
    } on ApiException catch (e) {
      // **409 already_assigned is normal.** Two drivers were offered the same
      // order and the other one was quicker. Saying "Error" to that trains
      // people to ignore errors.
      state = state.copyWith(
        clearBusy: true,
        notice: e.isConflict
            ? 'Another driver took that one.'
            : e.displayMessage,
      );
      await refreshOffers();
    } finally {
      if (mounted) state = state.copyWith(clearBusy: true);
    }
  }

  Future<void> decline(OrderAssignment offer) async {
    state = state.copyWith(busyId: offer.id, clearNotice: true);
    try {
      await _backend.declineOffer(offer.id);
    } on ApiException catch (e) {
      state = state.copyWith(notice: e.displayMessage);
    } finally {
      if (mounted) state = state.copyWith(clearBusy: true);
      await refreshOffers();
    }
  }

  /// [accept]'s ride twin.
  Future<void> acceptRide(RideAssignment offer) async {
    state = state.copyWith(busyId: offer.id, clearNotice: true);
    try {
      await _backend.acceptRideOffer(offer.id);
      await load();
    } on ApiException catch (e) {
      // **409 already_assigned is normal.** Two drivers were offered the same
      // ride and the other one was quicker.
      state = state.copyWith(
        clearBusy: true,
        notice: e.isConflict
            ? 'Another driver took that one.'
            : e.displayMessage,
      );
      await refreshRideOffers();
    } finally {
      if (mounted) state = state.copyWith(clearBusy: true);
    }
  }

  /// [decline]'s ride twin.
  Future<void> declineRide(RideAssignment offer) async {
    state = state.copyWith(busyId: offer.id, clearNotice: true);
    try {
      await _backend.declineRideOffer(offer.id);
    } on ApiException catch (e) {
      state = state.copyWith(notice: e.displayMessage);
    } finally {
      if (mounted) state = state.copyWith(clearBusy: true);
      await refreshRideOffers();
    }
  }

  /// Moves the ride being carried along — picked up, then completed. Mirrors
  /// [advance]; see [RideStatus.nextForDriver] for the one-button-forward
  /// rule.
  Future<void> advanceRide(Ride ride, RideStatus status) async {
    state = state.copyWith(busyId: ride.id, clearNotice: true);
    try {
      final updated = await _backend.setRideStatus(ride.id, status);
      state = state.copyWith(
        currentRide: updated,
        clearCurrentRide: updated.status.isTerminal,
      );
      // Finishing a ride frees the driver, which the server reflects on the
      // driver row — re-read it rather than guessing at `available`.
      if (updated.status.isTerminal) await load();
      _syncReporting();
    } on ApiException catch (e) {
      state = state.copyWith(notice: e.displayMessage);
    } finally {
      if (mounted) state = state.copyWith(clearBusy: true);
    }
  }

  /// Moves the carried job along — picked up, then delivered.
  Future<void> advance(Order order, OrderStatus status) async {
    state = state.copyWith(busyId: order.id, clearNotice: true);
    try {
      final updated = await _backend.setOrderStatus(order.id, status);
      state = state.copyWith(
        orders: [
          for (final o in state.orders)
            if (o.id == order.id) updated else o,
        ],
      );
      // Finishing a job frees the driver, which the server reflects on the
      // driver row — re-read it rather than guessing at `available`.
      if (updated.status.isTerminal) await load();
      _syncReporting();
    } on ApiException catch (e) {
      state = state.copyWith(notice: e.displayMessage);
    } finally {
      if (mounted) state = state.copyWith(clearBusy: true);
    }
  }

  void dismissNotice() => state = state.copyWith(clearNotice: true);
}

/// Bumped whenever a push says this driver has been offered something.
///
/// A signal rather than a direct call, because reading jobsControllerProvider
/// from the push handler would CREATE the controller on a device that has no
/// driver on it - a till would start polling /drivers/me and reporting its
/// position from behind the counter. Incrementing an int creates nothing, and
/// the listener below only exists once somebody has actually opened the jobs
/// screen.
final offerNudgeProvider = StateProvider<int>((ref) => 0);

final jobsControllerProvider = StateNotifierProvider<JobsController, JobsState>(
  (ref) {
    final controller = JobsController(
      ref.watch(backendProvider),
      ref.watch(sharedPreferencesProvider),
      ref.watch(orderAlertProvider),
    );
    ref.listen<int>(offerNudgeProvider, (_, _) => controller.refreshOffers());
    return controller;
  },
);
