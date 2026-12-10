/// Google Maps' own dark styling, as a Maps JSON style string.
///
/// Passed to `GoogleMap(style: ...)` when the app is in dark mode; `null`
/// (the light branch) leaves Google's default light tiles alone rather than
/// carrying a matching light-mode JSON that would just describe the default.
///
/// **The base fill is darker than a card, on purpose.** An earlier version
/// used the same `#1B1E24` as `AppColors.darkCard` for the map's own
/// background, which read as no floating cards at all — just the map, with
/// a shift card and an offer card blending into it wherever their own
/// shadow was too faint to notice. This follows the same rule the rest of
/// the app already does (see `AppPalette`'s own doc comment: "a card is
/// always LIGHTER than the page behind it") by keying the map's base to
/// `AppColors.darkBg2`, the app's own recessed tone, instead of a colour
/// borrowed from the thing meant to sit above it.
///
/// Duplicated in the customer app (`frontend`) rather than shared — the two
/// are separate Flutter packages with no common library between them, the
/// same reason `repository.DistanceKm`'s pricing math is duplicated between
/// this repo and the Go backend. Keep the two in sync by hand if this
/// changes.
const mapStyleDark = '''
[
  {"elementType": "geometry", "stylers": [{"color": "#07080B"}]},
  {"elementType": "labels.text.stroke", "stylers": [{"color": "#07080B"}]},
  {"elementType": "labels.text.fill", "stylers": [{"color": "#7A7F88"}]},
  {"featureType": "administrative.locality", "elementType": "labels.text.fill", "stylers": [{"color": "#A6ABB4"}]},
  {"featureType": "poi", "elementType": "labels.text.fill", "stylers": [{"color": "#7A7F88"}]},
  {"featureType": "poi.park", "elementType": "geometry", "stylers": [{"color": "#0D1712"}]},
  {"featureType": "poi.park", "elementType": "labels.text.fill", "stylers": [{"color": "#3E7A52"}]},
  {"featureType": "road", "elementType": "geometry", "stylers": [{"color": "#20242C"}]},
  {"featureType": "road", "elementType": "geometry.stroke", "stylers": [{"color": "#07080B"}]},
  {"featureType": "road", "elementType": "labels.text.fill", "stylers": [{"color": "#7A7F88"}]},
  {"featureType": "road.highway", "elementType": "geometry", "stylers": [{"color": "#2C303A"}]},
  {"featureType": "road.highway", "elementType": "geometry.stroke", "stylers": [{"color": "#07080B"}]},
  {"featureType": "road.highway", "elementType": "labels.text.fill", "stylers": [{"color": "#A6ABB4"}]},
  {"featureType": "transit", "elementType": "geometry", "stylers": [{"color": "#20242C"}]},
  {"featureType": "transit.station", "elementType": "labels.text.fill", "stylers": [{"color": "#7A7F88"}]},
  {"featureType": "water", "elementType": "geometry", "stylers": [{"color": "#050F0A"}]},
  {"featureType": "water", "elementType": "labels.text.fill", "stylers": [{"color": "#3E7A52"}]}
]
''';
