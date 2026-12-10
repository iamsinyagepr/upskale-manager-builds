import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../account/delete_account.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text.dart';
import '../../../models/driver.dart';
import '../../../models/roles.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/states.dart';
import '../../auth/auth_controller.dart';
import 'driver_apply_screen.dart';

/// Where an application waits: pending, or turned down with the reason.
///
/// Nothing here does a driver's work — the server refuses every such route to
/// an applicant (requireDriver) and holds them offline — so this is the whole
/// app until the business decides. "Check again" re-asks `GET /me/roles`;
/// approval moves the gate on to the jobs screen by itself.
class DriverApplicationScreen extends ConsumerWidget {
  const DriverApplicationScreen({super.key, required this.application});

  final DriverIdentity application;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final business =
        ref.watch(appConfigProvider.select((c) => c.merchantName)) ??
        'The business';
    final rejected = application.approval == DriverApproval.rejected;

    Future<void> applyAgain() async {
      // The details sent last time, to fix rather than retype.
      final previous = await ref.read(backendProvider).driverMe();
      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DriverApplyScreen(previous: previous),
        ),
      );
    }

    return Scaffold(
      backgroundColor: palette.bg,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(rolesProvider.future),
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  EmptyState(
                    title: rejected
                        ? '$business turned down your application'
                        : 'Waiting for $business',
                    detail: rejected
                        ? [
                            if (application.reviewNote != null)
                              '“${application.reviewNote}”',
                            'Fix your details and apply again, or ask them '
                                'what they need.',
                          ].join('\n\n')
                        : 'Thanks, ${application.name}. $business is '
                              'reviewing your application. Once they approve '
                              'you, this opens on your deliveries.',
                  ),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        AppButton(
                          label: rejected ? 'Apply again' : 'Check again',
                          expand: true,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          onPressed: rejected
                              ? applyAgain
                              : () => ref.invalidate(rolesProvider),
                        ),
                        if (!rejected)
                          TextButton(
                            onPressed: applyAgain,
                            child: Text(
                              'Change my details',
                              style: AppText.body.copyWith(
                                color: palette.text2,
                              ),
                            ),
                          ),
                        TextButton(
                          onPressed: () => ref
                              .read(authControllerProvider.notifier)
                              .signOut(),
                          child: Text(
                            'Sign out',
                            style: AppText.body.copyWith(color: palette.text2),
                          ),
                        ),
                        // An applicant can leave too, before anybody decides.
                        const DeleteAccountButton(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
