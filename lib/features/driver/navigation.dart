import 'dart:async';
import 'dart:io' show Platform;

import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/backend/api_exception.dart';
import '../../core/backend/backend.dart';
import '../../models/order.dart';

/// Getting a driver to the door, and saying where they are on the way.
///
/// **Neither half draws a map.** A driver already has a navigation app they
/// know, with their traffic data, their voice, their offline tiles and their
/// motorbike routing — and a map embedded here would be a worse one they have
/// to learn. This hands the address over and gets out of the way.

/// Opens whatever the phone uses for navigation.
///
/// Prefers coordinates when the order has them, because an address typed by a
/// customer at 11pm resolves to the wrong Mphephu Drive often enough to matter,
/// and falls back to the text when it does not.
///
/// Returns false when nothing could handle it — a tablet with no maps app,
/// usually — so the caller can offer the address as text instead of leaving a
/// button that does nothing.
Future<bool> navigateTo(Order order) => navigateToPoint(
  lat: order.deliveryLatitude,
  lng: order.deliveryLongitude,
  address: order.deliverySummary,
);

/// [navigateTo] generalised past [Order] — a ride's pickup or dropoff is a
/// point and an address too, with none of an order's other baggage to drag
/// along just to reach this.
Future<bool> navigateToPoint({
  required double? lat,
  required double? lng,
  required String address,
}) async {
  final targets = <Uri>[
    if (lat != null && lng != null) ...[
      // `google.navigation:` starts turn-by-turn immediately rather than
      // dropping a pin somebody then has to tap Start on. Android only.
      if (Platform.isAndroid) Uri.parse('google.navigation:q=$lat,$lng&mode=d'),
      // Apple Maps takes this shape; `d` is driving.
      if (Platform.isIOS)
        Uri.parse('https://maps.apple.com/?daddr=$lat,$lng&dirflg=d'),
      // The universal fallback: every platform has something that opens this,
      // and geo: reaches Waze and OsmAnd as well as Google Maps.
      Uri.parse('geo:$lat,$lng?q=$lat,$lng'),
      Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng'),
    ],
    if (address.isNotEmpty)
      Uri.parse(
        'https://www.google.com/maps/dir/?api=1&destination='
        '${Uri.encodeComponent(address)}',
      ),
  ];

  for (final uri in targets) {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return true;
      }
    } catch (_) {
      // No handler for this scheme. Try the next, which is why the list is
      // ordered best-first rather than being one URL with a guess in it.
    }
  }
  return false;
}

/// Rings the customer.
Future<bool> callCustomer(String phone) async {
  final uri = Uri(scheme: 'tel', path: phone.replaceAll(' ', ''));
  try {
    return await launchUrl(uri);
  } catch (_) {
    return false;
  }
}

/// Sends the driver's position while they are carrying something.
///
/// **Only while carrying.** A background location trace of somebody's whole day
/// is a different product with different consent, and the only question this
/// answers is "where is my order" — which stops being a question the moment it
/// is delivered. Started when a job is accepted and stopped when it is done.
///
/// Distance-filtered rather than timed: a driver stopped at a robot generates
/// no updates at all, and one moving generates about one per block. A fixed
/// interval would either flood the server while parked or lag while moving.
class DriverLocationReporter {
  DriverLocationReporter(this._backend);

  final Backend _backend;

  StreamSubscription<Position>? _positions;
  bool get isReporting => _positions != null;

  /// How far the driver moves before the server hears about it. Roughly a
  /// block: precise enough to watch a delivery approach, coarse enough that a
  /// twenty-minute trip is a few dozen requests rather than a few thousand.
  static const _metres = 100;

  Future<void> start() async {
    if (_positions != null) return;

    if (!await _permitted()) return;

    // **One fix straight away, before the stream.**
    //
    // getPositionStream is distance-filtered, so on its own it says nothing
    // until the driver has travelled [_metres]. A driver who accepts a job
    // standing at the counter therefore reported NOTHING - the drivers row kept
    // whatever it held from a previous shift, or stayed null on a first run -
    // and the customer tracking that order watched an empty map until the bike
    // had gone a hundred metres up the road.
    //
    // Not awaited: a GPS fix can take seconds, and accepting a job must not
    // wait on one.
    unawaited(_reportCurrent());

    _positions =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: _metres,
          ),
        ).listen(
          _report,
          // A GPS that drops out mid-trip must not take the app with it. The
          // driver still has the address and the customer's number.
          onError: (_) {},
          cancelOnError: false,
        );
  }

  Future<void> stop() async {
    await _positions?.cancel();
    _positions = null;
  }

  /// Asks the device where it is, once, and reports that.
  ///
  /// Errors are swallowed like the stream's: no fix now simply means the first
  /// one arrives from the stream instead, which is where this started.
  Future<void> _reportCurrent() async {
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          // A fix good enough to place somebody on a map beats a perfect one
          // that arrives after they have set off.
          timeLimit: Duration(seconds: 20),
        ),
      );
      await _report(position);
    } catch (_) {
      // No fix, no report. The stream is still listening.
    }
  }

  Future<void> _report(Position position) async {
    try {
      await _backend.reportDriverLocation(
        position.latitude,
        position.longitude,
      );
    } on ApiException {
      // Dropped. The next fix is a hundred metres away and carries the same
      // information; queuing stale positions would deliver a trail of where
      // the driver used to be.
    }
  }

  /// Asks once, and treats every refusal as final.
  ///
  /// A driver who says no keeps working — they can still see the address,
  /// navigate and deliver. All that is lost is the shop being able to answer
  /// "where are they", and nagging on every job would not change the answer.
  Future<bool> _permitted() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    return permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse;
  }
}
