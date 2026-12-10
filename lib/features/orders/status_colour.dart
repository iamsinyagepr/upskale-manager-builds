import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../models/order.dart';
import '../../models/ride.dart';

/// One colour per status, from the three the palette has.
///
/// The reference app draws every status dot in `primary` — all five the same
/// green — which tells a glance nothing. These use the same three colours it
/// already owns rather than introducing a fourth: green for work in progress,
/// muted green for finished, red for the two failures, and a lighter green
/// for the one status that needs a human right now.
Color colourFor(OrderStatus status) => switch (status) {
  // New. The only status that is waiting on a person, so it is the only
  // one that gets full-strength brand green.
  OrderStatus.pending => AppColors.primary,
  OrderStatus.confirmed ||
  OrderStatus.preparing ||
  OrderStatus.ready ||
  OrderStatus.outForDelivery => AppColors.secondary,
  OrderStatus.delivered => const Color(0xFF2E4A3B),
  OrderStatus.cancelled || OrderStatus.failed => AppColors.error,
  // Not the shop's yet - the customer still has to pay - so it reads as
  // finished-looking rather than as work.
  OrderStatus.awaitingPayment => const Color(0xFF2E4A3B),
};

/// Text that stays legible on [colourFor].
Color onColourFor(OrderStatus status) => switch (status) {
  OrderStatus.pending => const Color(0xFF0B1F14),
  _ => const Color(0xFFFDFDFD),
};

/// [colourFor]'s ride twin — same three colours, same reasoning.
Color colourForRide(RideStatus status) => switch (status) {
  RideStatus.requested => AppColors.primary,
  RideStatus.accepted || RideStatus.inProgress => AppColors.secondary,
  RideStatus.completed => const Color(0xFF2E4A3B),
  RideStatus.cancelled => AppColors.error,
};
