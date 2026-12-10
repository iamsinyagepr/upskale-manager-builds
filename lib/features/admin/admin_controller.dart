import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/backend/backend.dart';
import '../../core/providers.dart';
import '../../models/catalogue.dart';
import '../../models/driver.dart';
import '../../models/order.dart';
import '../../models/order_stats.dart';
import '../../models/roles.dart';

/// Which pane of the admin screen is showing.
enum AdminPane {
  dashboard,
  stores,
  brands,
  staff,
  drivers,
  orders,
  stock;

  String get label => switch (this) {
    dashboard => 'Overview',
    stores => 'Stores',
    // "Franchises" rather than "Brands": the word an operator uses for the
    // thing they are trying to do is the one that belongs on the tab.
    brands => 'Franchises',
    staff => 'Staff',
    drivers => 'Drivers',
    orders => 'Orders',
    stock => 'Stock',
  };

  /// Whether an ordinary administrator may open this.
  ///
  /// Stock is the exception: an ingredient count is the shop's money on a
  /// shelf, and nothing downstream can tell a wrong count from a right one -
  /// there is no receipt to check it against, only the shelf. Refilling,
  /// linking a recipe and reading the usage are the same authority in three
  /// shapes, and the third is what would catch the other two.
  bool get isSuperuserOnly => this == AdminPane.stock;
}

class AdminState {
  const AdminState({
    this.pane = AdminPane.stores,
    this.stores = const [],
    this.drivers = const [],
    this.orders = const [],
    this.staff = const {},
    this.search = '',
    this.query = const OrderQuery(),
    this.range = StatsRange.sevenDays,
    this.stats,
    this.currency = 'ZAR',
    this.loading = true,
    this.error,
    this.notice,
    this.busy = false,
    this.creating = false,
  });

  final AdminPane pane;

  /// Every store, **including inactive and soft-deleted ones**. The public list
  /// hides those, and an operator looking for the shop that has stopped taking
  /// orders is looking for exactly one of them.
  final List<Store> stores;

  final List<Driver> drivers;
  final List<Order> orders;

  /// Staff per store, filled in when a store is expanded rather than up front —
  /// one request per store on load would be a request per store on load.
  final Map<String, List<StoreStaff>> staff;

  /// The store-list search box. Nothing to do with [query], which narrows
  /// orders — two different questions that both used to be called "query".
  final String search;

  /// What the dashboard and the order list are both looking at. **One filter
  /// for both**, so a number and the orders behind it cannot disagree.
  final OrderQuery query;

  final StatsRange range;

  /// null while the first request is in flight, which is different from
  /// [OrderStats.empty] — one is "we do not know yet", the other is "nothing
  /// happened".
  final OrderStats? stats;

  /// Every store on one platform bills in one currency today. When that stops
  /// being true this is the thing that has to change, so it is a field rather
  /// than a constant buried in the widgets.
  final String currency;

  /// Whether the "onboard a store" / "add a driver" form is open.
  ///
  /// Lifted out of the panes because the button that opens it now lives in the
  /// header, beside the tabs, and a pane cannot own state its trigger sits
  /// outside of.
  final bool creating;

  final bool loading;
  final Object? error;
  final String? notice;
  final bool busy;

  AdminState copyWith({
    AdminPane? pane,
    List<Store>? stores,
    List<Driver>? drivers,
    List<Order>? orders,
    Map<String, List<StoreStaff>>? staff,
    String? search,
    OrderQuery? query,
    StatsRange? range,
    bool? creating,
    OrderStats? stats,
    bool clearStats = false,
    bool? loading,
    Object? error,
    bool clearError = false,
    String? notice,
    bool clearNotice = false,
    bool? busy,
  }) => AdminState(
    pane: pane ?? this.pane,
    stores: stores ?? this.stores,
    drivers: drivers ?? this.drivers,
    orders: orders ?? this.orders,
    staff: staff ?? this.staff,
    search: search ?? this.search,
    query: query ?? this.query,
    range: range ?? this.range,
    creating: creating ?? this.creating,
    stats: clearStats ? null : (stats ?? this.stats),
    // Not a parameter: nothing changes it at run time yet, and a copyWith
    // that can silently redenominate a screen of money is a bad idea to
    // leave lying around.
    currency: currency,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
    notice: clearNotice ? null : (notice ?? this.notice),
    busy: busy ?? this.busy,
  );
}

