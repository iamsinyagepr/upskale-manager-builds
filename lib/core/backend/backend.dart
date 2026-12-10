import '../../models/cart.dart';
import '../../models/catalogue.dart';
import '../../models/dispatch.dart';
import '../../models/driver.dart';
import '../../models/order.dart';
import '../../models/order_stats.dart';
import '../../models/pos_order.dart';
import '../../models/ride.dart';
import '../../models/route.dart';
import '../../models/roles.dart';
import '../../models/shift.dart';
import '../../models/stock.dart';
import '../../models/terminal.dart';
import 'page.dart';
import '../../models/brand.dart';

/// Everything Upskale Manager can ask of a merchant's backend.
///
/// **This is the seam.** No screen imports Dio, a base URL, or a status code —
/// they import this and [ApiException]. One implementation exists today
/// ([TipTapBackend]) and one stands in for it offline ([DemoBackend]); a second
/// merchant running something else entirely means a third implementation and no
/// changes above this line.
///
/// It is written as the app's needs rather than as a mirror of one API's
/// routes, which is the difference between a seam and a rename. Where TipTap's
/// shape leaks through — cursor pagination, the status vocabulary — it is
/// because the app genuinely depends on it, not because the adapter was
/// convenient.
abstract interface class Backend {
  /// Reachability, for the bootstrap gate. A backend that is merely waking up
  /// should show a retry rather than an empty dashboard.
  Future<bool> health();

  // --- Identity -----------------------------------------------------------

  /// **The app's first authenticated call.** One round trip that says who this
  /// credential is: an admin, staff at some stores, a driver, or none of them.
  ///
  /// The app renders what comes back and never offers a role picker — a client
  /// that lets someone choose "I am an admin" is choosing a UI, not a
  /// permission.
  Future<Roles> roles();

  /// Deletes the signed-in person's own account (`DELETE /me`). A driver may;
  /// staff and admins are refused with a 409 (`account_has_roles`), since
  /// the business removes those. Also a 409 (`account_in_progress`) while an
  /// order or ride of theirs is under way.
  Future<void> deleteAccount();

  // --- Catalogue: read ----------------------------------------------------

  Future<Store> store(String storeIdOrSlug);

  /// **The whole catalogue in one request** — categories with products nested,
  /// an `uncategorised` bucket, and every product's option groups resolved.
  ///
  /// Do not fan this out into per-category calls. It runs a fixed number of
  /// queries server-side however large the menu is, and it is also exactly the
  /// payload an offline till needs to cache.
  ///
  /// [includeUnlisted] keeps the items a shop sells at the counter but not in
  /// the customer app (`is_available_online = false`). **The manager always
  /// wants them** — a staff meal that cannot be rung up at the till it was made
  /// for is not off the menu, it is broken — so this defaults to true here and
  /// the customer app is the caller that passes false. The server grants it
  /// only to staff of that store and quietly returns the public menu to anyone
  /// else, so asking is never a way in.
  Future<Menu> menu(String storeIdOrSlug, {bool includeUnlisted});

  /// Resolves a follow-up group the menu payload stopped short of, past the
  /// server's nesting limit.
  Future<AddonGroup> addonGroup(String groupId);

  /// Every option group the store owns, whether or not it is attached to
  /// anything.
  ///
  /// Groups belong to the STORE, not to a product — "Choose your size" is
  /// written once and attached to nine burgers. Any editor that treats a group
  /// as part of a product will duplicate it nine times and then have nine
  /// places to fix a price.
  Future<List<AddonGroup>> storeAddonGroups(String storeId);

  Future<AddonGroup> createAddonGroup(
    String storeId,
    Map<String, dynamic> body,
  );
  Future<AddonGroup> updateAddonGroup(
    String groupId,
    Map<String, dynamic> changes,
  );
  Future<void> deleteAddonGroup(String groupId);

