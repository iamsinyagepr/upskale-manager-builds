/// How many drivers a shop could reach right now.
///
/// Counts and nothing else, on purpose. The fleet list is an administrator's —
/// a driver row carries a name and a phone number — but a shop deciding
/// whether to keep taking deliveries needs to know somebody can carry them.
/// This is the part of that answer a cashier is entitled to.
class DispatchAvailability {
  const DispatchAvailability({
    required this.available,
    required this.busy,
    required this.radiusKm,
    required this.located,
    this.stores = 0,
  });

  /// Drivers free and within reach of this shop.
  final int available;

  /// Drivers in range already carrying something. Worth showing beside
  /// [available]: "none free, four busy" and "none at all" mean very different
  /// things to somebody deciding whether to wait or to stop taking deliveries.
  final int busy;

  /// What "in reach" meant, so the number can be read rather than guessed at.
  final double radiusKm;

  /// False when the shop has no coordinates, in which case the counts are the
  /// whole fleet rather than the neighbourhood — the same fallback dispatch
  /// makes, surfaced so the app can say so instead of implying a distance it
  /// did not measure.
  final bool located;

  /// How many shops formed the centre this was measured from.
  ///
  /// Zero on the per-store answer, where the question was about one shop and
  /// the count would mean nothing. On the coordinator's answer it is what makes
  /// the number readable: "4 free near your 5 shops" says something "4 free"
  /// does not, and a coordinator whose shops are scattered can tell that the
  /// centre is an average rather than anywhere in particular.
  final int stores;

  /// Nobody at all, free or busy. The state worth warning about.
  bool get isEmpty => available == 0 && busy == 0;

  static const none = DispatchAvailability(
    available: 0,
    busy: 0,
    radiusKm: 0,
    located: false,
  );

  factory DispatchAvailability.fromJson(Map<String, dynamic> j) =>
      DispatchAvailability(
        available: (j['available'] as num?)?.toInt() ?? 0,
        busy: (j['busy'] as num?)?.toInt() ?? 0,
        radiusKm: (j['radius_km'] as num?)?.toDouble() ?? 0,
        located: j['located'] as bool? ?? false,
        stores: (j['stores'] as num?)?.toInt() ?? 0,
      );
}
