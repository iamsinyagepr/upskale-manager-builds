import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/edition.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_button.dart';
import '../../widgets/states.dart';
import '../auth/auth_controller.dart';
import '../auth/sign_in_screen.dart';
import '../control_plane/device_pairing_screen.dart';
import '../driver/onboarding/driver_application_screen.dart';
import '../driver/onboarding/driver_apply_screen.dart';
import '../driver/onboarding/driver_join_screen.dart';
import 'app_mode.dart';
import 'app_shell.dart';
import '../config/device_setup_screen.dart';
import '../shift/access_code_screen.dart';
import '../../core/config/app_config.dart';
import '../shift/staff_code_screen.dart';

/// Decides what the app opens on.
///
/// **The device is asked what it is before anybody is asked who they are**, and
/// that ordering is the whole point. A counter till is a fixture: it sits in
/// one shop and is used by whoever is on shift, so the only question it should
/// ever ask is which four digits. Asking it for an email and a password meant
/// that every time a session ran out - and a shift token runs out every trading
/// day - somebody with the admin account had to come and type one in before a
/// cashier could start work.
///
/// So the order is: a pairing code naming this tenant, then what this device
/// is for, then a credential of whichever kind that answer implies. For a
/// counter that credential is an access code and nothing else, which is why
/// the till never reaches a sign-in screen and never needs signing out of -
/// only handing over.
///
/// **The first step is a once-off, not a login.** A till does not carry its
/// own Upskale Labs account — the owner mints a short-lived code from
/// upskaleapp instead, and this device redeems it for nothing more than an
/// address, never a credential of the owner's own. See DevicePairingScreen.
/// Once [AppConfig.serverChosen] is true the device has that address and
/// does not ask again; only "Change server", reachable once signed in,
/// comes back through here a second time, asking for a fresh code.
///
/// After that it is as it was: **one** call to `GET /me/roles`, then render
/// whatever came back. The app still never asks anyone which role they are -
/// that is the server's answer, not a picker.
/// Signs out and returns the device to the setup question.
///
/// **Every way out of this app lands in the same place.** A device being handed
/// back should not assume the next person signs in the way the last one did -
/// a manager's tablet becomes a till the day the shop buys a second one, and
/// dropping it on an email screen answers a question nobody has asked.
///
/// Clearing the role clears the store with it, so the next person is not handed
/// a device already pointed at somebody else's shop.
Future<void> _handBack(WidgetRef ref) async {
  await ref.read(authControllerProvider.notifier).signOut();
  await ref.read(appConfigProvider.notifier).clearDeviceRole();
}

