import 'driver.dart' show AssignmentStatus;

int _int(Object? v, [int fallback = 0]) =>
    v is int ? v : (v is num ? v.toInt() : fallback);

double _double(Object? v, [double fallback = 0]) =>
    v is num ? v.toDouble() : fallback;

String _str(Object? v, [String fallback = '']) => v is String ? v : fallback;

String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;

DateTime? _dateOrNull(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// `requested | accepted | in_progress | completed | cancelled`.
///
/// The Dart twin of `rideTransitions` in `backend/internal/models/ride.go` —
/// see [OrderStatus] in `order.dart` for why a copy is kept at all.
enum RideStatus {
  requested,
  accepted,
  inProgress,
  completed,
  cancelled;

  static RideStatus parse(String? raw) => switch (raw) {
    'accepted' => accepted,
    'in_progress' => inProgress,
    'completed' => completed,
    'cancelled' => cancelled,
    _ => requested,
  };

  String get wire => switch (this) {
    inProgress => 'in_progress',
    _ => name,
  };

  bool get isTerminal => this == completed || this == cancelled;

  String get label => switch (this) {
    requested => 'Finding a driver',
    accepted => 'Driver on the way',
    inProgress => 'On the way',
    completed => 'Completed',
    cancelled => 'Cancelled',
  };

  /// The one move legal from here, for a driver — mirrors how
  /// `_CurrentJob` reads `Order.allowedTransitions` down to a single
  /// button rather than offering a menu of statuses. `requested` has no
  /// driver-facing move at all: that step is dispatch's, not the driver's
  /// to push.
  RideStatus? get nextForDriver => switch (this) {
    accepted => inProgress,
    inProgress => completed,
    _ => null,
  };
}

/// One customer going from one point to another — the ride equivalent of
/// [Order], and deliberately carrying none of its baggage: no store, no
/// items, no fulfilment type.
///
/// This is the DRIVER's view of a ride: it has no customer name or phone,
/// because the backend does not join one in for a driver to read yet — see
/// `readRideColumns` in `internal/repository/rides.go`, which only ever
/// joins the DRIVER's own name and phone, for the customer's benefit. A
/// driver identifies the trip by its pickup address, the same way a map pin
/// would — except for a ride booked for somebody else, which carries that
/// passenger's name and number ([passengerName], migration 0073).
class Ride {
  const Ride({
    required this.id,
    this.driverId,
    required this.status,
    this.pickupAddress,
    required this.pickupLatitude,
    required this.pickupLongitude,
    this.dropoffAddress,
    required this.dropoffLatitude,
    required this.dropoffLongitude,
    required this.distanceKm,
    required this.fareCents,
    required this.currency,
    this.paymentMethod,
    this.passengerName,
    this.passengerPhone,
    this.kind = 'ride',
    this.parcelDirection,
    this.parcelDescription,
    this.parcelSize,
    this.cancellationReason,
    required this.requestedAt,
    this.acceptedAt,
    this.pickedUpAt,
    this.completedAt,
    this.cancelledAt,
  });

  final String id;
  final String? driverId;

  final RideStatus status;

  final String? pickupAddress;
  final double pickupLatitude;
  final double pickupLongitude;
  final String? dropoffAddress;
  final double dropoffLatitude;
  final double dropoffLongitude;

  final double distanceKm;
  final int fareCents;
  final String currency;

  /// A plain string, matching how `Order.paymentMethod` is carried — no
  /// Dart enum for this exists anywhere in the app.
  final String? paymentMethod;

  /// Who to pick up, when the ride was booked for somebody else, and the
  /// number to ring on arrival. Both null when the customer rides.
  final String? passengerName;
  final String? passengerPhone;

  /// 'ride' or 'parcel' (migration 0074). A parcel says which way it goes
  /// ('send': the customer hands it over and [passengerName] receives it;
  /// 'receive': [passengerName] hands it over and the customer receives
  /// it), what it is, and a rough size.
  final String kind;
  final String? parcelDirection;
  final String? parcelDescription;
  final String? parcelSize;

  bool get isParcel => kind == 'parcel';

  /// For a parcel, whether the named person is at the pickup (receive) -
  /// otherwise they are at the drop-off.
  bool get contactAtPickup => !isParcel || parcelDirection == 'receive';

  final String? cancellationReason;

  final DateTime requestedAt;
  final DateTime? acceptedAt;
  final DateTime? pickedUpAt;
  final DateTime? completedAt;
  final DateTime? cancelledAt;

  factory Ride.fromJson(Map<String, dynamic> j) => Ride(
    id: _str(j['id']),
    driverId: _strOrNull(j['driver_id']),
    status: RideStatus.parse(_strOrNull(j['status'])),
    pickupAddress: _strOrNull(j['pickup_address']),
    pickupLatitude: _double(j['pickup_latitude']),
    pickupLongitude: _double(j['pickup_longitude']),
    dropoffAddress: _strOrNull(j['dropoff_address']),
    dropoffLatitude: _double(j['dropoff_latitude']),
    dropoffLongitude: _double(j['dropoff_longitude']),
    distanceKm: _double(j['distance_km']),
    fareCents: _int(j['fare_cents']),
    currency: _str(j['currency'], 'ZAR'),
    paymentMethod: _strOrNull(j['payment_method']),
    passengerName: _strOrNull(j['passenger_name']),
    passengerPhone: _strOrNull(j['passenger_phone']),
    kind: _str(j['kind'], 'ride'),
    parcelDirection: _strOrNull(j['parcel_direction']),
    parcelDescription: _strOrNull(j['parcel_description']),
    parcelSize: _strOrNull(j['parcel_size']),
    cancellationReason: _strOrNull(j['cancellation_reason']),
    requestedAt: _dateOrNull(j['requested_at']) ?? DateTime.now(),
    acceptedAt: _dateOrNull(j['accepted_at']),
    pickedUpAt: _dateOrNull(j['picked_up_at']),
    completedAt: _dateOrNull(j['completed_at']),
    cancelledAt: _dateOrNull(j['cancelled_at']),
  );
}

/// One offer of one ride to one driver — a direct rename of
/// [OrderAssignment] onto rides, reusing the same [AssignmentStatus] the
/// backend's `RideAssignment` reuses.
class RideAssignment {
  const RideAssignment({
    required this.id,
    required this.rideId,
    required this.driverId,
    required this.status,
    required this.offeredAt,
    this.respondedAt,
    required this.expiresAt,
    this.ride,
  });

  final String id;
  final String rideId;
  final String driverId;
  final AssignmentStatus status;
  final DateTime offeredAt;
  final DateTime? respondedAt;

  /// When an unanswered offer stops being live. The server's sweeper acts on
  /// this; nothing here relies on a client noticing on its own.
  final DateTime expiresAt;

  /// Embedded when an offer is listed for a driver to answer — an offer
  /// with no pickup or dropoff is not something anyone can decide on.
  final Ride? ride;

  bool isLive(DateTime now) =>
      status == AssignmentStatus.offered && now.isBefore(expiresAt);

  Duration remaining(DateTime now) {
    final left = expiresAt.difference(now);
    return left.isNegative ? Duration.zero : left;
  }

  factory RideAssignment.fromJson(Map<String, dynamic> j) => RideAssignment(
    id: _str(j['id']),
    rideId: _str(j['ride_id']),
    driverId: _str(j['driver_id']),
    status: AssignmentStatus.parse(_strOrNull(j['status'])),
    offeredAt: _dateOrNull(j['offered_at']) ?? DateTime.now(),
    respondedAt: _dateOrNull(j['responded_at']),
    expiresAt: _dateOrNull(j['expires_at']) ?? DateTime.now(),
    ride: j['ride'] is Map<String, dynamic>
        ? Ride.fromJson(j['ride'] as Map<String, dynamic>)
        : null,
  );
}
