import 'order.dart';

int _int(Object? v, [int fallback = 0]) =>
    v is int ? v : (v is num ? v.toInt() : fallback);

double _double(Object? v, [double fallback = 0]) =>
    v is num ? v.toDouble() : fallback;

double? _doubleOrNull(Object? v) => v is num ? v.toDouble() : null;

String _str(Object? v, [String fallback = '']) => v is String ? v : fallback;

String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;

DateTime? _dateOrNull(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// `offline | available | busy | suspended`.
enum DriverStatus {
  offline,
  available,
  busy,
  suspended;

  static DriverStatus parse(String? raw) => switch (raw) {
    'available' => available,
    'busy' => busy,
    'suspended' => suspended,
    _ => offline,
  };

  String get wire => name;

  String get label => switch (this) {
    offline => 'Offline',
    available => 'Available',
    busy => 'On a job',
    suspended => 'Suspended',
  };

  /// **A driver may only set themselves offline or available.** `busy` follows
  /// from accepting an order and `suspended` is an operator's decision — the
  /// server enforces this as `CanSelfSet`, and the driver screen must not offer
  /// buttons the server will refuse.
  bool get isSelfSettable => this == offline || this == available;

  static const selfSettable = [offline, available];
}

/// Whether a driver may work at all — the tenant's migration 0086.
///
/// A driver applies from Upskale Driver (pending) and an administrator decides
/// in the console. Only an approved driver may come on shift; the server holds
/// everyone else offline. **A missing value is approved**: a server older than
/// approval, and every fixture, describes drivers who are already working.
enum DriverApproval {
  pending,
  approved,
  rejected;

  static DriverApproval parse(String? raw) => switch (raw) {
    'pending' => pending,
    'rejected' => rejected,
    _ => approved,
  };

  String get wire => name;
}

/// What a driver says about themselves when applying — the body of
/// `POST /drivers/me`. The server applies the same rules an administrator
/// adding somebody meets: a car needs its make, model, colour and registration.
class DriverApplication {
  const DriverApplication({
    required this.name,
    required this.phone,
    required this.vehicleType,
    this.vehicleRegistration,
    this.vehicleMake,
    this.vehicleModel,
    this.vehicleColor,
  });

  /// From an earlier application, to apply again after a rejection.
  factory DriverApplication.of(Driver driver) => DriverApplication(
    name: driver.name,
    phone: driver.phone,
    vehicleType: driver.vehicleType ?? '',
    vehicleRegistration: driver.vehicleRegistration,
    vehicleMake: driver.vehicleMake,
    vehicleModel: driver.vehicleModel,
    vehicleColor: driver.vehicleColor,
  );

  static const vehicleTypes = [
    'bicycle',
    'motorcycle',
    'car',
    'van',
    'on_foot',
  ];

  final String name;
  final String phone;

  /// One of [vehicleTypes].
  final String vehicleType;
  final String? vehicleRegistration;
  final String? vehicleMake;
  final String? vehicleModel;
  final String? vehicleColor;

  bool get isCar => vehicleType == 'car';

  Map<String, dynamic> toJson() => {
    'name': name.trim(),
    'phone': phone.trim(),
    'vehicle_type': vehicleType,
    for (final (key, value) in [
      ('vehicle_registration', vehicleRegistration),
      ('vehicle_make', vehicleMake),
      ('vehicle_model', vehicleModel),
      ('vehicle_color', vehicleColor),
    ])
      if (value != null && value.trim().isNotEmpty) key: value.trim(),
  };
}

class Driver {
  const Driver({
    required this.id,
    this.userId,
    required this.name,
    required this.phone,
    this.vehicleType,
    this.vehicleRegistration,
    this.vehicleMake,
    this.vehicleModel,
    this.vehicleColor,
    this.email,
    required this.status,
    this.approval = DriverApproval.approved,
    this.reviewNote,
    this.latitude,
    this.longitude,
    this.locationUpdatedAt,
    required this.rating,
    required this.ratingCount,
  });

  final String id;

  /// Null until the driver signs in for the first time. A row with no user is
  /// somebody who has been onboarded but cannot yet open the app.
  final String? userId;

  final String name;
  final String phone;

  /// bicycle | motorcycle | car | van | on_foot
  final String? vehicleType;
  final String? vehicleRegistration;

  /// Required together with [vehicleRegistration] when [vehicleType] is
  /// 'car' — see the backend's handleCreateDriver/handleUpdateDriver. Null
  /// for every other vehicle type.
  final String? vehicleMake;
  final String? vehicleModel;
  final String? vehicleColor;

  /// The account's sign-in address — present only when the caller is a
  /// superuser. See the backend's handleListDrivers: a support admin sees
  /// every driver's phone number and stops there.
  final String? email;

  final DriverStatus status;

  /// Whether they may work at all; see [DriverApproval].
  final DriverApproval approval;

  /// What the administrator said when they decided, for the driver to read.
  final String? reviewNote;

  final double? latitude;
  final double? longitude;
  final DateTime? locationUpdatedAt;
  final double rating;
  final int ratingCount;

  bool get hasSignedIn => userId != null;
  bool get hasRating => ratingCount > 0;

  factory Driver.fromJson(Map<String, dynamic> j) => Driver(
    id: _str(j['id']),
    userId: _strOrNull(j['user_id']),
    name: _str(j['name']),
    phone: _str(j['phone']),
    vehicleType: _strOrNull(j['vehicle_type']),
    vehicleRegistration: _strOrNull(j['vehicle_registration']),
    vehicleMake: _strOrNull(j['vehicle_make']),
    vehicleModel: _strOrNull(j['vehicle_model']),
    vehicleColor: _strOrNull(j['vehicle_color']),
    email: _strOrNull(j['email']),
    status: DriverStatus.parse(_strOrNull(j['status'])),
    approval: DriverApproval.parse(_strOrNull(j['approval'])),
    reviewNote: _strOrNull(j['review_note']),
    latitude: _doubleOrNull(j['latitude']),
    longitude: _doubleOrNull(j['longitude']),
    locationUpdatedAt: _dateOrNull(j['location_updated_at']),
    rating: _double(j['rating']),
    ratingCount: _int(j['rating_count']),
  );
}

/// `offered | accepted | declined | expired | cancelled`.
///
/// **Only `offered` has exits; every other state is terminal.** An answered
/// offer is a fact about a moment — re-opening a decline would hand the order
/// to a driver who already said no.
enum AssignmentStatus {
  offered,
  accepted,
  declined,
  expired,
  cancelled;

  static AssignmentStatus parse(String? raw) => switch (raw) {
    'accepted' => accepted,
    'declined' => declined,
    'expired' => expired,
    'cancelled' => cancelled,
    _ => offered,
  };

  String get wire => name;

  bool get isTerminal => this != offered;

  String get label => switch (this) {
    offered => 'Offered',
    accepted => 'Accepted',
    declined => 'Declined',
    expired => 'No answer',
    cancelled => 'Withdrawn',
  };
}

/// One offer of one order to one driver.
///
/// Dispatch is an offer/accept queue, not an assignment. At most one `accepted`
/// row exists per order, enforced by a partial unique index — so two drivers
/// tapping accept at once is safe at the storage layer, and the loser gets
/// **409 `already_assigned`. That is a normal outcome, not an error to shout
/// about.**
///
/// Defaults on the server: the sweeper runs every 20s, offers expire after 60s,
/// and each round fans out to 3 drivers.
class OrderAssignment {
  const OrderAssignment({
    required this.id,
    required this.orderId,
    required this.driverId,
    this.driverName,
    required this.status,
    required this.offeredAt,
    this.respondedAt,
    required this.expiresAt,
    this.order,
  });

  final String id;
  final String orderId;
  final String driverId;
  final String? driverName;
  final AssignmentStatus status;
  final DateTime offeredAt;
  final DateTime? respondedAt;

  /// When an unanswered offer stops being live. The server's sweeper acts on
  /// this; nothing relies on a client noticing.
  final DateTime expiresAt;

  /// Embedded on a driver's own offer list — an offer with no pickup, address
  /// or total is not something anyone can decide on.
  final Order? order;

  /// Whether this offer can still be answered right now.
  bool isLive(DateTime now) =>
      status == AssignmentStatus.offered && now.isBefore(expiresAt);

  Duration remaining(DateTime now) {
    final left = expiresAt.difference(now);
    return left.isNegative ? Duration.zero : left;
  }

  factory OrderAssignment.fromJson(Map<String, dynamic> j) => OrderAssignment(
    id: _str(j['id']),
    orderId: _str(j['order_id']),
    driverId: _str(j['driver_id']),
    driverName: _strOrNull(j['driver_name']),
    status: AssignmentStatus.parse(_strOrNull(j['status'])),
    offeredAt: _dateOrNull(j['offered_at']) ?? DateTime.now(),
    respondedAt: _dateOrNull(j['responded_at']),
    expiresAt: _dateOrNull(j['expires_at']) ?? DateTime.now(),
    order: j['order'] is Map<String, dynamic>
        ? Order.fromJson(j['order'] as Map<String, dynamic>)
        : null,
  );
}