  Future<Addon> createAddon(String groupId, Map<String, dynamic> body);
  Future<Addon> updateAddon(String addonId, Map<String, dynamic> changes);
  Future<void> deleteAddon(String addonId);

  /// Sets which groups a product asks about, in order.
  ///
  /// Whole-list, because that is the shape the server takes: the order of the
  /// questions is part of the answer, and a per-group attach would need a
  /// separate reorder call to say it.
  Future<void> setProductAddonGroups(String productId, List<String> groupIds);

  // --- Catalogue: write ---------------------------------------------------

  /// Separate from [updateProduct] because marking something sold out is the
  /// action a kitchen takes twenty times a service, and it deserves one tap.
  Future<Product> setProductAvailability(String productId, bool isAvailable);

  /// PATCH semantics are three-state: **omit** a key to leave the column alone,
  /// send **null** to clear it, send a value to set it. Never send a whole
  /// object — it clobbers a concurrent edit. Unknown keys are refused 422.
  Future<Product> updateProduct(String productId, Map<String, dynamic> changes);

  Future<Product> createProduct(String storeId, Map<String, dynamic> body);
  Future<void> deleteProduct(String productId);

  Future<Category> createCategory(String storeId, Map<String, dynamic> body);
  Future<Category> updateCategory(
    String categoryId,
    Map<String, dynamic> changes,
  );
  Future<void> deleteCategory(String categoryId);

  /// Whole-list reorder, sent as the new order of ids.
  Future<void> reorderCategories(String storeId, List<String> categoryIds);

  Future<Store> updateStore(String storeId, Map<String, dynamic> changes);

  /// Open or close the shop. Its own route, like product availability, for the
  /// same reason.
  Future<Store> setStoreOpen(String storeId, bool isOpen);

  // --- Stock ---------------------------------------------------------------
  //
  // Staff only, reads included. What a shop buys, how fast it sells and when it
  // runs out is commercially sensitive in a way the menu is not.

  /// The store's ingredients, each with what uses it.
  Future<List<Ingredient>> ingredients(String storeId);

  Future<Ingredient> createIngredient(
    String storeId,
    Map<String, dynamic> body,
  );
  Future<Ingredient> updateIngredient(
    String ingredientId,
    Map<String, dynamic> changes,
  );
  Future<void> deleteIngredient(String ingredientId);

  /// Moves a count, and says why.
  ///
  /// Send **either** [delta] ("we received 20") **or** [counted] ("there are 14
  /// on the shelf"), never both. A stock-take is expressed as the count and
  /// turned into a movement of the difference server-side, so the history
  /// records what the count found rather than what somebody typed.
  ///
  /// [StockReason.sale] is not accepted — the server writes those when an order
  /// is cooked.
  Future<Ingredient> recordStock(
    String ingredientId, {
    Quantity? delta,
    Quantity? counted,
    StockReason reason = StockReason.adjustment,
    String? note,
  });

  Future<List<StockMovement>> stockMovements(String ingredientId);

  /// What one item consumes. Pass exactly one id.
  Future<List<RecipeItem>> recipe({String? productId, String? addonId});

  /// Links an ingredient to an item or a counter service, or changes how
  /// much it uses.
  ///
  /// One route for every direction: "what uses this ingredient" and "what
  /// does this item use" are the same row, so linking is keyed on none of
  /// productId/addonId/serviceKind — exactly one of the three is passed.
  Future<RecipeItem> linkRecipe({
    required String ingredientId,
    String? productId,
    String? addonId,
    String? serviceKind,
    String? serviceVariant,
    required Quantity quantity,
  });

  Future<void> unlinkRecipe(String recipeItemId);

  // --- A brand's own stock template -----------------------------------------
  //
  // The same shapes as a store's own ingredients above, scoped to a brand
  // instead: no stock, no movements, no recordStock/stockMovements — a brand
  // does not trade. See BrandIngredient. Applying the brand to a store copies
  // these into real, independently-counted ingredients there.

  Future<List<BrandIngredient>> brandIngredients(String brandId);

