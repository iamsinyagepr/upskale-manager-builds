int _int(Object? v, [int fallback = 0]) =>
    v is int ? v : (v is num ? v.toInt() : fallback);
double _double(Object? v, [double fallback = 0]) =>
    v is num ? v.toDouble() : fallback;
String _str(Object? v, [String fallback = '']) => v is String ? v : fallback;

/// One point along a [DriveRoute]'s shape.
class RoutePoint {
  const RoutePoint({required this.lat, required this.lng});

  final double lat;
  final double lng;

  factory RoutePoint.fromJson(Map<String, dynamic> j) =>
      RoutePoint(lat: _double(j['lat']), lng: _double(j['lng']));
}

/// One turn-by-turn instruction.
class RouteStep {
  const RouteStep({
    required this.instruction,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.lat,
    required this.lng,
  });

  final String instruction;
  final int distanceMeters;
  final int durationSeconds;

  /// Where this step ends and the next one (or the destination) begins —
  /// what the map watches the driver's own position against to decide when
  /// to move on to the next instruction.
  final double lat;
  final double lng;

  factory RouteStep.fromJson(Map<String, dynamic> j) => RouteStep(
    instruction: _str(j['instruction']),
    distanceMeters: _int(j['distance_meters']),
    durationSeconds: _int(j['duration_seconds']),
    lat: _double(j['lat']),
    lng: _double(j['lng']),
  );
}

/// A road-following route between two points, with turn-by-turn steps.
///
/// Named `DriveRoute` rather than `Route` — that name is already Flutter's
/// own (`Navigator`'s `Route<T>`), used constantly throughout this app.
///
/// [points] and [steps] are both empty — never an error — when the backend's
/// Directions proxy is not configured or Google found nothing. See
/// [hasRoute]: the map falls back to its own straight line in that case,
/// exactly as it already does when it has no better data.
class DriveRoute {
  const DriveRoute({
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.steps,
  });

  final List<RoutePoint> points;
  final int distanceMeters;
  final int durationSeconds;
  final List<RouteStep> steps;

  bool get hasRoute => points.isNotEmpty;

  static const empty = DriveRoute(
    points: [],
    distanceMeters: 0,
    durationSeconds: 0,
    steps: [],
  );

  factory DriveRoute.fromJson(Map<String, dynamic> j) => DriveRoute(
    points: [
      for (final p in (j['points'] as List? ?? const []))
        RoutePoint.fromJson(p as Map<String, dynamic>),
    ],
    distanceMeters: _int(j['distance_meters']),
    durationSeconds: _int(j['duration_seconds']),
    steps: [
      for (final s in (j['steps'] as List? ?? const []))
        RouteStep.fromJson(s as Map<String, dynamic>),
    ],
  );
}
