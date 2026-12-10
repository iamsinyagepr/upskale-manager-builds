import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/driver.dart';
import '../../models/order.dart';
import '../../models/ride.dart';
import '../../widgets/app_button.dart';
import '../../widgets/avatar.dart';
import '../../widgets/page_body.dart';
import '../../widgets/states.dart';
import '../orders/status_colour.dart';
import 'driver_map.dart';
import 'driver_route_controller.dart';
import 'jobs_controller.dart';
import 'navigation.dart';
import '../../widgets/live_pill.dart';

/// A driver's own screen — `Delivery.tsx`, which the reference left as a
/// placeholder.
///
/// A map, always on, with everything else floating over it: **am I on**,
/// **what am I being offered**, and **what am I carrying**. The map used to
/// only appear once a driver tapped "Navigate"; now it's the screen, because
/// a driver mid-shift should never be more than a glance from knowing where
/// they're going — see [DriverMap]. Everything else a dispatch app usually
/// grows — earnings, heat maps, ratings — is somebody else's screen.
///
/// The routes behind this (`/drivers/me/*`, `/assignments/*`) have existed on
/// the backend since before there was any client for them, and this is the
/// first thing to exercise them end to end.
class JobsScreen extends ConsumerWidget {
  const JobsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(jobsControllerProvider);
    final controller = ref.read(jobsControllerProvider.notifier);

    if (state.loading && state.me == null) return const Loading();
    if (state.error != null && state.me == null) {
      return ErrorState(error: state.error!, onRetry: controller.load);
    }

    final me = state.me;
    if (me == null) {
      return const EmptyState(
        title: 'Not a driver',
        detail: 'This account has no driver record.',
      );
    }

    // **SizedBox.expand, not just Stack.** Every child below is a Positioned
    // (including DriverMap's own Positioned.fill) — there is no plain child
    // left for RenderStack to size itself from, and a Stack with only
    // positioned children collapses to its constraints' smallest size, which
    // on a loose height constraint is zero. That is a real, previously-hit
    // bug here: the whole screen painted nothing because the Stack itself
    // was laid out at height 0. Forcing the box to fill its parent sidesteps
    // it regardless of what the children below turn out to be.
    return SizedBox.expand(
      child: Stack(
        children: [
          const Positioned.fill(child: DriverMap()),

          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: PageBody(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Column(
                children: [
                  if (state.notice != null) ...[
                    _Notice(
                      message: state.notice!,
                      onDismiss: controller.dismissNotice,
                    ),
                    const SizedBox(height: 10),
                  ],
                  const _InstructionBanner(),
                ],
              ),
            ),
          ),

          _BottomPanel(state: state, me: me, controller: controller),

          // Both halves apply here. A driver staring at an empty map has two
          // very different questions - "is anybody sending me work" and "is
          // this thing still connected" - and the dot answers the second so
          // the silence can be trusted as an answer to the first.
          LivePill(live: state.live),
        ],
      ),
    );
  }
}

/// The driver card, an offer, or the job in hand — one slot, floating over
/// the map near the bottom, flipping between whichever of those applies
/// rather than cutting or fading between them. They are faces of the same
/// slot, not unrelated screens: idle shows who is signed in and whether
/// they're on the road, and that steps aside the moment there's an offer or
/// a job to show instead.
class _BottomPanel extends StatelessWidget {
  const _BottomPanel({
    required this.state,
    required this.me,
    required this.controller,
  });

  final JobsState state;
  final Driver me;
  final JobsController controller;

