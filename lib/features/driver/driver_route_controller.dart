import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/providers.dart';
import '../../models/ride.dart';
import '../../models/route.dart';
import 'driver_position.dart';
import 'jobs_controller.dart';

/// Where the driver's current job is heading — an order's delivery point, or
/// a ride's pickup/dropoff depending on how far along it is.
class _MapTarget {
  const _MapTarget({
    required this.lat,
    required this.lng,
    required this.label,
    required this.address,
  });

  final double lat;
  final double lng;
  final String label;
  final String address;
}

/// The active job's target point, plus whatever route has been fetched for
/// it — read by [DriverMap] to draw markers/polylines and by the instruction
/// banner to show the next turn.
class DriverRouteState {
  const DriverRouteState({
    this.route = DriveRoute.empty,
    this.stepIndex = 0,
    this.targetLat,
    this.targetLng,
    this.targetLabel,
    this.targetAddress,
  });

  final DriveRoute route;
  final int stepIndex;
  final double? targetLat;
  final double? targetLng;
  final String? targetLabel;
  final String? targetAddress;

  bool get hasTarget => targetLat != null && targetLng != null;

  /// The instruction to show right now, or null once there is no route (no
  /// target, Directions unconfigured, or the route has been walked to its
  /// end).
  RouteStep? get currentStep =>
      route.hasRoute && stepIndex < route.steps.length
      ? route.steps[stepIndex]
      : null;

  DriverRouteState copyWith({DriveRoute? route, int? stepIndex}) =>
      DriverRouteState(
        route: route ?? this.route,
        stepIndex: stepIndex ?? this.stepIndex,
        targetLat: targetLat,
        targetLng: targetLng,
        targetLabel: targetLabel,
        targetAddress: targetAddress,
      );
}

/// Fetches and tracks a real route for the driver's current job, so the map
/// always has something to draw and the driver always has a next
/// instruction — see the "always know where they are going" ask this exists
/// for.
///
/// `autoDispose`: this is Jobs-tab-specific state. When nothing is watching
/// it (the driver switched tabs), the refresh timer and GPS-derived step
/// tracking stop rather than running for a screen nobody can see, and it
/// starts fresh — including an immediate re-fetch if a job is still in hand —
/// the moment the tab is reopened.
class DriverRouteController extends StateNotifier<DriverRouteState> {
  DriverRouteController(this._ref) : super(const DriverRouteState()) {
    // fireImmediately: a driver who already has a job in hand when they open
    // the tab must not wait for the *next* change to see a route — this is
    // what asks for one right away.
    _ref.listen<JobsState>(
      jobsControllerProvider,
      _onJobsChanged,
      fireImmediately: true,
    );
    _ref.listen<AsyncValue<Position?>>(driverPositionProvider, (_, next) {
      _onPosition(next.value);
    });
  }

  final Ref _ref;
  Timer? _refresh;

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  _MapTarget? _targetFor(JobsState jobs) {
    final order = jobs.current;
    if (order != null) {
      final lat = order.deliveryLatitude;
      final lng = order.deliveryLongitude;
      if (lat == null || lng == null) return null;
      return _MapTarget(
        lat: lat,
        lng: lng,
        label: order.customerName,
        address: order.deliverySummary,
      );
    }

    final ride = jobs.currentRide;
    if (ride != null) {
      // Before pickup, head to the pickup point; once the customer is
      // aboard, to the dropoff — the same leg-aware split the jobs screen's
      // own current-ride card already uses.
      final headingToPickup = ride.status != RideStatus.inProgress;
      final lat = headingToPickup ? ride.pickupLatitude : ride.dropoffLatitude;
      final lng = headingToPickup
          ? ride.pickupLongitude
          : ride.dropoffLongitude;
      final address =
          (headingToPickup ? ride.pickupAddress : ride.dropoffAddress) ??
          (headingToPickup ? 'Pickup' : 'Destination');
      return _MapTarget(lat: lat, lng: lng, label: 'Ride', address: address);
    }

    return null;
  }

  void _onJobsChanged(JobsState? previous, JobsState next) {
    final previousTarget = previous == null ? null : _targetFor(previous);
    final nextTarget = _targetFor(next);
    if (previousTarget?.lat == nextTarget?.lat &&
        previousTarget?.lng == nextTarget?.lng) {
      return;
    }

    _refresh?.cancel();
    _refresh = null;
    state = DriverRouteState(
      targetLat: nextTarget?.lat,
      targetLng: nextTarget?.lng,
      targetLabel: nextTarget?.label,
      targetAddress: nextTarget?.address,
    );
    if (nextTarget == null) return;

    final me = _ref.read(driverPositionProvider).value;
    if (me != null) unawaited(_fetch(me, nextTarget));

    // Directions calls cost money per request — refreshing every 45s while a
    // job is in hand is a deliberate balance between "the route reflects
    // where the driver actually is" and not billing for one call a second.
    _refresh = Timer.periodic(const Duration(seconds: 45), (_) {
      final latestMe = _ref.read(driverPositionProvider).value;
      final latestTarget = _targetFor(_ref.read(jobsControllerProvider));
      if (latestMe != null && latestTarget != null) {
        unawaited(_fetch(latestMe, latestTarget));
      }
    });
  }

  void _onPosition(Position? me) {
    if (me == null) return;
    final step = state.currentStep;
    if (step == null) return;

    final distance = Geolocator.distanceBetween(
      me.latitude,
      me.longitude,
      step.lat,
      step.lng,
    );
    // Close enough to call this step done. No full route-snapping — a wrong
    // turn self-corrects on the next 45s refresh rather than being tracked
    // turn-by-turn, which would need a much larger build for a driver app
    // that already hands off to a real navigation app for exactly that.
    if (distance < 40) {
      state = state.copyWith(stepIndex: state.stepIndex + 1);
    }
  }

  Future<void> _fetch(Position me, _MapTarget target) async {
    try {
      final route = await _ref
          .read(backendProvider)
          .route(
            originLat: me.latitude,
            originLng: me.longitude,
            destLat: target.lat,
            destLng: target.lng,
          );
      state = DriverRouteState(
        route: route,
        targetLat: target.lat,
        targetLng: target.lng,
        targetLabel: target.label,
        targetAddress: target.address,
      );
    } catch (_) {
      // A transient failure keeps whatever route is already drawn rather
      // than blanking the map over one bad request.
    }
  }
}

final driverRouteProvider =
    StateNotifierProvider.autoDispose<DriverRouteController, DriverRouteState>(
      (ref) => DriverRouteController(ref),
    );
