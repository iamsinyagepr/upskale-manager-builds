import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/confirm.dart';
import '../auth/auth_controller.dart';

/// **Deleting your own account, from inside the app.** Google Play requires
/// it of an app people can sign up in (Upskale Driver), and POPIA gives
/// everybody the right. The tenant API decides what goes (`DELETE /me`,
/// live-upskale-labs' account_deletion.go): a driver may delete themselves;
/// staff and admin accounts belong to the business and are removed by it,
/// which the server refuses with a reason this shows.
///
/// The same rules on the web: upskalelabs.dev/delete-account.
class DeleteAccountButton extends ConsumerStatefulWidget {
  const DeleteAccountButton({super.key, this.businessRole = false});

  /// Staff or admin at the business: the account is the business's to
  /// remove, so this says how instead of offering a button that would fail.
  final bool businessRole;

  @override
  ConsumerState<DeleteAccountButton> createState() =>
      _DeleteAccountButtonState();
}

class _DeleteAccountButtonState extends ConsumerState<DeleteAccountButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (widget.businessRole) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          'This account was made by the business you work for. To delete it, '
          'ask an administrator there to remove you, or see '
          'upskalelabs.dev/delete-account.',
          style: AppText.micro.copyWith(color: palette.text2),
          textAlign: TextAlign.center,
        ),
      );
    }
    return TextButton(
      onPressed: _busy ? null : _delete,
      child: Text(
        _busy ? 'Deleting…' : 'Delete my account',
        style: AppText.label.copyWith(color: AppColors.error),
      ),
    );
  }

  Future<void> _delete() async {
    final sure = await confirmAction(
      context,
      title: 'Delete your account?',
      detail:
          'Your account, your sign-in, your driver details and your vehicle '
          'are deleted, and you can\'t undo it. The business keeps the '
          'record of deliveries you made, without your name or number on '
          'it. To drive again you would sign up and apply again.',
      confirmLabel: 'Delete my account',
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(authControllerProvider.notifier).deleteAccount();
      await ref.read(appConfigProvider.notifier).clearDeviceRole();
      ref.invalidate(rolesProvider);
    } on ApiException catch (error) {
      if (!mounted) return;
      final message = switch (error.error) {
        'account_in_progress' =>
          'You have a delivery or ride under way. Finish it, then delete '
              'your account.',
        'account_has_roles' =>
          'This account works for the business. Ask an administrator there '
              'to remove you.',
        _ => error.message ?? 'Your account couldn\'t be deleted. Try again.',
      };
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your account couldn\'t be deleted. Try again.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