  @override
  Widget build(BuildContext context) {
    final current = state.current;
    final currentRide = state.currentRide;
    final jobOffers = state.jobOffers;

    final String kind;
    final Widget content;
    if (current != null) {
      kind = 'order';
      content = _CurrentJob(
        order: current,
        busy: state.busyId == current.id,
        onAdvance: (status) => controller.advance(current, status),
      );
    } else if (currentRide != null) {
      kind = 'ride';
      content = _CurrentRide(
        ride: currentRide,
        busy: state.busyId == currentRide.id,
        onAdvance: (status) => controller.advanceRide(currentRide, status),
      );
    } else if (jobOffers.isNotEmpty) {
      kind = 'offers';
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final job in jobOffers)
            switch (job) {
              OrderJobOffer(:final assignment) => _OfferCard(
                offer: assignment,
                busy: state.busyId == assignment.id,
                onAccept: () => controller.accept(assignment),
                onDecline: () => controller.decline(assignment),
                onExpired: () => controller.expireOffer(assignment.id),
              ),
              RideJobOffer(:final assignment) => _RideOfferCard(
                offer: assignment,
                busy: state.busyId == assignment.id,
                onAccept: () => controller.acceptRide(assignment),
                onDecline: () => controller.declineRide(assignment),
                onExpired: () => controller.expireRideOffer(assignment.id),
              ),
            },
        ],
      );
    } else {
      kind = 'idle';
      content = _ShiftCard(
        driver: me,
        onSet: controller.setStatus,
        onHistory: () => _showHistory(context, state.past),
      );
    }

    return Positioned(
      left: 0,
      right: 0,
      bottom: LivePill.scrollInset(context) - 8,
      child: PageBody(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.55,
          ),
          child: SingleChildScrollView(
            child: _RevealSwitcher(itemKey: ValueKey(kind), child: content),
          ),
        ),
      ),
    );
  }
}

/// Flips from one face to the other rather than cutting or fading — the
/// driver card and the offer card (and the current-job card) are alternate
/// faces of [_BottomPanel]'s one slot, not screens replacing one another.
///
/// Same recipe as the customer app's floating cart pill
/// (`widgets/floating_cart_button.dart`): rises up from below while fading
/// in, sinks back down while fading out. Reused rather than a flip because
/// this is the same situation — one small floating slot changing what it
/// shows — and the two apps should feel like one product doing it.
class _RevealSwitcher extends StatelessWidget {
  const _RevealSwitcher({required this.itemKey, required this.child});

  final Key itemKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.3),
          end: Offset.zero,
        ).animate(animation),
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: KeyedSubtree(key: itemKey, child: child),
    );
  }
}

/// The next turn, floating below the top bar — see [DriverRouteController].
///
/// Not the same as the "Navigate" button's external app: this is what stays
/// on screen for as long as a job is in hand, without asking the driver to
/// leave the app to see it.
class _InstructionBanner extends ConsumerWidget {
  const _InstructionBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final step = ref.watch(driverRouteProvider.select((s) => s.currentStep));
    if (step == null) return const SizedBox.shrink();

    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: palette.card,
          border: palette.edge,
          borderRadius: BorderRadius.circular(16),
          boxShadow: _floatingShadow,
        ),
        child: Row(
          children: [
            const Icon(Icons.turn_slight_right, color: AppColors.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                step.instruction,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
            ),
            if (step.distanceMeters > 0) ...[
              const SizedBox(width: 8),
              Text(
                step.distanceMeters >= 1000
                    ? '${(step.distanceMeters / 1000).toStringAsFixed(1)} km'
                    : '${step.distanceMeters} m',
                style: AppText.label.copyWith(color: palette.text2),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Opens "Done today" — moved behind a button now that there's no room for an
/// inline list over a map.
void _showHistory(BuildContext context, List<Order> past) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) {
      final palette = AppPalette.of(context);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Done today',
                style: AppText.bodyStrong.copyWith(color: palette.text),
              ),
              const SizedBox(height: 12),
              if (past.isEmpty)
                Text(
                  'Nothing finished yet today.',
                  style: AppText.label.copyWith(color: palette.text2),
                )
              else
                for (final order in past.take(10)) _PastJob(order: order),
            ],
          ),
        ),
      );
    },
  );
}

/// The drop shadow every floating card over the map uses, so they read as
/// raised above the tiles rather than as part of a flat page.
const _floatingShadow = [
  BoxShadow(color: Colors.black26, blurRadius: 12, offset: Offset(0, 4)),
];