  Future<BrandIngredient> createBrandIngredient(
    String brandId,
    Map<String, dynamic> body,
  );
  Future<BrandIngredient> updateBrandIngredient(
    String brandId,
    String ingredientId,
    Map<String, dynamic> changes,
  );
  Future<void> deleteBrandIngredient(String brandId, String ingredientId);

  /// What one brand item consumes. Pass exactly one id.
  Future<List<BrandRecipeItem>> brandRecipe(
    String brandId, {
    String? productId,
    String? addonId,
  });

  /// Links a brand ingredient to a brand item, or changes how much it uses.
  Future<BrandRecipeItem> linkBrandRecipe(
    String brandId, {
    required String ingredientId,
    String? productId,
    String? addonId,
    required Quantity quantity,
  });

  Future<void> unlinkBrandRecipe(String brandId, String recipeItemId);

  // --- Orders -------------------------------------------------------------

  /// The store's queue. `activeOnly` drops everything delivered, cancelled or
  /// failed — the default kitchen view.
  ///
  /// Pagination is keyset: pass [cursor] back verbatim from the previous page
  /// and never construct one.
  Future<Page<Order>> storeOrders(
    String storeId, {
    OrderStatus? status,
    bool activeOnly,
    String? cursor,
    int limit,
  });

  /// Accepts a UUID **or** an order number. Line items come back only here,
  /// never on a list.
  Future<Order> order(String orderIdOrNumber);

  /// Moves an order. [reason] is recorded on `cancelled` and `failed`.
  ///
  /// Three failures worth telling apart: **409** the move is illegal from where
  /// the order is now, **422 `order_rejected`** whose message is written for a
  /// human and should be shown verbatim, **404** not yours.
  Future<Order> setOrderStatus(
    String orderId,
    OrderStatus status, {
    String? reason,
  });

  /// Force-moves an order to any status, bypassing the ordinary forward-only
  /// state machine — reversing a status set in error, or cancelling from a
  /// point [setOrderStatus] would refuse (e.g. out for delivery).
  ///
  /// **Approved by code, not self-service.** Any signed-in staff member may
  /// attempt this; it only takes effect once an [authorizationCode] - the
  /// access code of the shop's authorizer or owner - is verified server-side.
  /// A wrong code is a 403 `invalid_authorization_code` (never a 401: the
  /// device's own sign-in is fine), and a run of them a 429.
  Future<Order> forceOrderStatus(
    String orderId,
    OrderStatus status, {
    String? reason,
    required String authorizationCode,
  });

  /// Replaces an order's items wholesale — a one-time, admin-approved
  /// re-edit. **Not a diff:** every existing line is replaced by [lines].
  ///
  /// Refused once the order has left `pending` (409), and refused a second
  /// time on an order already edited once (409 `already_edited`) — see
  /// [forceOrderStatus] for the same authorization code.
  Future<Order> editOrderItems(
    String orderId,
    List<CartLine> lines, {
    required String authorizationCode,
  });

  /// **Every order for one store, on one connection.**
  ///
  /// Do not poll this. A kitchen display refreshing every five seconds across
  /// twenty-six stores is strictly worse than one stream each, and the server's
  /// broker was built for exactly this.
  ///
  /// The stream ends cleanly when the connection closes; callers reconnect.
  Stream<OrderStatusEvent> storeEvents(String storeId);

  /// One store's ingredient counts, as they move.
  ///
  /// Frames carry the count itself, so a stock screen can apply them without a
  /// round trip - the fan-out is one shop's ingredient to everybody watching
  /// that shop, several times a minute during service.
  Stream<StockLevelEvent> stockEvents(String storeId);

