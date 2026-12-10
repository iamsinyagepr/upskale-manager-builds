import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_button.dart';

/// Placing a shop on the map, before it has a name.
///
/// **A fixed pin over a moving map**, rather than a marker somebody drags. The
/// two look the same and behave very differently on a phone: a dragged marker
/// disappears under the thumb at exactly the moment precision matters, and a
/// mis-drag moves the shop without anybody noticing. Here the target never
/// moves and the world slides under it.
///
/// Deliberately no address lookup. There is no geocoding package in this app,
/// and inventing one would put a second, worse source of truth beside the
/// coordinates - the pin is what delivery pricing, range checks and dispatch
/// all read, and the address is a label a human types.
class StoreLocationPicker extends StatefulWidget {
  const StoreLocationPicker({required this.onPicked, super.key});

  final ValueChanged<LatLng> onPicked;

  /// Thohoyandou, where most of the catalogue is. A default that is at least in
  /// the right country beats one in the Atlantic, which is where (0, 0) puts
  /// somebody who has denied location access.
  static const fallback = LatLng(-22.9456, 30.4847);

  @override
  State<StoreLocationPicker> createState() => _StoreLocationPickerState();
}

class _StoreLocationPickerState extends State<StoreLocationPicker> {
  GoogleMapController? _map;

  /// Where the pin currently sits: the map's centre, tracked as it moves.
  LatLng _centre = StoreLocationPicker.fallback;
  bool _locating = true;

  @override
  void initState() {
    super.initState();
    _startNearMe();
  }

  @override
  void dispose() {
    _map?.dispose();
    super.dispose();
  }

  /// Opens on the operator's own position when they will give it.
  ///
  /// A convenience, not a requirement: somebody onboarding a shop in another
  /// town still pans there, and a refusal simply leaves the map on the
  /// fallback. Failure is silent for that reason.
  Future<void> _startNearMe() async {
    try {
      if (await Geolocator.isLocationServiceEnabled()) {
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.always ||
            permission == LocationPermission.whileInUse) {
          final position = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 15),
            ),
          );
          if (!mounted) return;
          final here = LatLng(position.latitude, position.longitude);
          setState(() => _centre = here);
          await _map?.animateCamera(CameraUpdate.newLatLngZoom(here, 16));
        }
      }
    } catch (_) {
      // No fix. The fallback stands and the operator pans.
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Drag the map to put the marker on the shop. This is what delivery '
          'distance, range and driver dispatch are all measured from.',
          style: AppText.micro.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            height: 280,
            child: Stack(
              alignment: Alignment.center,
              children: [
                GoogleMap(
                  initialCameraPosition: CameraPosition(
                    target: _centre,
                    zoom: 14,
                  ),
                  onMapCreated: (controller) => _map = controller,
                  // Tracked continuously rather than on idle: the label under
                  // the map updates as it moves, so it is obvious the pin is
                  // reading the centre and not something else.
                  onCameraMove: (position) => setState(() {
                    _centre = position.target;
                  }),
                  myLocationEnabled: true,
                  myLocationButtonEnabled: true,
                  zoomControlsEnabled: false,
                  mapToolbarEnabled: false,
                ),
                // The pin. Offset upward by half its height so the point sits
                // on the centre rather than the middle of the icon.
                const Padding(
                  padding: EdgeInsets.only(bottom: 28),
                  child: Icon(Icons.place, size: 36, color: AppColors.error),
                ),
                if (_locating)
                  Positioned(
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: palette.card,
                        border: palette.edge,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'Finding you…',
                        style: AppText.micro.copyWith(color: palette.text2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${_centre.latitude.toStringAsFixed(5)}, '
          '${_centre.longitude.toStringAsFixed(5)}',
          textAlign: TextAlign.center,
          style: AppText.micro.copyWith(color: palette.text2),
        ),
        const SizedBox(height: 12),
        AppButton(
          label: 'Use this location',
          expand: true,
          padding: const EdgeInsets.symmetric(vertical: 14),
          onPressed: () => widget.onPicked(_centre),
        ),
      ],
    );
  }
}