/// The external hand-off, as a small icon rather than a labelled button.
///
/// The in-app map behind the current-job card already shows the route — this
/// is a shortcut to a real navigation app for the driver who wants one, not
/// the primary way to see where to go, so it shouldn't compete for space
/// with the label of "Call" or the status button.
class _NavigateButton extends StatelessWidget {
  const _NavigateButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => AppButton(
    icon: Icons.navigation_outlined,
    color: AppColors.secondary,
    onPressed: onPressed,
    padding: const EdgeInsets.all(12),
  );
}

/// On or off, and nothing else.
///
/// **`busy` and `suspended` are not offered.** The server refuses both from
/// this route — `busy` follows from accepting a job and `suspended` is an
/// operator's decision — so a button for either would be a button that always
/// fails.
class _ShiftCard extends StatelessWidget {
  const _ShiftCard({required this.driver, required this.onSet, this.onHistory});

  final Driver driver;
  final ValueChanged<DriverStatus> onSet;
  final VoidCallback? onHistory;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final on = driver.status == DriverStatus.available;
    final locked = !driver.status.isSelfSettable;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(20),
        boxShadow: _floatingShadow,
      ),
      child: Row(
        children: [
          // The driver's own photo, which is also what a shop will see when
          // they arrive to collect. Showing it here is how they find out it is
          // wrong or missing.
          PersonAvatar(name: driver.name, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  driver.name,
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
                Text(
                  driver.status.label,
                  style: AppText.label.copyWith(
                    color: on ? AppColors.primary : palette.text2,
                  ),
                ),
                if (locked)
                  Text(
                    driver.status == DriverStatus.busy
                        ? 'Set by the job you accepted.'
                        : 'Set by dispatch. Speak to them.',
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
              ],
            ),
          ),
          if (onHistory != null)
            IconButton(
              tooltip: 'Done today',
              onPressed: onHistory,
              icon: Icon(Icons.history, color: palette.text2),
            ),
          Switch(
            value: on,
            activeThumbColor: AppColors.primary,
            onChanged: locked
                ? null
                : (v) =>
                      onSet(v ? DriverStatus.available : DriverStatus.offline),
          ),
        ],
      ),
    );
  }
}

/// One offer, with a clock that actually moves.
///
/// **Stateful for the countdown alone.** The card used to read the remaining
/// time once per build, and the only thing rebuilding it was the controller's
/// thirty-second poll — so a sixty-second offer showed a number that sat
/// still, jumped by thirty, and sat still again. On the screen where somebody
/// is deciding whether they have time to take a job, a clock that lies about
/// how long is left is worse than no clock.
///
/// The server's sweeper is still what expires an offer. This ticks to show
/// what is happening; it does not enforce anything.
class _OfferCard extends StatelessWidget {
  const _OfferCard({
    required this.offer,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
    required this.onExpired,
  });

