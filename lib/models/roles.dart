/// What one credential turns out to be.
///
/// The app makes exactly one call to find out — `GET /me/roles` — and renders
/// whatever comes back. **It never lets the person choose a role.** A client
/// offering "sign in as an admin" is choosing a UI, not a permission, and the
/// server behaves identically either way; all such a control can do is mislead
/// whoever taps it.
library;

import 'driver.dart';

String _str(Object? v, [String fallback = '']) => v is String ? v : fallback;

String? _strOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;

bool _bool(Object? v, [bool fallback = false]) => v is bool ? v : fallback;

class UserProfile {
  const UserProfile({
    required this.id,
    this.displayName,
    this.email,
    this.phone,
    required this.isAnonymous,
  });

  final String id;
  final String? displayName;
  final String? email;
  final String? phone;

  /// The customer app signs in anonymously on launch, so this is true for many
  /// rows. **Upskale Manager rejects an anonymous account outright** — it can never be
  /// staff, a driver or an admin, so letting one through produces a signed-in
  /// user with no roles and a blank screen.
  final bool isAnonymous;

  String get label => displayName ?? email ?? phone ?? 'Signed in';

  factory UserProfile.fromJson(Map<String, dynamic> j) => UserProfile(
    id: _str(j['id']),
    displayName: _strOrNull(j['display_name']) ?? _strOrNull(j['name']),
    email: _strOrNull(j['email']),
    phone: _strOrNull(j['phone']),
    isAnonymous: _bool(j['is_anonymous']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'display_name': displayName,
    'email': email,
    'phone': phone,
    'is_anonymous': isAnonymous,
  };
}

/// A grant in the `admins` table. `support` reads everything and moves orders;
/// `superuser` can also create stores, drivers and other admins.
class AdminGrant {
  const AdminGrant({required this.level});

  final String level; // support | superuser

  bool get isSuperuser => level == 'superuser';

  /// Deleting a store or onboarding a driver is a superuser's; day-to-day
  /// dispatch oversight is not, which is the whole reason there are two levels.
  bool get canOnboard => isSuperuser;

  factory AdminGrant.fromJson(Map<String, dynamic> j) =>
      AdminGrant(level: _str(j['level'], 'support'));

  Map<String, dynamic> toJson() => {'level': level};
}

/// One row of `store_staff`. A user may staff SEVERAL stores — the primary key
/// is the (store, user) pair — so the app carries a picker rather than assuming
/// there is one.
class StaffMembership {
  const StaffMembership({
    required this.storeId,
    required this.name,
    required this.slug,
    required this.role,
  });

  final String storeId;
  final String name;
  final String slug;

  /// `owner | staff`. The server currently treats the two identically —
  /// `requireStoreStaff` accepts both — so **do not hide anything behind this
  /// until the server enforces it too**, or the hiding is decoration.
  final String role;

  bool get isOwner => role == 'owner';

  /// Somebody who works this shop's order queue without standing at its till.
  ///
  /// The same permissions as staff - every server check that asks "is this
  /// person staff of this store" answers yes. What it changes is the surface:
  /// a till, a cash-up and a card machine belong to somebody at a counter.
  bool get isCoordinator => role == 'coordinator';

  /// Somebody who cooks this shop's orders and touches nothing else.
  ///
  /// Same permissions as staff on the server, same as a coordinator - what it
  /// changes is the surface. A kitchen gets a ticket board and the status
  /// machine; the till, the cash-up and the menu are somebody else's.
  bool get isKitchen => role == 'kitchen';

  factory StaffMembership.fromJson(Map<String, dynamic> j) => StaffMembership(
    storeId: _str(j['store_id']),
    name: _str(j['name']),
    slug: _str(j['slug']),
    role: _str(j['role'], 'staff'),
  );

  Map<String, dynamic> toJson() => {
    'store_id': storeId,
    'name': name,
    'slug': slug,
    'role': role,
  };
}

/// One row of `GET /admin/stores/{id}/staff` — a membership seen from the
/// admin side, where the person matters more than the store.
class StoreStaff {
  const StoreStaff({
    required this.userId,
    required this.role,
    this.displayName,
    this.email,
  });

