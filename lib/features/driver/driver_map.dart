import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/map_style.dart';
import 'driver_position.dart';
import 'driver_route_controller.dart';

/// The driver's home screen, always on: their own position, and — once
/// there's a job in hand — a real route to where they're going.
///
/// **This does not replace turn-by-turn, and does not pretend to.**
/// [DriverRouteController] draws a real, road-following line when the
/// backend's Directions proxy has one, and falls back to the previous
/// straight dashed line when it does not — degrading rather than failing,
/// the same posture the rest of this app's Google integrations take. A
/// driver who wants roads, traffic and a voice still gets one tap to a real
/// navigation app from the floating job card above this map; nothing here
/// tries to be that.
class DriverMap extends ConsumerStatefulWidget {
  const DriverMap({super.key});

  @override
  ConsumerState<DriverMap> createState() => _DriverMapState();
}

class _DriverMapState extends ConsumerState<DriverMap> {
  GoogleMapController? _map;

  /// Rendered once at start-up and reused for every build — see
  /// [_buildNavigationIcon]. Null for the one frame or two before it's
  /// ready; the marker just doesn't draw until then.
  BitmapDescriptor? _navigationIcon;

  /// The last known-good heading, in degrees. Geolocator reports -1 when it
  /// has none (typically while stationary), and snapping the arrow to 0
  /// every time that happens would spin it back to "north" at every red
  /// light — holding the last real value instead keeps it pointing the way
  /// the driver was actually last moving.
  double _heading = 0;

  /// Whether the camera is following the driver's own position. Turned off
  /// the moment they pan the map themselves — see [_programmaticMove] — and
  /// back on when they tap the re-centre button or a new job starts.
  bool _following = true;

  /// Set around this widget's own [GoogleMapController.animateCamera] calls
  /// so [onCameraMoveStarted] can tell "the map moved because I moved it"
  /// from "the driver just dragged the map", which is the one case that
  /// should turn following off.
  bool _programmaticMove = false;

  /// The zoom level to follow at — whatever the map is actually showing
  /// right now, kept in step by [onCameraMove] below, defaulting to a close
  /// nav-style level before the map has reported one.
  ///
  /// **Not a "first time only" flag.** An earlier version zoomed in only on
  /// the very first follow and just re-centred at "whatever zoom is already
  /// there" after that — except two follow calls can land close enough
  /// together (a fresh GPS fix arriving the same frame the map first
  /// reports it is ready, say) that the second one starts before the
  /// first's zoom animation has actually reached the map, so "whatever zoom
  /// is already there" reads the OLD zoom and the camera never zooms in at
  /// all. Carrying the target zoom explicitly on every call — reusing
  /// whatever the map last actually confirmed — means every follow call is
  /// a complete, self-consistent request instead of half of one.
  double _zoom = 17;

  /// The dark/light style last actually applied, so [_applyStyle] doesn't
  /// call the platform channel on every rebuild — only when it changes.
  bool? _appliedDark;

  @override
  void initState() {
    super.initState();
    unawaited(_loadNavigationIcon());
  }

  @override
  void dispose() {
    _map?.dispose();
    super.dispose();
  }

  Future<void> _loadNavigationIcon() async {
    final icon = await _buildNavigationIcon();
    if (mounted) setState(() => _navigationIcon = icon);
  }

