import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';

/// Asks before doing something that costs somebody their afternoon.
///
/// Reserved for actions with a person on the other end of them: suspending a
/// driver mid-shift, taking a manager's access to their own store, switching a
/// shop off while it has orders in the kitchen. These are one tap away from a
/// mis-tap, they are not undone by tapping again, and the person affected finds
/// out before the operator does.
///
/// Not for ordinary edits. A confirmation on everything is a confirmation on
/// nothing — it trains the tap that dismisses it.
///
/// [detail] should say **what happens to whom**, not restate the button.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String detail,
  required String confirmLabel,
  bool destructive = true,
}) async {
  final palette = AppPalette.of(context);

  final answer = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: palette.card,
      title: Text(
        title,
        style: AppText.bodyStrong.copyWith(color: palette.text),
      ),
      content: Text(
        detail,
        style: AppText.label.copyWith(color: palette.text2),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(
            'Cancel',
            style: AppText.label.copyWith(color: palette.text2),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(
            confirmLabel,
            style: AppText.labelStrong.copyWith(
              color: destructive ? AppColors.error : AppColors.primary,
            ),
          ),
        ),
      ],
    ),
  );

  return answer ?? false;
}
