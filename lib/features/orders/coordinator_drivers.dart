import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/dispatch.dart';

/// How many drivers can reach the shops this coordinator watches.
///
/// **One number, not one per shop.** A coordinator on a phone has no room for
/// five badges, and five badges would be the wrong answer anyway: a driver
/// within reach of two of those shops is one driver, and adding the per-store
/// counts together would report them twice. The server measures once from the
/// middle of the shops in question - see /me/dispatch-availability.
///
/// Refreshed on a timer rather than streamed. Driver availability is not an
/// event this backend raises, and a coordinator deciding whether to chase a
/// pickup wants it roughly right rather than instantly right.
final coordinatorDriversProvider =
    StateNotifierProvider<CoordinatorDrivers, AsyncValue<DispatchAvailability>>(
      (ref) => CoordinatorDrivers(ref),
    );

class CoordinatorDrivers
    extends StateNotifier<AsyncValue<DispatchAvailability>> {
  CoordinatorDrivers(this._ref) : super(const AsyncValue.loading()) {
    load();
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => load());
  }

  final Ref _ref;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final answer = await _ref.read(backendProvider).myDispatchAvailability();
      if (mounted) state = AsyncValue.data(answer);
    } catch (error, stack) {
      // Only the FIRST failure becomes an error state. Once a count is on
      // screen a failed refresh should leave it there: a badge that blinks out
      // every time the wifi hiccups reads as "the drivers went away".
      if (mounted && !state.hasValue) state = AsyncValue.error(error, stack);
    }
  }
}

/// The badge itself.
///
/// Same grammar as the shop-side count on the orders header: amber when there
/// is nobody free, brand colour when there is. Amber rather than red, because
/// nobody on shift is a fact to decide about rather than a fault - and an alarm
/// that fires on a normal Tuesday is an alarm nobody reads by Friday.
class CoordinatorDriverCount extends ConsumerWidget {
  const CoordinatorDriverCount({super.key});

  static const _amber = Color(0xFFFFB300);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final drivers = ref.watch(coordinatorDriversProvider).valueOrNull;

    // Nothing while it is unknown. "No drivers" is a claim, and this must not
    // make it on the strength of a request that has not come back yet.
    if (drivers == null) return const SizedBox.shrink();

    final (colour, label) = switch (drivers) {
      _ when drivers.isEmpty => (_amber, 'No drivers'),
      _ when drivers.available == 0 => (_amber, 'All ${drivers.busy} busy'),
      _ => (AppColors.primary, '${drivers.available} free'),
    };

    final wanted = drivers.available == 0;

    return Tooltip(
      message: drivers.located
          ? 'Drivers within ${drivers.radiusKm.round()}km of the middle of '
                'your ${drivers.stores} '
                '${drivers.stores == 1 ? 'shop' : 'shops'} · '
                '${drivers.available} free, ${drivers.busy} on a job'
          : 'Your shops have no map location, so this is every driver: '
                '${drivers.available} free, ${drivers.busy} on a job',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: wanted ? colour : palette.card,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: wanted ? colour : palette.divider),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.delivery_dining,
              size: 16,
              color: wanted ? Colors.black : colour,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: AppText.micro.copyWith(
                color: wanted ? Colors.black : palette.text2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