  /// Draws a small teal arrow-in-a-circle, the shape every turn-by-turn app
  /// uses for "you, facing this way" — Google's own blue dot has no
  /// equivalent that reads as clearly at this size. Drawn once with
  /// `dart:ui` rather than shipped as an image asset: it is four shapes, and
  /// a raw canvas means no image scaling artefacts across device
  /// resolutions, since this always renders at the resolution asked for.
  static Future<BitmapDescriptor> _buildNavigationIcon() async {
    const size = 96.0;
    const center = Offset(size / 2, size / 2);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));

    canvas.drawCircle(center, size * 0.46, Paint()..color = Colors.white);
    canvas.drawCircle(
      center,
      size * 0.46,
      Paint()
        ..color = Colors.black26
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // A chevron pointing up — "up" is north, and Marker.rotation turns the
    // whole icon to the driver's actual heading from there.
    final arrow = Path()
      ..moveTo(center.dx, size * 0.14)
      ..lineTo(size * 0.76, size * 0.74)
      ..lineTo(center.dx, size * 0.58)
      ..lineTo(size * 0.24, size * 0.74)
      ..close();
    canvas.drawPath(arrow, Paint()..color = AppColors.primary);

    final picture = recorder.endRecording();
    final image = await picture.toImage(size.toInt(), size.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.bytes(bytes!.buffer.asUint8List());
  }

  /// Sets the map's tile style imperatively via the controller.
  ///
  /// **Not `GoogleMap.style`.** The declarative parameter is the documented
  /// way to do this, but on this app's actual hardware — a low-end Android
  /// Go tablet where `google_maps_flutter_android` falls back to its
  /// "legacy" (virtual display) platform view path — it silently has no
  /// effect; confirmed on-device, not a guess. `setMapStyle` reaches the
  /// same native `GoogleMap.setMapStyle` call directly over the platform
  /// channel, independent of which composition mode built the view, and it
  /// does work there. Deprecated in favour of the parameter that doesn't
  /// work here, which is exactly why this keeps the deprecated one.
  Future<void> _applyStyle(bool isDark) async {
    final map = _map;
    if (map == null || _appliedDark == isDark) return;
    _appliedDark = isDark;
    // ignore: deprecated_member_use
    await map.setMapStyle(isDark ? mapStyleDark : null);
  }

  /// Re-centres on the driver's own position, at [_zoom] — see its doc
  /// comment for why that is carried explicitly on every call rather than
  /// branching on "is this the first one".
  ///
  /// Does not clear [_programmaticMove] itself — `animateCamera`'s own
  /// Future can resolve before the map has actually finished moving (the
  /// two are separate, unordered platform-channel messages), which raced
  /// against `onCameraMoveStarted` and occasionally mistook the tail of our
  /// own animation for a manual drag. `onCameraIdle`, below, is the actual
  /// "this move is over" signal.
  Future<void> _followTo(LatLng point) async {
    final map = _map;
    if (map == null) return;
    _programmaticMove = true;
    await map.animateCamera(CameraUpdate.newLatLngZoom(point, _zoom));
  }

  void _recentre() {
    setState(() => _following = true);
    final me = ref.read(driverPositionProvider).value;
    if (me != null) unawaited(_followTo(LatLng(me.latitude, me.longitude)));
  }

  @override
  Widget build(BuildContext context) {
    final routeState = ref.watch(driverRouteProvider);
    final me = ref.watch(driverPositionProvider).value;
    if (me != null && me.heading >= 0) _heading = me.heading;

    // A new job (or the end of one) is worth snapping back to the driver's
    // own position for, even if they had panned away looking at the last one.
    ref.listen<DriverRouteState>(driverRouteProvider, (previous, next) {
      if (previous?.hasTarget != next.hasTarget) {
        setState(() => _following = true);
      }
    });
    ref.listen<AsyncValue<Position?>>(driverPositionProvider, (_, next) {
      final position = next.value;
      if (position != null && _following) {
        unawaited(_followTo(LatLng(position.latitude, position.longitude)));
      }
    });

    final isDark = Theme.of(context).brightness == Brightness.dark;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_applyStyle(isDark));
    });

    final markers = <Marker>{
      if (me != null && _navigationIcon != null)
        Marker(
          markerId: const MarkerId('driver'),
          position: LatLng(me.latitude, me.longitude),
          icon: _navigationIcon!,
          rotation: _heading,
          anchor: const Offset(0.5, 0.5),
          // Rotates with the map rather than staying screen-up — correct
          // for something standing in for a moving vehicle, even though
          // this map itself never rotates today.
          flat: true,
          zIndexInt: 2,
        ),
      if (routeState.hasTarget)
        Marker(
          markerId: const MarkerId('target'),
          position: LatLng(routeState.targetLat!, routeState.targetLng!),
          infoWindow: InfoWindow(
            title: routeState.targetLabel,
            snippet: routeState.targetAddress,
          ),
        ),
    };

    // Black on light tiles reads as a real route the way a printed map's own
    // roads do; on dark tiles black would vanish into them, so it keeps the
    // brand teal there instead. Wider than the crow-flies fallback below —
    // it is the answer, not a placeholder for one.
    final routeColor = isDark ? AppColors.primary : Colors.black;

    final polylines = <Polyline>{
      if (routeState.hasTarget && me != null)
        routeState.route.hasRoute
            ? Polyline(
                polylineId: const PolylineId('route'),
                points: [
                  for (final p in routeState.route.points) LatLng(p.lat, p.lng),
                ],
                color: routeColor,
                width: 7,
              )
            : Polyline(
                polylineId: const PolylineId('as-the-crow-flies'),
                points: [
                  LatLng(me.latitude, me.longitude),
                  LatLng(routeState.targetLat!, routeState.targetLng!),
                ],
                color: AppColors.secondary,
                width: 3,
                // Dashed, because it is NOT a route — see DriverRouteState.
                patterns: [PatternItem.dash(24), PatternItem.gap(12)],
              ),
    };

    return Stack(
      children: [
        GoogleMap(
          // Always _zoom, even before a real position is known — a
          // placeholder centre corrects itself within a frame or two once
          // one arrives, but the SDK reports this starting camera through
          // onCameraMove the same as any other move, and a placeholder
          // WORLD-VIEW zoom there would latch into _zoom and never let the
          // driver's real position zoom in. See _zoom's own doc comment.
          initialCameraPosition: CameraPosition(
            target: me != null
                ? LatLng(me.latitude, me.longitude)
                : const LatLng(0, 0),
            zoom: _zoom,
          ),
          onMapCreated: (controller) {
            _map = controller;
            unawaited(_applyStyle(isDark));
            if (me != null) {
              unawaited(_followTo(LatLng(me.latitude, me.longitude)));
            }
          },
          // A drag that this widget did not itself start is the driver
          // taking the wheel — see _programmaticMove.
          onCameraMoveStarted: () {
            if (!_programmaticMove && _following) {
              setState(() => _following = false);
            }
          },
          // Tracks whatever zoom the map is actually at — including the
          // driver's own pinch-zooming — so the next follow call keeps it
          // rather than resetting to a fixed level. See _zoom's doc comment.
          onCameraMove: (position) => _zoom = position.zoom,
          // The actual end of a camera move, programmatic or not — see
          // _followTo's doc comment on why this, and not the end of
          // animateCamera's own Future, is what clears the flag.
          onCameraIdle: () => _programmaticMove = false,
          // The custom marker above replaces Google's own blue dot — it
          // needs to show a heading, which the default dot only does as a
          // faint cone easy to miss at a glance.
          myLocationEnabled: false,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          markers: markers,
          polylines: polylines,
        ),

        // Only worth showing once the driver has actually panned away —
        // otherwise it's a button that does nothing, since the camera is
        // already where it would recentre to.
        Positioned(
          top: 0,
          right: 12,
          bottom: 0,
          child: Align(
            alignment: Alignment.centerRight,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: _following ? 0 : 1,
              child: IgnorePointer(
                ignoring: _following,
                child: _RecentreButton(onPressed: _recentre),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// "Follow me again" — appears only once the driver has panned the map away
/// from their own position.
class _RecentreButton extends StatelessWidget {
  const _RecentreButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: palette.card,
      shape: const CircleBorder(),
      elevation: 3,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: const Padding(
          padding: EdgeInsets.all(12),
          child: Icon(Icons.navigation, color: AppColors.primary, size: 22),
        ),
      ),
    );
  }
}