  final String userId;
  final String role; // owner | staff
  final String? displayName;
  final String? email;

  String get label => displayName ?? email ?? userId;

  factory StoreStaff.fromJson(Map<String, dynamic> j) => StoreStaff(
    userId: _str(j['user_id']),
    role: _str(j['role'], 'staff'),
    displayName: _strOrNull(j['display_name']),
    email: _strOrNull(j['email']),
  );
}

/// The driver half of `GET /me/roles`, enough to open the driver screens
/// without a second call.
///
/// **An applicant has one of these too.** Somebody who applied from Upskale
/// Driver is a driver record waiting for a decision, and the app needs to tell
/// "waiting" from "not a driver" — so [approval] is here, and only an approved
/// identity counts as a driver anywhere a role is read (see [Roles.isDriver]).
class DriverIdentity {
  const DriverIdentity({
    required this.id,
    required this.name,
    required this.status,
    this.approval = DriverApproval.approved,
    this.reviewNote,
  });

  final String id;
  final String name;
  final String status; // offline | available | busy | suspended
  final DriverApproval approval;

  /// What the administrator said, shown to somebody who was turned down.
  final String? reviewNote;

  bool get isApproved => approval == DriverApproval.approved;

  factory DriverIdentity.fromJson(Map<String, dynamic> j) => DriverIdentity(
    id: _str(j['id']),
    name: _str(j['name']),
    status: _str(j['status'], 'offline'),
    approval: DriverApproval.parse(j['approval'] as String?),
    reviewNote: _strOrNull(j['review_note']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'status': status,
    'approval': approval.wire,
    if (reviewNote != null) 'review_note': reviewNote,
  };
}

/// The whole answer, in one round trip, so the shell decides what to render
/// without three calls and three loading states.
class Roles {
  const Roles({
    required this.user,
    this.admin,
    this.stores = const [],
    this.driver,
    this.modules = const {},
  });

  final UserProfile user;

  /// Null when this account is not an administrator.
  final AdminGrant? admin;

  /// `[]` when this account staffs no store.
  final List<StaffMembership> stores;

  /// Null when this account is not a driver.
  final DriverIdentity? driver;

  /// Which of driver/till/manager/customer this deployment has bought —
  /// answers "what has this tenant paid for", a different question from
  /// admin/stores/driver above, which answer "what is this account granted".
  /// A role can be granted and still be unreachable if its module is off.
  ///
  /// `{}` (the default) means every module is treated as enabled — the same
  /// permissive fallback a server that predates this field, or a demo/test
  /// fixture built with the plain constructor, gets. See AppMode.availableTo,
  /// the one place this is actually read.
  final Map<String, bool> modules;

  bool get isAdmin => admin != null;

  /// Whether this account works a till anywhere.
  ///
  /// **Not simply "staffs a store".** A coordinator is a member of every shop
  /// whose queue they watch, and somebody in a kitchen is a member of the shop
  /// they cook for, so counting memberships offered both of them the till - the
  /// one surface those roles exist to keep them away from. Neither is standing
  /// at a counter, and a drawer nobody is at cannot be cashed up.
  ///
  /// **Every role added here must be excluded here too.** Getting this wrong
  /// for coordinator produced two bugs at once: the till appeared for somebody
  /// who should never see it, and - because hasNoRole reads this - a person
  /// with two shops was told nothing had been granted to them.
  bool get isStaff => stores.any((s) => !s.isCoordinator && !s.isKitchen);

  /// A driver who may work. An applicant still waiting, or turned down, is
  /// not one yet: they have [driver] and nothing it opens.
  bool get isDriver => driver?.isApproved ?? false;

  /// The shops this person coordinates, which may be several.
  ///
  /// The whole point of the role: a shop with no device still has its queue
  /// watched, by somebody watching a handful of them at once.
  List<StaffMembership> get coordinated => [
    for (final s in stores)
      if (s.isCoordinator) s,
  ];

