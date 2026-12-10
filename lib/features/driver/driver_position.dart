import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

/// The driver's own live position, for their own map to draw a dot on and to
/// judge progress along a route against.
///
/// `autoDispose`: nobody watching (the driver is on another tab) means the
/// GPS subscription actually stops rather than running for nothing, and a
/// fresh one starts the moment the Jobs tab is opened again — which happens
/// anyway, since `AppShell` rebuilds the screen on every tab switch rather
/// than keeping it alive in an `IndexedStack`.
///
/// Independent of `DriverLocationReporter` (navigation.dart), which only
/// *sends* the driver's position to the server while a job is carried. This
/// is the read side, for drawing on-screen, and runs any time the Jobs tab is
/// open — not just while carrying something.
final driverPositionProvider = StreamProvider.autoDispose<Position?>((
  ref,
) async* {
  yield null;

  if (!await Geolocator.isLocationServiceEnabled()) return;

  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission();
  }
  if (permission != LocationPermission.always &&
      permission != LocationPermission.whileInUse) {
    return;
  }

  yield* Geolocator.getPositionStream(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 15,
    ),
    // A GPS dropout must not end the stream: the driver's dot just stops
    // moving until the next fix, rather than the whole map losing it.
  ).handleError((Object _) {});
});