  /// A nudge whenever this store's menu changes underneath whoever is
  /// looking at it — a price edited from the web dashboard, a product marked
  /// sold out, a brand's menu applied wholesale.
  ///
  /// **Empty, not the menu.** [stockEvents] carries the count because
  /// re-reading on every sale would turn one sale into a query per watcher; a
  /// menu edit has no single shape worth putting on the wire the same way, so
  /// every frame here means only "refetch" and the caller re-reads [menu],
  /// where authorisation and the current truth both already live.
  ///
  /// The stream ends cleanly when the connection closes; callers reconnect,
  /// exactly as [storeEvents] and [stockEvents] already require.
  Stream<MenuChangedEvent> menuEvents(String storeId);

  /// One order's live feed: status transitions AND the driver's position.
  ///
  /// Separate from [storeEvents] because it is opened for the order on screen
  /// and closed when it leaves - a store-wide feed of every driver's position
  /// would be most of the traffic and none of the use.
  Stream<OrderEvent> orderEvents(String orderId);

  /// When the signed-in driver's offer list changes — orders and rides
  /// alike, over one connection. Frames are a nudge and a status; the
  /// offers themselves come from [driverOffers]/[driverRideOffers].
  ///
  /// Declared as the sealed [OrderEvent] rather than [DriverOfferEvent]
  /// alone so a single subscription can carry [RideOfferEvent] too — the
  /// backend's handleDriverEvents multiplexes both offer kinds onto the
  /// same `/drivers/me/events` connection, and a second subscription just
  /// to hear ride frames would open a second one for nothing.
  Stream<OrderEvent> driverEvents();

  // --- Dispatch -----------------------------------------------------------

  /// Push an order to drivers now.
  ///
  /// **Returns an empty list when nobody is on shift.** That is a fact about
  /// the moment, not an error — the server's sweeper keeps trying.
  Future<List<OrderAssignment>> offerOrder(String orderId);

  /// Who was asked, and what they said.
  Future<List<OrderAssignment>> orderAssignments(String orderId);

  /// Take an order back off its driver.
  Future<void> releaseOrder(String orderId);

  // --- POS ----------------------------------------------------------------

  /// Rings up a till sale. Idempotent on [PosOrderRequest.clientOrderId].
  Future<Order> createPosOrder(PosOrderRequest request);

  /// Records that money changed hands. Idempotent on
  /// [PaymentRequest.clientPaymentId].
  Future<Order> recordPayment(String orderId, PaymentRequest request);

  // --- Card machines ----------------------------------------------------------
  //
  // Staff only, reads included. **The API key is write-only** — the server
  // never returns it, and [PaymentTerminal.hasSecret] is all a client learns.
  // A key that can move money has no business on a device that gets left on a
  // counter.

  Future<List<PaymentTerminal>> terminals(String storeId);

  Future<PaymentTerminal> createTerminal(
    String storeId,
    Map<String, dynamic> body,
  );

  /// PATCH semantics. `api_secret` is three-state: omit to leave what is
  /// stored, send `""` to clear it, send a value to replace it.
  Future<PaymentTerminal> updateTerminal(
    String terminalId,
    Map<String, dynamic> changes,
  );

  Future<void> deleteTerminal(String terminalId);

  // --- Delivery presets --------------------------------------------------
  //
  // A store's named-place delivery fees — the "preset" pricing mode
  // (Store.deliveryMode), for a shop that would rather say "Sandton is R35"
  // than trust a distance formula. No calculation: the fee is what is
  // written here.

  Future<List<StoreDeliveryPreset>> deliveryPresets(String storeId);

  Future<StoreDeliveryPreset> createDeliveryPreset(
    String storeId,
    Map<String, dynamic> body,
  );

  Future<StoreDeliveryPreset> updateDeliveryPreset(
    String presetId,
    Map<String, dynamic> changes,
  );

  Future<void> deleteDeliveryPreset(String presetId);

  // --- Custom charges ------------------------------------------------------
  //
  // A store's own named, flat charges — not limited to the four built-in
  // service charges. Same shape as delivery presets: no calculation, the
  // amount is what is written here.

  Future<List<CustomCharge>> customCharges(String storeId);

  Future<CustomCharge> createCustomCharge(
    String storeId,
    Map<String, dynamic> body,
  );