  bool get isCoordinator => coordinated.isNotEmpty;

  /// The shops this person cooks for. One, in practice - a kitchen is a room.
  List<StaffMembership> get kitchens => [
    for (final s in stores)
      if (s.isKitchen) s,
  ];

  bool get isKitchen => kitchens.isNotEmpty;

  /// A signed-in account with nothing to show. It is a real state — somebody
  /// signed in whom nobody has granted anything — and it needs its own screen,
  /// not an empty dashboard.
  ///
  /// **Every role isStaff excludes has to be named here.** isStaff means "works
  /// a till", and deliberately leaves out coordinators and kitchens - so
  /// reading it alone told somebody who coordinates two shops, and later
  /// somebody who cooks at one, that nothing had been granted to them. On the
  /// one screen whose whole job is to say what you can do.
  ///
  /// The two getters move together. A role added to the exclusion list in
  /// isStaff and forgotten here produces exactly that bug, which is why
  /// coordinator_roles_test.dart asserts it for both.
  bool get hasNoRole =>
      !isAdmin && !isStaff && !isCoordinator && !isKitchen && !isDriver;

  StaffMembership? storeById(String id) {
    for (final s in stores) {
      if (s.storeId == id) return s;
    }
    return null;
  }

  factory Roles.fromJson(Map<String, dynamic> j) => Roles(
    user: UserProfile.fromJson(
      (j['user'] as Map<String, dynamic>?) ?? const {},
    ),
    admin: j['admin'] is Map<String, dynamic>
        ? AdminGrant.fromJson(j['admin'] as Map<String, dynamic>)
        : null,
    stores: (j['stores'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(StaffMembership.fromJson)
        .toList(growable: false),
    driver: j['driver'] is Map<String, dynamic>
        ? DriverIdentity.fromJson(j['driver'] as Map<String, dynamic>)
        : null,
    modules:
        (j['modules'] as Map<String, dynamic>?)?.map(
          (key, value) => MapEntry(key, value == true),
        ) ??
        const {},
  );

  /// For [rolesProvider]'s local cache — see `lib/core/providers.dart`. Not
  /// meant to match the server's own `/me/roles` wire shape exactly, only to
  /// round-trip through [Roles.fromJson] on this device.
  Map<String, dynamic> toJson() => {
    'user': user.toJson(),
    'admin': admin?.toJson(),
    'stores': stores.map((s) => s.toJson()).toList(),
    'driver': driver?.toJson(),
    'modules': modules,
  };
}

/// One person's posting at one store, seen from the platform.
class StaffPost {
  const StaffPost({
    required this.storeId,
    required this.storeName,
    required this.role,
  });

  final String storeId;
  final String storeName;
  final String role;

  factory StaffPost.fromJson(Map<String, dynamic> j) => StaffPost(
    storeId: j['store_id'] as String? ?? '',
    storeName: j['store_name'] as String? ?? '',
    role: j['role'] as String? ?? 'staff',
  );
}

/// One account and everywhere it works.
///
/// The cross-store staff screen lists people rather than memberships: "where
/// does this person already work, and where should they also work" is not a
/// question a per-store list can answer without opening every store in turn.
class StaffPerson {
  const StaffPerson({
    required this.userId,
    this.displayName,
    this.email,
    required this.posts,
  });

  final String userId;
  final String? displayName;
  final String? email;
  final List<StaffPost> posts;

  String get label => displayName?.trim().isNotEmpty == true
      ? displayName!.trim()
      : (email ?? 'Unknown');

  bool worksAt(String storeId) => posts.any((p) => p.storeId == storeId);

  factory StaffPerson.fromJson(Map<String, dynamic> j) => StaffPerson(
    userId: j['user_id'] as String? ?? '',
    displayName: j['display_name'] as String?,
    email: j['email'] as String?,
    posts: (j['posts'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(StaffPost.fromJson)
        .toList(growable: false),
  );
}
