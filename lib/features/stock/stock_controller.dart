import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/backend/backend.dart';
import '../../core/providers.dart';
import '../../models/stock.dart';

/// What the store keeps, and what each thing on the menu eats of it.
class StockState {
  const StockState({
    this.ingredients = const [],
    this.loading = true,
    this.error,
    this.busyId,
    this.notice,
    this.search = '',
  });

  final List<Ingredient> ingredients;
  final bool loading;
  final Object? error;

  /// Which row has a write in flight, so a second tap cannot race the first.
  final String? busyId;

  final String? notice;

  /// What the search box holds.
  final String search;

  /// Whether an ingredient survives the search box.
  ///
  /// Applied inside both lists rather than over the top of them, so a search
  /// keeps the out-first ordering that makes this screen worth reading - a
  /// flat filtered list would bury the one thing that has run out.
  ///
  /// `contains`, not a prefix: somebody typing "slaw" for "Coleslaw" wants the
  /// same row as somebody typing "cole".
  bool matches(Ingredient i) {
    final needle = search.trim().toLowerCase();
    if (needle.isEmpty) return true;
    return i.name.toLowerCase().contains(needle);
  }

  /// The ones worth walking to the back to check.
  ///
  /// Out first, then low. This is the order the screen shows them in, because
  /// a stock list sorted alphabetically buries the only rows that need action
  /// among the forty that do not.
  List<Ingredient> get needsAttention => [
    for (final i in ingredients)
      if (i.isTracked && i.isOut && matches(i)) i,
    for (final i in ingredients)
      if (i.isTracked && !i.isOut && i.isLow && matches(i)) i,
  ];

  List<Ingredient> get healthy => [
    for (final i in ingredients)
      if ((!i.isTracked || (!i.isOut && !i.isLow)) && matches(i)) i,
  ];

  /// Whether the search found nothing, as opposed to the shop having nothing.
  /// Two different empty screens that must not read the same.
  bool get searchFoundNothing =>
      search.trim().isNotEmpty &&
      needsAttention.isEmpty &&
      healthy.isEmpty &&
      ingredients.isNotEmpty;

  StockState copyWith({
    List<Ingredient>? ingredients,
    bool? loading,
    Object? error,
    bool clearError = false,
    String? busyId,
    bool clearBusy = false,
    String? notice,
    bool clearNotice = false,
    String? search,
  }) => StockState(
    ingredients: ingredients ?? this.ingredients,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
    busyId: clearBusy ? null : (busyId ?? this.busyId),
    notice: clearNotice ? null : (notice ?? this.notice),
    search: search ?? this.search,
  );
}

class StockController extends StateNotifier<StockState> {
  StockController(this._backend, this._storeId) : super(const StockState()) {
    load();
    _listen();
  }

  final Backend _backend;
  final String _storeId;
  StreamSubscription<StockLevelEvent>? _feed;
  Timer? _reconnect;
  int _attempt = 0;

  @override
  void dispose() {
    _reconnect?.cancel();
    _feed?.cancel();
    super.dispose();
  }

  /// Keeps the counts on screen equal to the counts in the database.
  ///
  /// **A stock screen was right when it loaded and drifted from then on**, and
  /// during a service that is the wrong direction to be wrong in: the number is
  /// most stale exactly when it is moving fastest. Every sale deducts, and
  /// until now nothing told anybody.
  ///
  /// Frames carry the new count, so this applies them rather than re-reading -
  /// see the note on the endpoint. An ingredient the list has never seen is
  /// ignored rather than half-built from a frame: the frame has no recipe
  /// links or low-stock threshold, and a row that renders as "no threshold"
  /// because it arrived over the wire would be a lie. The next load has it.
  void _listen() {
    _feed?.cancel();
    _feed = _backend
        .stockEvents(_storeId)
        .listen(
          _apply,
          onError: (Object _) => _scheduleReconnect(),
          onDone: _scheduleReconnect,
          cancelOnError: true,
        );
  }

  void _apply(StockLevelEvent event) {
    _attempt = 0;
    final index = state.ingredients.indexWhere(
      (i) => i.id == event.ingredientId,
    );
    if (index < 0) return;

    final current = state.ingredients[index];
    state = state.copyWith(
      ingredients: [
        for (final i in state.ingredients)
          if (i.id == event.ingredientId)
            Ingredient(
              id: current.id,
              storeId: current.storeId,
              name: event.name,
              unit: event.unit,
              stock: event.stock,
              lowStockThreshold: current.lowStockThreshold,
              isTracked: event.isTracked,
              // The frame does not carry them, and a sale cannot change them.
              usedBy: current.usedBy,
            )
          else
            i,
      ],
    );
  }