  Future<CustomCharge> updateCustomCharge(
    String chargeId,
    Map<String, dynamic> changes,
  );

  Future<void> deleteCustomCharge(String chargeId);

  // --- This device ----------------------------------------------------------

  /// Subscribes this device to push, for whoever is signed in.
  ///
  /// Idempotent: the app registers on every launch and FCM hands back the same
  /// token until it rotates, so the server upserts.
  Future<void> registerDeviceToken(String token, String platform);

  /// Unsubscribes it, on sign-out.
  ///
  /// Without this a shared till keeps ringing for the previous account's shop:
  /// registering moves a token between users, but an app somebody signed out of
  /// may never register again.
  Future<void> deleteDeviceToken(String token);

  /// Reports where the driver is.
  ///
  /// Only meaningful for a driver, and only worth sending while they are
  /// carrying something — see `DriverLocationReporter`.
  Future<void> reportDriverLocation(double latitude, double longitude);

  // --- Driver -------------------------------------------------------------

  /// The caller's own driver record — an applicant's included, which is
  /// where they read whether they have been approved.
  Future<Driver> driverMe();

  /// Applies to drive for this business, as the signed-in account.
  ///
  /// The answer is a pending driver record that an administrator approves or
  /// rejects in the console; nothing else opens until they do. Applying again
  /// while pending, or after a rejection, replaces the details and asks again.
  /// **409 `already_a_driver`** means this account is already approved.
  Future<Driver> applyAsDriver(DriverApplication application);

  /// Offers waiting for an answer, each with enough of its order to decide on.
  Future<List<OrderAssignment>> driverOffers();

  Future<Page<Order>> driverOrders({String? cursor, int limit});

  /// **Only `offline` and `available` are the driver's to set.** `busy` follows
  /// from accepting an order and `suspended` is an operator's decision.
  Future<Driver> setOwnDriverStatus(DriverStatus status);

  /// Takes an offer. A **409 `already_assigned`** here means another driver got
  /// there first — an ordinary outcome, and the UI should say so plainly rather
  /// than present it as a failure.
  Future<OrderAssignment> acceptOffer(String assignmentId);

  Future<OrderAssignment> declineOffer(String assignmentId);

  // --- Driver: rides --------------------------------------------------------
  //
  // A separate pipeline from orders on the backend — its own offer queue, its
  // own dispatcher — and mirrored here as separate methods for the same
  // reason rather than folded into the order ones above.

  /// The ride the driver is carrying right now, or null. Unlike
  /// [driverOrders] there is no bulk ride history endpoint yet, so this asks
  /// the one question the driver screen actually needs directly.
  Future<Ride?> driverCurrentRide();

  /// Ride offers waiting for an answer, each with enough of its ride to
  /// decide on.
  Future<List<RideAssignment>> driverRideOffers();

  /// Takes a ride offer. A **409 `already_assigned`** here means another
  /// driver got there first, the same ordinary outcome [acceptOffer] can
  /// produce.
  Future<RideAssignment> acceptRideOffer(String assignmentId);

  Future<RideAssignment> declineRideOffer(String assignmentId);

  /// Advances a ride the driver is carrying — picked up, then completed.
  /// Mirrors [setOrderStatus], one legal move at a time; see
  /// [RideStatus.nextForDriver].
  Future<Ride> setRideStatus(String rideId, RideStatus status);

  /// A road-following route with turn-by-turn steps, for the driver's own
  /// map. Returns [DriveRoute.empty] (never throws for "no route") when the
  /// backend's Directions proxy is not configured or Google has nothing —
  /// the map draws its own straight line between the two points in that
  /// case, rather than showing nothing at all.
  Future<DriveRoute> route({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
  });

  // --- Admin --------------------------------------------------------------

  /// Every store, including inactive and soft-deleted ones the public list
  /// hides.
  Future<Page<Store>> adminStores({String? query, String? cursor, int limit});

