import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/orders/order_alert.dart';
import '../core/responsive.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';

/// Whether the feed is connected, and whether it will make a noise.
///
/// **The two things somebody glances at while working a queue**, and the two
/// that were buried in a header row that a phone has no width for. A queue that
/// has silently lost its stream looks exactly like a quiet Tuesday, and a
/// device whose sound somebody turned off last week looks exactly like one
/// nobody has ordered from - both are answered here.
///
/// Floating just above the navigation rather than in the header: on a handset
/// the header is a search box and nothing else fits beside it, and this belongs
/// where the eye already goes when wondering whether the screen is still alive.
///
/// **Centred.** It is a status, not an action - the one floating thing on these
/// screens that is not asking to be pressed, and putting it under the thumb
/// that reaches for the buttons on the right would invite exactly that.
class LivePill extends ConsumerStatefulWidget {
  const LivePill({required this.live, super.key});

  /// Null where a screen has no stream to report - the driver's job list polls
  /// rather than subscribing, so it shows the bell alone rather than inventing
  /// a connection state it cannot know.
  final bool? live;

  /// How far above the bottom edge it sits.
  ///
  /// A margin, not a rail's height. The shell puts the navigation BELOW the
  /// body rather than over it, so a screen's own bottom edge is already the top
  /// of the rail - the first value here cleared a rail that was never in the
  /// way and left the pill floating in the middle of the list.
  static const bottom = 16.0;

  /// Bottom padding a list needs so the pill does not sit on its last row.
  ///
  /// The same defect a floating button has - see PaneFab.scrollInset - and
  /// worse here, because the pill is centred: it covers the middle of the last
  /// row rather than its right-hand end, which is where an order number is.
  ///
  /// Zero on a tablet, where the pill renders nothing at all.
  static double scrollInset(BuildContext context) =>
      Responsive.of(context).isPhone ? bottom + 40 + 8 : 0;

  @override
  ConsumerState<LivePill> createState() => _LivePillState();
}

class _LivePillState extends ConsumerState<LivePill> {
  @override
  Widget build(BuildContext context) {
    // Tablets keep it in the header, where there is room for the words.
    if (!Responsive.of(context).isPhone) return const SizedBox.shrink();

    final palette = AppPalette.of(context);
    final alert = ref.watch(orderAlertProvider);
    final live = widget.live;

    return Positioned(
      left: 0,
      right: 0,
      bottom: LivePill.bottom,
      child: Center(
        child: Material(
          color: palette.card,
          shape: const StadiumBorder(),
          elevation: 3,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (live != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    height: 8,
                    width: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: live ? AppColors.primary : AppColors.error,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    live ? 'Live' : 'Reconnecting',
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                ],
                IconButton(
                  tooltip: alert.enabled ? 'Sound on' : 'Sound off',
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    await alert.setEnabled(!alert.enabled);
                    // Ring once when switching it back on, so it is obvious
                    // what the control does and how loud the device is.
                    if (alert.enabled) await alert.ring();
                    if (mounted) setState(() {});
                  },
                  icon: Icon(
                    alert.enabled
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_off_outlined,
                    size: 20,
                    color: alert.enabled ? AppColors.primary : palette.text2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