  /// Backs off up to 30 seconds, the same ladder the order feeds climb.
  void _scheduleReconnect() {
    if (!mounted) return;
    _attempt = (_attempt + 1).clamp(1, 6);
    final delay = Duration(seconds: [1, 2, 4, 8, 16, 30][_attempt - 1]);
    _reconnect?.cancel();
    _reconnect = Timer(delay, () {
      if (!mounted) return;
      _listen();
      // Whatever moved while nothing was listening is missing from the screen,
      // and the frames that would have said so are gone.
      load();
    });
  }

  void setSearch(String value) => state = state.copyWith(search: value);

  Future<void> load() async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final items = await _backend.ingredients(_storeId);
      state = state.copyWith(ingredients: items, loading: false);
    } catch (error) {
      state = state.copyWith(loading: false, error: error);
    }
  }

  Future<bool> create(Map<String, dynamic> body) =>
      _write(() => _backend.createIngredient(_storeId, body));

  Future<bool> update(String id, Map<String, dynamic> changes) =>
      _write(() => _backend.updateIngredient(id, changes), id: id);

  Future<bool> remove(String id) =>
      _write(() => _backend.deleteIngredient(id), id: id);

  /// Records a delivery, a breakage, or a stock-take.
  ///
  /// The result is put straight back into the list rather than triggering a
  /// reload: the server returns the updated ingredient, and re-reading the
  /// whole store to learn something it just told us is a round trip for
  /// nothing.
  ///
  /// **Except for the recipe links, which it does not return** - see
  /// [Ingredient.keeping]. Swapping the reply in whole emptied them, so
  /// counting an ingredient looked like unlinking it from every item that uses
  /// it. The count is the only thing this call changes; the rest is carried
  /// over from what was already on screen.
  Future<bool> record(
    String id, {
    Quantity? delta,
    Quantity? counted,
    StockReason reason = StockReason.adjustment,
    String? note,
  }) async {
    state = state.copyWith(busyId: id, clearNotice: true);
    try {
      final updated = await _backend.recordStock(
        id,
        delta: delta,
        counted: counted,
        reason: reason,
        note: note,
      );
      state = state.copyWith(
        clearBusy: true,
        ingredients: [
          for (final i in state.ingredients)
            if (i.id == id) updated.keeping(i.usedBy) else i,
        ],
      );
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(clearBusy: true, notice: _message(e));
      return false;
    }
  }

  Future<List<StockMovement>> movements(String id) =>
      _backend.stockMovements(id);

  /// Links an ingredient to a menu item or a counter service, or changes
  /// how much it uses.
  Future<bool> link({
    required String ingredientId,
    String? productId,
    String? addonId,
    String? serviceKind,
    String? serviceVariant,
    required Quantity quantity,
  }) => _write(
    () => _backend.linkRecipe(
      ingredientId: ingredientId,
      productId: productId,
      addonId: addonId,
      serviceKind: serviceKind,
      serviceVariant: serviceVariant,
      quantity: quantity,
    ),
    id: ingredientId,
  );

  Future<bool> unlink(String recipeItemId) =>
      _write(() => _backend.unlinkRecipe(recipeItemId));

  Future<bool> _write(Future<void> Function() action, {String? id}) async {
    state = state.copyWith(busyId: id, clearNotice: true);
    try {
      await action();
      state = state.copyWith(clearBusy: true);
      await load();
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(clearBusy: true, notice: _message(e));
      return false;
    }
  }

  String _message(ApiException e) => e.isValidation
      ? e.fields.entries.map((f) => '${f.key} ${f.value}').join(', ')
      : e.displayMessage;

  void dismissNotice() => state = state.copyWith(clearNotice: true);
}

final stockControllerProvider =
    StateNotifierProvider.family<StockController, StockState, String>(
      (ref, storeId) => StockController(ref.watch(backendProvider), storeId),
    );

/// One item's recipe — what it consumes.
///
/// A family on the product id rather than state on the stock controller: the
/// screen that asks is the item editor, which knows one id and does not want
/// the store's whole inventory to answer.
final productRecipeProvider = FutureProvider.family<List<RecipeItem>, String>((
  ref,
  productId,
) {
  return ref.watch(backendProvider).recipe(productId: productId);
});