  /// Every shop this deployment serves, without a credential, coordinates or
  /// none.
  ///
  /// **The one call a device makes before anybody has signed in.** A counter
  /// till has to know which shop it sits in before it can accept an access
  /// code - the route that opens a shift is per store - and there is no
  /// account yet to look that up from.
  ///
  /// **Not `GET /stores`.** That one is the customer catalogue, and hides any
  /// shop with no pin because showing it to a customer would sell an order
  /// nothing downstream can place. A till is not a customer: the shop that
  /// has not been geocoded yet is exactly the one that still needs a till, so
  /// this reads `GET /manager/stores` instead, which carries every shop
  /// regardless. See [reportStoreLocation], which is how a till gives one its
  /// first pin.
  Future<Page<Store>> setupStores({String? query, int limit});

  /// Pins a store to wherever a till physically is right now.
  ///
  /// **The only way a shop gets found.** `GET /stores` — the customer
  /// catalogue — hides any store with no coordinates, so a shop stays
  /// invisible to every customer app until something sets this. A till is
  /// standing in the shop by construction, which makes its own GPS fix a
  /// better answer than an owner dragging a pin on a map from wherever they
  /// happen to be — see StoreLocationPicker for that other route to the same
  /// field, meant for exactly the opposite situation.
  Future<void> reportStoreLocation(
    String storeId,
    double latitude,
    double longitude,
  );

  /// Signs a device in with an access code, without opening a shift.
  ///
  /// What a kitchen screen uses. The till's own route opens a shift as well,
  /// which a kitchen must not do - see StaffSession.
  Future<StaffSession> staffSession(
    String storeId, {
    required String accessCode,
  });

  /// Tells the server this kitchen screen is open and staffed, right now.
  ///
  /// Called every 20s while KitchenScreen is mounted with a kitchen
  /// assigned; [kitchenPresence] is how the checkout sheet later asks
  /// whether "Send to kitchen" means anything. Device pairing itself lives
  /// behind an owner-account-only endpoint this app never holds a session
  /// for, and a staff-session sign-in persists nothing anywhere else could
  /// later ask about - this heartbeat is what fills that gap.
  Future<void> kitchenHeartbeat(String storeId);

  /// Whether a kitchen heartbeat has arrived recently enough to mean
  /// somebody is actually there to receive an order — see
  /// [kitchenHeartbeat].
  Future<bool> kitchenPresence(String storeId);

  Future<Store> adminCreateStore(Map<String, dynamic> body);

  // --- Brands -------------------------------------------------------------
  //
  // One menu, sold from many locations. Cross-store by definition, so every
  // call here is admin-only - "are you staff of THIS shop" is the wrong
  // question about a menu several shops share.

  Future<List<Brand>> brands();

  Future<Brand> createBrand({
    required String name,
    String? description,
    String? currency,
  });

  /// Builds a brand's menu from a shop that already has one.
  ///
  /// How a brand gets made in practice: nobody types a menu into an empty
  /// brand, they have a location trading already and a second branch is what
  /// raises the question. The source store is NOT linked by this - apply it
  /// afterwards like any other location, so it gets the same origin links.
  Future<CopyReport> importBrandMenu(String brandId, String storeId);

  /// Links a location to a brand and copies the menu in.
  ///
  /// Safe to run again: it inserts what is missing and leaves the rest alone,
  /// which is how a location picks up items added to the brand since it opened.
  /// **Never touches a price the location has changed.**
  Future<CopyReport> applyBrand(String brandId, String storeId);

  /// A brand's whole menu, for the editor.
  Future<BrandMenu> brandMenu(String brandId);

  /// Editing a brand's own menu.
  ///
  /// **None of these reach a location.** A brand row and the rows copied from
  /// it are separate records, so renaming an item here does not rename it in
  /// twelve shops - getting a change out is applyBrand, run again.
  Future<void> createBrandCategory(String brandId, String name);
  Future<void> renameBrandCategory(
    String brandId,
    String categoryId,
    String name,
  );
  Future<void> deleteBrandCategory(String brandId, String categoryId);

