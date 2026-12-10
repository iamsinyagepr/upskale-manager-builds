import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/pricing.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/order.dart';

/// Where the driver carrying this order has got to.
///
/// Fed by the `driver_location` frames on the order's live stream, so it
/// redraws the moment one lands with no request of its own. Between frames it
/// holds the last known position rather than blanking: a driver stopped in
/// traffic sends nothing for minutes, and an empty map would read as "we have
/// lost them" when the answer is "they have not moved".
///
/// **This is the shop's copy of what the customer is watching.** Same frames,
/// same stream, drawn the same way - so when somebody rings the shop to ask
/// where their food is, the person answering is looking at the same picture
/// rather than guessing from a status.
class DriverTrackerMap extends StatefulWidget {
  const DriverTrackerMap({
    required this.driverAt,
    required this.destination,
    this.driverName,
    super.key,
  });

  /// The latest position, or null before the first frame arrives.
  final DriverLocationEvent? driverAt;

  /// Where the order is going, when it was placed with a pin.
  final ({double lat, double lon})? destination;

  final String? driverName;

  static const height = 200.0;

  /// Inside this the view stops tightening and holds - see the customer app's
  /// copy of this map, which uses the same two figures for the same reason:
  /// bounds around two points a few metres apart zoom to one roof, where a GPS
  /// wobble reads as the driver crossing the street.
  static const closeKm = 0.15;
  static const closeZoom = 17.0;

  @override
  State<DriverTrackerMap> createState() => _DriverTrackerMapState();
}

class _DriverTrackerMapState extends State<DriverTrackerMap> {
  GoogleMapController? _map;

  @override
  void didUpdateWidget(DriverTrackerMap old) {
    super.didUpdateWidget(old);
    if (widget.driverAt != old.driverAt) _frame();
  }

  @override
  void dispose() {
    _map?.dispose();
    super.dispose();
  }

  LatLng? get _driver => widget.driverAt == null
      ? null
      : LatLng(widget.driverAt!.latitude, widget.driverAt!.longitude);

  LatLng? get _to => widget.destination == null
      ? null
      : LatLng(widget.destination!.lat, widget.destination!.lon);

  /// Re-fits the view on both points every time the driver moves, so the map
  /// closes in as they approach rather than holding one wide frame the whole
  /// way - least useful exactly when they are nearest.
  Future<void> _frame() async {
    final map = _map;
    if (map == null) return;

    final driver = _driver;
    final to = _to;
    final target = driver ?? to;
    if (target == null) return;

    if (driver == null || to == null) {
      await map.animateCamera(CameraUpdate.newLatLngZoom(target, 14));
      return;
    }

    final km = haversineKm(
      driver.latitude,
      driver.longitude,
      to.latitude,
      to.longitude,
    );

    if (km < DriverTrackerMap.closeKm) {
      await map.animateCamera(
        CameraUpdate.newLatLngZoom(
          LatLng(
            (driver.latitude + to.latitude) / 2,
            (driver.longitude + to.longitude) / 2,
          ),
          DriverTrackerMap.closeZoom,
        ),
      );
      return;
    }

    await map.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(
            driver.latitude < to.latitude ? driver.latitude : to.latitude,
            driver.longitude < to.longitude ? driver.longitude : to.longitude,
          ),
          northeast: LatLng(
            driver.latitude > to.latitude ? driver.latitude : to.latitude,
            driver.longitude > to.longitude ? driver.longitude : to.longitude,
          ),
        ),
        40,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    final driver = _driver;
    final to = _to;

    // Nothing to place. Not an error state - an order with a typed address and
    // a driver who has not reported yet is perfectly ordinary, and the driver's
    // name and number are still on the card above.
    if (driver == null && to == null) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          driver == null ? 'Waiting for a position' : 'On the way',
          style: AppText.label.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            height: DriverTrackerMap.height,
            child: GoogleMap(
              initialCameraPosition: CameraPosition(
                target: driver ?? to!,
                zoom: 14,
              ),
              // initialCameraPosition is only read once, so every later move is
              // applied through the controller in _frame. This used to be keyed
              // on the position instead, which did work - by rebuilding the
              // whole map on every fix, tearing down and recreating the surface
              // several times a minute.
              onMapCreated: (controller) {
                _map = controller;
                _frame();
              },
              markers: {
                if (driver != null)
                  Marker(
                    markerId: const MarkerId('driver'),
                    position: driver,
                    infoWindow: InfoWindow(
                      title: widget.driverName ?? 'Driver',
                    ),
                  ),
                if (to != null)
                  Marker(
                    markerId: const MarkerId('destination'),
                    position: to,
                    icon: BitmapDescriptor.defaultMarkerWithHue(
                      BitmapDescriptor.hueGreen,
                    ),
                    infoWindow: const InfoWindow(title: 'Drop-off'),
                  ),
              },
              polylines: {
                if (driver != null && to != null)
                  Polyline(
                    polylineId: const PolylineId('remaining'),
                    points: [driver, to],
                    color: AppColors.secondary,
                    width: 3,
                    // Dashed, because it is NOT a route: there is no routing
                    // provider behind it, only direction and distance.
                    patterns: [PatternItem.dash(20), PatternItem.gap(10)],
                  ),
              },
              // A map inside a scrolling drawer must not eat the scroll.
              zoomControlsEnabled: false,
              scrollGesturesEnabled: false,
              rotateGesturesEnabled: false,
              tiltGesturesEnabled: false,
              zoomGesturesEnabled: false,
              liteModeEnabled: true,
            ),
          ),
        ),
      ],
    );
  }
}