  final OrderAssignment offer;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final VoidCallback onExpired;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final order = offer.order;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.primary),
          boxShadow: _floatingShadow,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Stack(
            children: [
              Positioned.fill(
                child: _CountdownFill(
                  total: offer.expiresAt.difference(offer.offeredAt),
                  expiresAt: offer.expiresAt,
                  onExpired: onExpired,
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      order?.storeName ?? 'Pickup',
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    if (order != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        order.deliverySummary,
                        style: AppText.label.copyWith(color: palette.text2),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${formatMoney(order.totalCents, order.currency)} · '
                        '${order.customerName}',
                        style: AppText.label.copyWith(color: palette.text),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: AppButton(
                            label: 'Decline',
                            color: AppColors.secondary,
                            onPressed: busy ? null : onDecline,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: AppButton(
                            label: 'Accept',
                            loading: busy,
                            onPressed: onAccept,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// How long is left to answer an offer, filling the whole card behind its
/// content rather than a separate bar — read from the card itself at a
/// glance, the way it empties, instead of a number or a strip competing for
/// space with the details.
///
/// Runs once, driven by its own [AnimationController] rather than a
/// once-a-second timer: the fill drains continuously in step with the real
/// clock between rebuilds, instead of jumping once a second.
///
/// **Also what makes an expired offer disappear on time.** The sweeper on the
/// server is still the one thing that actually expires an offer, and still
/// runs on its own schedule (up to [DefaultInterval] — 20s — behind the
/// clock) rather than the instant this reaches zero: a card sitting at an
/// empty fill for up to that long, its buttons still tappable, read as the
/// offer never having ended. [onExpired] fires the moment this animation
/// itself runs out, which is exact because it is driven by the same
/// [expiresAt] the offer was made with, and lets the driver's own screen
/// drop the card immediately rather than wait on the round trip.
class _CountdownFill extends StatefulWidget {
  const _CountdownFill({
    required this.total,
    required this.expiresAt,
    required this.onExpired,
  });

  /// The offer's full lifetime, from when it was made.
  final Duration total;

  /// When it stops being answerable.
  final DateTime expiresAt;

  /// Called once, the moment the fill reaches empty.
  final VoidCallback onExpired;

  @override
  State<_CountdownFill> createState() => _CountdownFillState();
}

class _CountdownFillState extends State<_CountdownFill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    final remainingMs = widget.expiresAt
        .difference(DateTime.now())
        .inMilliseconds
        .clamp(0, 1 << 31);
    final totalMs = widget.total.inMilliseconds.clamp(1, 1 << 31);
    final start = (remainingMs / totalMs).clamp(0.0, 1.0);
    _controller =
        AnimationController(
            vsync: this,
            duration: Duration(milliseconds: remainingMs),
          )
          ..addStatusListener(_onStatus)
          ..reverse(from: start);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) widget.onExpired();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Below this fraction of time left, the fill starts shading from
  /// [AppColors.primary] towards [AppColors.error] — a plain colour change
  /// for most of an offer's life would either be too subtle to read as
  /// urgency early on or would have the card looking alarmed the moment it
  /// appears; restricting it to the last stretch is what makes the colour
  /// change actually read as "running out" rather than as a theme.
  static const _criticalAt = 0.35;

  Color _fillColor(double value) {
    if (value > _criticalAt) return AppColors.primary;
    return Color.lerp(
      AppColors.error,
      AppColors.primary,
      (value / _criticalAt).clamp(0.0, 1.0),
    )!;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final value = _controller.value.clamp(0.0, 1.0);
        return FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: value,
          // 30% — behind the card's own content, which sits on top of this in
          // the same Stack and must stay readable through it for the entire
          // time the fill is covering it, not just once it has thinned out.
          child: Container(color: _fillColor(value).withValues(alpha: 0.3)),
        );
      },
    );
  }
}

/// [_OfferCard]'s ride twin — same countdown, same accept/decline shape.
///
/// No store name to lead with, since a ride has none; the pickup address
/// does that job instead.
class _RideOfferCard extends StatelessWidget {
  const _RideOfferCard({
    required this.offer,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
    required this.onExpired,
  });

  final RideAssignment offer;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final VoidCallback onExpired;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final ride = offer.ride;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.primary),
          boxShadow: _floatingShadow,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Stack(
            children: [
              Positioned.fill(
                child: _CountdownFill(
                  total: offer.expiresAt.difference(offer.offeredAt),
                  expiresAt: offer.expiresAt,
                  onExpired: onExpired,
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      ride?.isParcel == true
                          ? 'Parcel: ${ride!.parcelDescription ?? 'delivery'}'
                          : 'Ride',
                      style: AppText.bodyStrong.copyWith(color: palette.text),
                    ),
                    if (ride != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        ride.pickupAddress ?? 'Pickup',
                        style: AppText.label.copyWith(color: palette.text2),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '→ ${ride.dropoffAddress ?? 'Destination'}',
                        style: AppText.label.copyWith(color: palette.text2),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${formatMoney(ride.fareCents, ride.currency)} · '
                        '${ride.distanceKm.toStringAsFixed(1)} km'
                        '${ride.paymentMethod == 'online' ? ' · paid online' : ' · collect cash'}',
                        style: AppText.label.copyWith(color: palette.text),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: AppButton(
                            label: 'Decline',
                            color: AppColors.secondary,
                            onPressed: busy ? null : onDecline,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: AppButton(
                            label: 'Accept',
                            loading: busy,
                            onPressed: onAccept,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The job in hand, with the one move that is legal from where it is.
class _CurrentJob extends StatelessWidget {
  const _CurrentJob({
    required this.order,
    required this.busy,
    required this.onAdvance,
  });

  final Order order;
  final bool busy;
  final ValueChanged<OrderStatus> onAdvance;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    // Read off the model's transition table, which is the Dart copy of
    // `orderTransitions` in the Go repository. Guessing at the next step is how
    // a client discovers a 409 in front of a customer.
    //
    // **One button, not two.** `ready` legally allows both `out_for_delivery`
    // and `delivered` — the second is for a customer collecting at the counter,
    // which is not what a driver holding this order is doing. Offering it here
    // invites a job marked delivered before it has left the shop.
    final allowed = order.allowedTransitions;
    final next = allowed.contains(OrderStatus.outForDelivery)
        ? OrderStatus.outForDelivery
        : allowed.contains(OrderStatus.delivered)
        ? OrderStatus.delivered
        : null;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(20),
        boxShadow: _floatingShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '#${order.orderNumber}',
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
              ),
              _StatusPill(order.status),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            order.deliverySummary,
            style: AppText.label.copyWith(color: palette.text),
          ),
          if (order.deliveryInstructions != null)
            Text(
              order.deliveryInstructions!,
              style: AppText.micro.copyWith(color: palette.text2),
            ),
          const SizedBox(height: 4),
          Text(
            '${order.customerName}'
            '${order.customerPhone == null ? '' : ' · ${order.customerPhone}'}',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 12),

          // Navigate beside the status button, not above it — both are a
          // tap a driver reaches for the moment they pick this card up, and
          // splitting them across two rows cost a whole row for what is, on
          // this button, just an icon. Call stays separate below: it is
          // reached for less often than either.
          Row(
            children: [
              _NavigateButton(
                onPressed: () async {
                  final opened = await navigateTo(order);
                  if (!opened && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'No maps app on this device. '
                          '${order.deliverySummary}',
                        ),
                      ),
                    );
                  }
                },
              ),
              if (next != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: AppButton(
                    label: switch (next) {
                      OrderStatus.outForDelivery => 'Picked up',
                      OrderStatus.delivered => 'Delivered',
                      _ => next.label,
                    },
                    loading: busy,
                    onPressed: () => onAdvance(next),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ],
            ],
          ),
          if (order.customerPhone != null) ...[
            const SizedBox(height: 8),
            AppButton(
              label: 'Call',
              icon: Icons.phone_outlined,
              color: AppColors.secondary,
              onPressed: () => callCustomer(order.customerPhone!),
              expand: true,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ],
        ],
      ),
    );
  }
}

/// [_CurrentJob]'s ride twin — same shape, minus what a ride has none of: no
/// order number, no items, and no customer contact (the backend joins a
/// driver's name and phone in FOR the customer, but nothing the other way —
/// see `Ride` in `models/ride.dart`). A ride booked for somebody else is the
/// exception: it names the passenger, with a "Call" button for them.
class _CurrentRide extends StatelessWidget {
  const _CurrentRide({
    required this.ride,
    required this.busy,
    required this.onAdvance,
  });

  final Ride ride;
  final bool busy;
  final ValueChanged<RideStatus> onAdvance;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final next = ride.status.nextForDriver;

    // Before pickup, navigate to the pickup point; once the customer is
    // aboard, to the dropoff — the same leg-aware split the driver's own map
    // (see DriverRouteController) and the customer app's own ride tracking
    // both use.
    final headingToPickup = ride.status != RideStatus.inProgress;
    final navLat = headingToPickup ? ride.pickupLatitude : ride.dropoffLatitude;
    final navLng = headingToPickup
        ? ride.pickupLongitude
        : ride.dropoffLongitude;
    final navAddress =
        (headingToPickup ? ride.pickupAddress : ride.dropoffAddress) ?? '';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(20),
        boxShadow: _floatingShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  ride.isParcel
                      ? 'Parcel · ${switch (ride.parcelSize) {
                          'large' => 'large, needs the boot',
                          'medium' => 'medium',
                          _ => 'small',
                        }}'
                      : 'Ride',
                  style: AppText.bodyStrong.copyWith(color: palette.text),
                ),
              ),
              _RideStatusPill(ride.status),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            navAddress.isEmpty
                ? (headingToPickup ? 'Pickup' : 'Destination')
                : navAddress,
            style: AppText.label.copyWith(color: palette.text),
          ),
          if (ride.isParcel && ride.parcelDescription != null) ...[
            const SizedBox(height: 4),
            Text(
              ride.parcelDescription!,
              style: AppText.label.copyWith(color: palette.text2),
            ),
          ],
          if (ride.passengerName != null) ...[
            const SizedBox(height: 4),
            Text(
              '${switch ((ride.isParcel, ride.contactAtPickup)) {
                (false, _) => 'Pick up',
                (true, true) => 'Collect from',
                (true, false) => 'Deliver to',
              }} ${ride.passengerName}'
              '${ride.passengerPhone == null ? '' : ' · ${ride.passengerPhone}'}',
              style: AppText.label.copyWith(color: palette.text),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            '${formatMoney(ride.fareCents, ride.currency)} · '
            '${ride.distanceKm.toStringAsFixed(1)} km'
            '${ride.paymentMethod == 'online' ? ' · paid online' : ' · collect cash'}',
            style: AppText.label.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              _NavigateButton(
                onPressed: () => navigateToPoint(
                  lat: navLat,
                  lng: navLng,
                  address: navAddress,
                ),
              ),
              if (next != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: AppButton(
                    label: switch (next) {
                      RideStatus.inProgress =>
                        ride.isParcel ? 'Collected' : 'Picked up',
                      RideStatus.completed =>
                        ride.isParcel ? 'Delivered' : 'Completed',
                      _ => next.label,
                    },
                    loading: busy,
                    onPressed: () => onAdvance(next),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ],
            ],
          ),
          // The named person is rung on the leg they're at: the pickup for a
          // passenger or a parcel being received, the drop-off for one sent.
          if (ride.passengerPhone != null &&
              headingToPickup == ride.contactAtPickup) ...[
            const SizedBox(height: 8),
            AppButton(
              label: 'Call ${ride.passengerName ?? 'passenger'}',
              icon: Icons.phone_outlined,
              color: AppColors.secondary,
              onPressed: () => callCustomer(ride.passengerPhone!),
              expand: true,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ],
        ],
      ),
    );
  }
}

class _PastJob extends StatelessWidget {
  const _PastJob({required this.order});

  final Order order;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '#${order.orderNumber} · ${order.customerName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.label.copyWith(color: palette.text2),
            ),
          ),
          _StatusPill(order.status),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill(this.status);

  final OrderStatus status;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: colourFor(status).withValues(alpha: 0.15),
      borderRadius: BorderRadius.circular(100),
    ),
    child: Text(
      status.label,
      style: AppText.micro.copyWith(color: colourFor(status)),
    ),
  );
}

class _RideStatusPill extends StatelessWidget {
  const _RideStatusPill(this.status);

  final RideStatus status;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: colourForRide(status).withValues(alpha: 0.15),
      borderRadius: BorderRadius.circular(100),
    ),
    child: Text(
      status.label,
      style: AppText.micro.copyWith(color: colourForRide(status)),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: palette.card,
        border: palette.edge,
        borderRadius: BorderRadius.circular(15),
        boxShadow: _floatingShadow,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: AppText.label.copyWith(color: palette.text),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: Icon(Icons.close, size: 18, color: palette.text2),
          ),
        ],
      ),
    );
  }
}