  Future<void> createBrandProduct(
    String brandId, {
    required String name,
    required int priceCents,
    String? categoryId,
  });

  /// A partial update, in the same shape the store-side one takes.
  ///
  /// A field map rather than named parameters: the menu editor sends whatever
  /// the form changed, and a fixed set of names could only ever carry the three
  /// somebody thought of first.
  Future<void> updateBrandProduct(
    String brandId,
    String productId,
    Map<String, dynamic> changes,
  );
  Future<void> deleteBrandProduct(String brandId, String productId);

  Future<void> updateBrandCategory(
    String brandId,
    String categoryId,
    Map<String, dynamic> changes,
  );

  /// A brand's option groups, in the shape the menu editor already reads.
  ///
  /// Returned as store-side [AddonGroup]s rather than a brand-specific type:
  /// the editor is one screen serving both owners, and a parallel model would
  /// have meant a parallel screen.
  Future<List<AddonGroup>> brandAddonGroups(String brandId);
  Future<AddonGroup> brandAddonGroup(String brandId, String groupId);
  Future<AddonGroup> createBrandAddonGroup(
    String brandId,
    Map<String, dynamic> body,
  );
  Future<AddonGroup> updateBrandAddonGroup(
    String brandId,
    String groupId,
    Map<String, dynamic> changes,
  );
  Future<void> deleteBrandAddonGroup(String brandId, String groupId);

  Future<Addon> createBrandAddon(
    String brandId,
    String groupId,
    Map<String, dynamic> body,
  );
  Future<Addon> updateBrandAddon(
    String brandId,
    String addonId,
    Map<String, dynamic> changes,
  );
  Future<void> deleteBrandAddon(String brandId, String addonId);

  Future<void> setBrandProductAddonGroups(
    String brandId,
    String productId,
    List<String> groupIds,
  );

  Future<List<StoreStaff>> storeStaff(String storeId);

  /// Everybody who staffs any store, with every posting they hold.
  Future<List<StaffPerson>> allStaff();

  /// Grants a store membership, creating the account when it does not exist.
  ///
  /// Named by email rather than by user id: an id is not something an operator
  /// can know or type, and the address is the only handle anybody has on a
  /// colleague who has not signed in.
  ///
  /// [password] creates the account outright when nobody has that address yet,
  /// which is how somebody hired this morning is working this morning. Omit it
  /// to grant to an existing account — an address that already belongs to
  /// somebody always wins, so this can never reset a password in use.
  Future<StoreStaff> grantStaff(
    String storeId, {
    required String email,
    required String role,
    String? password,
    String? name,
  });

  Future<void> revokeStaff(String storeId, String userId);

  /// Who is on this till right now, or null when it is unattended.
  ///
  /// **Unauthenticated on the wire**, because the device sits at a counter
  /// whose last cashier has gone home and there is no session left to ask
  /// with. It answers with a name and a time and nothing else.
  Future<CurrentShift?> currentShift(String storeId);

  /// Takes over the till with an access code, returning the shift and a
  /// session that makes this device that cashier.
  ///
  /// [clientOpenId] makes this idempotent, the same idea as a queued order's
  /// client id — see MutationKind.shiftOpen. Null for an open made live,
  /// which never needs to retry.
  Future<OpenedShift> openShift(
    String storeId, {
    required String accessCode,
    required int openingFloatCents,
    String? clientOpenId,
  });

  /// What a shift has taken so far, before anybody counts the drawer.
  Future<ShiftSummary> shiftSummary(String shiftId);

  /// Cashes out: records the count, closes the shift, returns the variance.
  ///
  /// [clientCloseId] is [openShift]'s [clientOpenId] for the other end of a
  /// shift — see MutationKind.shiftClose.
  ///
  /// [authToken] overrides whatever session this device currently holds —
  /// a queued close authorises as whoever's shift it is, captured at the
  /// moment it was queued, since that cashier's own session may already be
  /// gone (or replaced by the next cashier's) by the time this actually
  /// reaches the server.
  Future<ShiftSummary> closeShift(
    String shiftId, {
    required int countedCashCents,
    String? notes,
    String? clientCloseId,
    String? authToken,
  });