/// The cross-store surface: onboard a shop, grant somebody access to it, add a
/// driver, and watch every queue at once.
///
/// Each pane loads on the way in and not before. An admin who opens this to
/// grant one person access should not pull every driver and every order in the
/// system to do it.
class AdminController extends StateNotifier<AdminState> {
  AdminController(this._backend) : super(const AdminState()) {
    load();
  }

  final Backend _backend;

  Future<void> load() async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      switch (state.pane) {
        case AdminPane.dashboard:
          // The store list comes with it, and not for show: the by-store
          // breakdown labels a UUID, and the filter chip has to name the shop
          // somebody just tapped.
          final stats = await _backend.adminOrderStats(state.query);
          final stores = state.stores.isNotEmpty
              ? state.stores
              : (await _backend.adminStores(limit: 100)).data;
          state = state.copyWith(stats: stats, stores: stores, loading: false);
        case AdminPane.stores:
          final page = await _backend.adminStores(
            query: state.search.isEmpty ? null : state.search,
            limit: 50,
          );
          state = state.copyWith(stores: page.data, loading: false);
        case AdminPane.brands:
        case AdminPane.staff:
        case AdminPane.stock:
          // The store list for all three. None of their own data comes from
          // here - they fetch that themselves; stock's counts are loaded per
          // shop by StockController - but each acts on a SHOP, so the list of
          // shops is what they cannot work without.
          final page = await _backend.adminStores(limit: 100);
          state = state.copyWith(stores: page.data, loading: false);
        case AdminPane.drivers:
          final page = await _backend.adminDrivers(limit: 50);
          state = state.copyWith(drivers: page.data, loading: false);
        case AdminPane.orders:
          final page = await _backend.adminOrders(
            query: state.query,
            limit: 50,
          );
          state = state.copyWith(orders: page.data, loading: false);
      }
    } catch (error) {
      state = state.copyWith(loading: false, error: error);
    }
  }

  void show(AdminPane pane) {
    if (pane == state.pane) return;
    // A half-filled "add a driver" form left open behind the Stores tab would
    // reappear on the way back with somebody's details still in it.
    state = state.copyWith(
      pane: pane,
      creating: false,
      clearError: true,
      clearNotice: true,
    );
    load();
  }

  void searchStores(String text) {
    state = state.copyWith(search: text);
    load();
  }

  // --- The dashboard's filters ---------------------------------------------
  //
  // Every one of these rewrites the shared [OrderQuery] and reloads. They read
  // as a lot of one-line methods, and the alternative — one setter taking a
  // field name — trades the compiler's help for brevity on a screen whose whole
  // job is to not lie about what it is showing.

  /// Opens or closes the creation form for whichever pane is showing.
  void setCreating(bool creating) {
    state = state.copyWith(creating: creating);
  }

  void setRange(StatsRange range) {
    final (from, to) = range.bounds(DateTime.now());
    state = state.copyWith(
      range: range,
      query: state.query
          .copyWith(clearRange: true)
          .copyWith(from: from, to: to),
      clearStats: true,
    );
    load();
  }

  void filterStatus(String? key) => _narrow(
    key == null
        ? state.query.copyWith(clearStatus: true)
        : state.query.copyWith(status: OrderStatus.parse(key)),
  );

  void filterFulfilment(String? key) => _narrow(
    key == null
        ? state.query.copyWith(clearFulfilment: true)
        : state.query.copyWith(fulfilmentType: key),
  );

  void filterPayment(String? key) => _narrow(
    key == null
        ? state.query.copyWith(clearPayment: true)
        : state.query.copyWith(paymentMethod: key),
  );

  void filterChannel(String? key) => _narrow(
    key == null
        ? state.query.copyWith(clearChannel: true)
        : state.query.copyWith(channel: key),
  );

  /// Finds every order from one person, by number, email or name.
  ///
  /// The question this answers is always the same one: somebody has rung the
  /// shop about an order and given a phone number. Matched as a substring with
  /// the punctuation stripped from both sides, because a number is written
  /// 0821234567 as often as +27 82 123 4567.
  void filterCustomer(String? text) {
    final trimmed = text?.trim();
    _narrow(
      trimmed == null || trimmed.isEmpty
          ? state.query.copyWith(clearCustomer: true)
          : state.query.copyWith(customer: trimmed),
    );
  }

  void filterStore(String? key) => _narrow(
    key == null
        ? state.query.copyWith(clearStore: true)
        : state.query.copyWith(storeId: key),
  );

  void dropFilter(String kind) => _narrow(switch (kind) {
    'store' => state.query.copyWith(clearStore: true),
    'status' => state.query.copyWith(clearStatus: true),
    'fulfilment' => state.query.copyWith(clearFulfilment: true),
    'payment' => state.query.copyWith(clearPayment: true),
    'channel' => state.query.copyWith(clearChannel: true),
    'customer' => state.query.copyWith(clearCustomer: true),
    _ => state.query,
  });

  /// Clears everything except the date range, which is a window rather than a
  /// filter — dropping it too would silently widen the screen to all time.
  void clearFilters() {
    final (from, to) = state.range.bounds(DateTime.now());
    _narrow(OrderQuery(from: from, to: to));
  }

  void _narrow(OrderQuery query) {
    state = state.copyWith(query: query, clearStats: true);
    load();
  }

  Future<void> loadStaff(String storeId) async {
    if (state.staff.containsKey(storeId)) return;
    try {
      final staff = await _backend.storeStaff(storeId);
      state = state.copyWith(staff: {...state.staff, storeId: staff});
    } on ApiException catch (e) {
      state = state.copyWith(notice: e.displayMessage);
    }
  }

  /// Gives a driver with no account a way into the app.
  Future<bool> createDriverLogin(
    String driverId, {
    required String email,
    required String password,
  }) async {
    state = state.copyWith(busy: true, clearNotice: true);
    try {
      final driver = await _backend.createDriverLogin(
        driverId,
        email: email,
        password: password,
      );
      state = state.copyWith(
        busy: false,
        drivers: [
          for (final d in state.drivers)
            if (d.id == driver.id) driver else d,
        ],
        notice:
            '${driver.name} can sign in now. Give them the password '
            'directly.',
      );
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, notice: e.displayMessage);
      return false;
    }
  }

  /// Changes an existing login's email and/or password — [createDriverLogin]
  /// only covers a driver who has none yet.
  Future<bool> updateDriverCredentials(
    String driverId, {
    String? email,
    String? password,
  }) async {
    state = state.copyWith(busy: true, clearNotice: true);
    try {
      final driver = await _backend.updateDriverCredentials(
        driverId,
        email: email,
        password: password,
      );
      state = state.copyWith(
        busy: false,
        drivers: [
          for (final d in state.drivers)
            if (d.id == driver.id) driver else d,
        ],
        notice: 'Their sign-in details are updated.',
      );
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, notice: e.displayMessage);
      return false;
    }
  }

  /// Gives one staff member the code they take the till with.
  Future<bool> setAccessCode(String storeId, String userId, String code) async {
    state = state.copyWith(busy: true, clearNotice: true);
    try {
      await _backend.setAccessCode(storeId, userId, code);
      state = state.copyWith(
        busy: false,
        notice: 'Their till code is set. Give it to them directly.',
      );
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, notice: e.displayMessage);
      return false;
    }
  }

  /// Grants a membership **by email**, creating the account when there is
  /// none.
  ///
  /// Not by user id: an id is not something an operator can know or type, and
  /// the address is the only handle anybody has on a colleague who has not
  /// signed in. A [password] creates the account outright — an address that
  /// already belongs to somebody wins, so this never resets one in use.
  Future<bool> grantStaff(
    String storeId, {
    required String email,
    required String role,
    String? password,
    String? name,
  }) async {
    state = state.copyWith(busy: true, clearNotice: true);
    try {
      final member = await _backend.grantStaff(
        storeId,
        email: email,
        role: role,
        password: password,
        name: name,
      );
      state = state.copyWith(
        busy: false,
        staff: {
          ...state.staff,
          storeId: [...?state.staff[storeId], member],
        },
        notice: '${member.label} can now open $role for this store.',
      );
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(
        busy: false,
        notice: e.isNotFound
            // The likeliest failure, and the one worth explaining rather than
            // reporting: nobody has signed in with that address yet.
            ? 'No account with that email yet. Ask them to sign in once first.'
            : e.displayMessage,
      );
      return false;
    }
  }

  Future<void> revokeStaff(String storeId, String userId) async {
    state = state.copyWith(busy: true, clearNotice: true);
    try {
      await _backend.revokeStaff(storeId, userId);
      state = state.copyWith(
        busy: false,
        staff: {
          ...state.staff,
          storeId: [
            for (final s in state.staff[storeId] ?? const <StoreStaff>[])
              if (s.userId != userId) s,
          ],
        },
      );
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, notice: e.displayMessage);
    }
  }

  /// Applies an edit and puts the returned store straight back into the list.
  ///
  /// The server returns the updated row, so re-reading the whole list to learn
  /// something it just told us would be a round trip for nothing — and would
  /// lose the operator's scroll position on a list of twenty-six shops.
  Future<void> updateStore(String storeId, Map<String, dynamic> changes) async {
    final updated = await _backend.updateStore(storeId, changes);
    state = state.copyWith(
      stores: [
        for (final s in state.stores)
          if (s.id == storeId) updated else s,
      ],
    );
  }

  /// Onboards a shop and hands back the row that was created.
  ///
  /// The store itself rather than a bool, because onboarding does not end at
  /// the insert: a franchise menu is applied to the new shop straight after,
  /// and that needs its id. Reaching into the controller's state for it from
  /// the screen would be reading a protected member to answer a question the
  /// call already knows.
  Future<Store?> createStore(Map<String, dynamic> body) async {
    Store? created;
    final ok = await _write(() async {
      created = await _backend.adminCreateStore(body);
    });
    return ok ? created : null;
  }

  /// Approves or rejects a driver's application. The note is shown to the
  /// driver in Upskale Driver; most useful on a rejection.
  Future<bool> reviewDriver(
    String driverId, {
    required bool approve,
    String? note,
  }) async {
    state = state.copyWith(busy: true, clearNotice: true);
    try {
      final driver = await _backend.adminReviewDriver(
        driverId,
        approve: approve,
        note: note,
      );
      state = state.copyWith(
        busy: false,
        drivers: [
          for (final d in state.drivers)
            if (d.id == driver.id) driver else d,
        ],
        notice: approve
            ? '${driver.name} is approved. They can come on shift now.'
            : '${driver.name} was turned down.',
      );
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, notice: e.displayMessage);
      return false;
    }
  }

  Future<bool> updateDriver(String driverId, Map<String, dynamic> changes) =>
      _write(() => _backend.adminUpdateDriver(driverId, changes));

  Future<bool> _write(Future<void> Function() action) async {
    state = state.copyWith(busy: true, clearNotice: true);
    try {
      await action();
      state = state.copyWith(busy: false);
      await load();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(
        busy: false,
        notice: e.isValidation
            ? e.fields.entries.map((f) => '${f.key} ${f.value}').join(', ')
            : e.displayMessage,
      );
      return false;
    }
  }

  void dismissNotice() => state = state.copyWith(clearNotice: true);
}

final adminControllerProvider =
    StateNotifierProvider<AdminController, AdminState>(
      (ref) => AdminController(ref.watch(backendProvider)),
    );