class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = AppPalette.of(context);
    final config = ref.watch(appConfigProvider);
    // Either credential counts: a Firebase user, or a password session this
    // backend issued.
    final signedIn = ref.watch(signedInProvider);

    // Demo data needs no credential and no setup — there is no server to
    // authenticate to and no real shop to be bound to.
    if (!config.demoMode) {
      // **Whose shop this is, before what the device is for.** Nothing past
      // this point means anything until the device has an actual tenant
      // address, and typing one by hand — or signing in with the owner's
      // own account to pick one from a list — is the step this replaced.
      //
      // Upskale Driver asks for the business's public join code instead: a
      // driver's phone is their own, nobody at the business sets it up, and
      // the gate for a driver is their application being approved below.
      if (!config.serverChosen) {
        return AppEdition.current == AppEdition.driver
            ? const DriverJoinScreen()
            : const DevicePairingScreen();
      }

      // What this device is, before who is using it.
      if (!config.isConfigured) return const DeviceSetupScreen();

      if (!signedIn) {
        // **A till goes to the keypad, never to a sign-in screen.**
        //
        // This is the line that removes the admin from the loop. When a shift
        // token expires the device lands back here, and the next cashier takes
        // it over with their code exactly as they would at a handover - which
        // is the same gesture they already make, rather than a fault that needs
        // somebody else to clear.
        final role = config.deviceRole!;

        // **The till takes the drawer; the kitchen only says who it is.** Both
        // unlock with the same four digits, and they must not use the same
        // route: a shop has one open shift, so a kitchen opening one would
        // take the counter's slot and tell the next cashier somebody was
        // already on a till they cannot see.
        if (role == DeviceRole.counter) {
          return AccessCodeScreen(
            storeId: config.storeId!,
            storeName: config.merchantName ?? 'This till',
          );
        }
        if (role == DeviceRole.kitchen) {
          return StaffCodeScreen(
            storeId: config.storeId!,
            title: 'Kitchen',
            detail: 'Type your code to open the board.',
          );
        }
        return const SignInScreen();
      }
    }

    final roles = ref.watch(rolesProvider);

    return roles.when(
      loading: () =>
          Scaffold(backgroundColor: palette.bg, body: const Loading()),
      error: (error, _) => Scaffold(
        backgroundColor: palette.bg,
        body: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              child: ErrorState(
                error: error,
                onRetry: () => ref.invalidate(rolesProvider),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: AppButton(
                label: 'Sign out',
                color: AppColors.secondary,
                expand: true,
                padding: const EdgeInsets.symmetric(vertical: 12),
                // Back to the setup question, like every other way out of
                // this app: a device being handed back should not assume the
                // next person signs in the same way.
                onPressed: () => _handBack(ref),
              ),
            ),
          ],
        ),
      ),
      data: (resolved) {
        final edition = AppEdition.current;

        // **Upskale Driver: no driver record yet means apply; one waiting
        // means wait.** Before anything about roles, because an applicant is
        // exactly somebody with nothing granted, and "ask an administrator"
        // is the wrong answer to a person whose next step is a form. Applying
        // is the driver's own; approving is the business's, in the console.
        if (edition == AppEdition.driver && !config.demoMode) {
          final application = resolved.driver;
          if (application == null) return const DriverApplyScreen();
          if (!application.isApproved) {
            return DriverApplicationScreen(application: application);
          }
        }

        // A driver applicant who opened any other app: they belong in Upskale
        // Driver.
        if (edition != AppEdition.driver &&
            resolved.hasNoRole &&
            resolved.driver != null) {
          return _WrongApp(
            user: resolved.user.label,
            edition: edition,
            homes: const [AppEdition.driver],
            onSignOut: () => _handBack(ref),
          );
        }

        // A real state, and one worth naming: somebody signed in whom nobody
        // has granted anything. An empty dashboard here reads as a broken app
        // rather than as a missing grant, and the fix is somebody else's.
        if (resolved.hasNoRole) {
          return Scaffold(
            backgroundColor: palette.bg,
            body: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child: EmptyState(
                    title: 'Nothing granted to this account',
                    detail:
                        '${resolved.user.label} is signed in, but has no store, '
                        'no driver record and no admin access.\n\n'
                        'Ask an administrator to grant access to this address, '
                        'then sign in again.',
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      AppButton(
                        label: 'Check again',
                        expand: true,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        onPressed: () => ref.invalidate(rolesProvider),
                      ),
                      const SizedBox(height: 10),
                      TextButton(
                        onPressed: () => _handBack(ref),
                        child: Text(
                          'Sign out',
                          style: AppText.body.copyWith(color: palette.text2),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        // **What this device is being used as**, resolved against what the
        // account can actually do. One available mode is not a question, so it
        // is not asked; several is, because one person is often a cashier and
        // a driver and the manager, and a till showing a job list has a wrong
        // button on it.
        // **The device's job narrows the question.** A till is a till, a
        // kitchen screen is a kitchen screen - asking somebody standing at one
        // which of their roles they are using today is asking about a thing
        // the device already knows. Only a manager's device, which is a person
        // rather than a room, still gets the choice.
        final mode = deviceMode(ref, resolved);
        if (mode == null) {
          // deviceMode/resolveMode return null for two different reasons —
          // nothing is available at all, or several things are and nobody has
          // picked yet — and only the second one is what ModeChooser is for.
          // A role that IS granted but whose module this deployment has not
          // bought falls into the first case, and needs its own message: it
          // is not the same fact as resolved.hasNoRole above, which means
          // nobody granted this account anything in the first place.
          final anyModeAvailable = AppMode.values.any(
            (m) => m.availableTo(resolved),
          );
          // **The right account in the wrong app.** A driver who installed
          // Upskale Manager, or a cashier who installed Upskale Driver, has a
          // perfectly good grant - just for the other app. Saying so beats
          // "nothing granted", which sends them to an administrator who has
          // nothing to fix.
          final elsewhere = AppMode.values.any(
            (m) => !m.inEdition(edition) && m.grantedTo(resolved),
          );
          if (!anyModeAvailable && elsewhere) {
            return _WrongApp(
              user: resolved.user.label,
              edition: edition,
              homes: [
                for (final other in AppEdition.values)
                  if (AppMode.values.any(
                    (m) => m.inEdition(other) && m.grantedTo(resolved),
                  ))
                    other,
              ],
              onSignOut: () => _handBack(ref),
            );
          }
          if (!anyModeAvailable) {
            return Scaffold(
              backgroundColor: palette.bg,
              body: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: EmptyState(
                      title: 'Not included in your plan',
                      detail:
                          '${resolved.user.label} has a role here, but the '
                          "part of the app it opens isn't part of this "
                          "deployment's plan yet.\n\n"
                          'Ask whoever manages the business account to '
                          'add it.',
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        AppButton(
                          label: 'Check again',
                          expand: true,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          onPressed: () => ref.invalidate(rolesProvider),
                        ),
                        const SizedBox(height: 10),
                        TextButton(
                          onPressed: () => _handBack(ref),
                          child: Text(
                            'Sign out',
                            style: AppText.body.copyWith(color: palette.text2),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }
          return ModeChooser(roles: resolved);
        }

        return AppShell(roles: resolved, mode: mode);
      },
    );
  }
}

/// An account whose only roles belong to other apps.
class _WrongApp extends StatelessWidget {
  const _WrongApp({
    required this.user,
    required this.edition,
    required this.homes,
    required this.onSignOut,
  });

  final String user;
  final AppEdition edition;

  /// The apps this account does have something in.
  final List<AppEdition> homes;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final names = [for (final home in homes) home.title];
    final which = names.length <= 1
        ? names.join()
        : '${names.sublist(0, names.length - 1).join(', ')} or ${names.last}';
    final uses = [for (final home in homes) home.purpose].join(' and ');
    final detail =
        '$user has access to $uses, but not to what this app is for.\n\n'
        'This is ${edition.title}, for ${edition.purpose} only. Install '
        '$which and sign in there with the same details.';
    return Scaffold(
      backgroundColor: palette.bg,
      body: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Expanded(
            child: EmptyState(
              title: 'Use ${homes.isEmpty ? 'another app' : homes.first.title}',
              detail: detail,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: AppButton(
              label: 'Sign out',
              color: AppColors.secondary,
              expand: true,
              padding: const EdgeInsets.symmetric(vertical: 12),
              onPressed: onSignOut,
            ),
          ),
        ],
      ),
    );
  }
}