  /// The history — who worked, when, and what they took. The analytics half:
  /// a day's total cannot say which of two cashiers was on when takings fell.
  Future<List<Shift>> shifts(String storeId, {String? userId});

  /// Ends a till nobody cashed up, without a count. A superuser's
  /// (`POST /admin/shifts/{id}/close`): the shift closes with no counted
  /// cash, and the server writes who closed it and [notes] (why) onto it.
  /// 409 `shift_closed` if somebody cashed up first.
  Future<Shift> forceCloseShift(String shiftId, {required String notes});

  /// Gives one staff member a till code, or clears it with an empty string.
  Future<void> setAccessCode(String storeId, String userId, String code);

  /// How many drivers this store could reach right now.
  ///
  /// Counts only. Listing the fleet is an admin route because a driver row
  /// carries a name and a phone number, and the shop's question — "can we
  /// still promise a delivery?" — is answered by a number.
  Future<DispatchAvailability> dispatchAvailability(String storeId);

  /// One driver count across every shop the caller works with, centred on them.
  ///
  /// **Not the per-store counts added up.** A driver within reach of two of a
  /// coordinator's shops is one driver, and summing would report them twice -
  /// so the server measures once from the middle of those shops instead. The
  /// centre is computed there, from the caller's own memberships, which is why
  /// this takes no arguments.
  Future<DispatchAvailability> myDispatchAvailability();

  /// Cross-store feed, filterable.
  ///
  /// Takes the same [OrderQuery] as [adminOrderStats] on purpose: an operator
  /// looking at a number wants the orders behind it, and two filter shapes that
  /// can drift apart make that impossible to guarantee.
  Future<Page<Order>> adminOrders({
    OrderQuery query,
    String? cursor,
    int limit,
  });

  /// The dashboard's one request: totals and breakdowns over everything the
  /// filter selects, not over the page that happens to be loaded.
  Future<OrderStats> adminOrderStats(OrderQuery query);

  Future<Page<Driver>> adminDrivers({String? cursor, int limit});
  Future<Driver> adminCreateDriver(Map<String, dynamic> body);

  /// Approves or rejects an application made from Upskale Driver. **409
  /// `already_approved`** for a driver past review: suspend them instead.
  Future<Driver> adminReviewDriver(
    String driverId, {
    required bool approve,
    String? note,
  });
  Future<Driver> adminUpdateDriver(
    String driverId,
    Map<String, dynamic> changes,
  );

  /// Gives a driver who has no account a way into the app.
  ///
  /// A driver onboarded without credentials can be seen, edited and suspended,
  /// and can never go online — only the driver themselves may set `available`,
  /// so they sit offline forever and dispatch never sees them. This is the
  /// repair, and it is the only way to make such a record usable.
  Future<Driver> createDriverLogin(
    String driverId, {
    required String email,
    required String password,
  });

  /// Changes the email and/or password of a driver who already has an
  /// account — [createDriverLogin] refuses that driver outright, since
  /// minting a second account is a different act. Superuser only, like
  /// giving a driver their first login.
  Future<Driver> updateDriverCredentials(
    String driverId, {
    String? email,
    String? password,
  });

  /// The unfiltered firehose, for an admin watching every store at once.
  Stream<OrderStatusEvent> adminEvents();
}

/// Builds the item list for a [PosOrderRequest] from a till basket.
///
/// Here rather than on [TillBasket] so the model stays free of wire concerns,
/// and so there is one place to look when the create payload changes.
List<Map<String, dynamic>> orderItemsFrom(Iterable<CartLine> lines) => [
  for (final l in lines) l.toOrderItemJson(),
];
