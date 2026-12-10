import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/edition.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_input.dart';
import '../control_plane/device_pairing_screen.dart';
import '../driver/onboarding/driver_join_screen.dart';
import '../driver/onboarding/driver_sign_up_screen.dart';
import 'auth_controller.dart';
import 'auth_scaffold.dart';
import 'google_button.dart';

/// Sign in with the address your access was granted to.
///
/// The reference app asked for a cashier PIN here and treated that as
/// authentication. It is not: a PIN in a shared device's storage authenticates
/// nobody to a server. The PIN survives as a **lock** over an already
/// authenticated till (see `features/cashier/`), and identity comes from the
/// backend itself — the account an operator created, with the password they
/// set. Firebase is the customer app's business, not this one's.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    ref
        .read(authControllerProvider.notifier)
        .signIn(_email.text, _password.text);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final config = ref.watch(appConfigProvider);
    final state = ref.watch(authControllerProvider);

    final error = state.hasError ? state.error.toString() : null;
    final driverApp = AppEdition.current == AppEdition.driver;

    return Scaffold(
      body: AuthScaffold(
        image: 'assets/cashier.png',
        buttonLabel: 'Sign in',
        // A driver made their own account (or is about to); everybody else
        // was given one.
        info: driverApp
            ? 'Sign in to drive for ${config.merchantName ?? 'this business'}.'
            : 'Use the email your access was granted to.',
        loading: state.isLoading,
        error: error,
        onSubmit: _submit,
        fields: [
          AppInput(
            controller: _email,
            placeholder: 'Email',
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            fill: palette.bg,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          ),
          AppInput(
            controller: _password,
            placeholder: 'Password',
            obscure: true,
            textInputAction: TextInputAction.go,
            autofillHints: const [AutofillHints.password],
            fill: palette.bg,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            onSubmitted: (_) => _submit(),
          ),
        ],
        footer: Column(
          children: [
            // **No self-service reset.** These are the server's own accounts
            // and it has no route that mints a password without one — an
            // operator sets it, the same way they granted the access. A button
            // that emailed a link would have to go through Firebase, which is
            // for customers.
            // **Drivers make their own account.** Nobody at the business has
            // to create one first: the account is not the gate, the business
            // approving the application that follows is.
            // Or with Google, which signs up on first use too.
            if (driverApp && !config.demoMode)
              GoogleButton(
                onPressed: state.isLoading
                    ? null
                    : () => ref
                          .read(authControllerProvider.notifier)
                          .signInWithGoogle(),
              ),
            if (driverApp)
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DriverSignUpScreen()),
                ),
                child: Text(
                  'New here? Create an account',
                  style: AppText.label.copyWith(color: AppColors.primary),
                ),
              ),
            Text(
              config.demoMode
                  ? 'Demo data'
                  : driverApp && config.merchantName != null
                  ? config.merchantName!
                  : Uri.parse(config.baseUrl).host,
              style: AppText.label.copyWith(color: palette.text2),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => driverApp
                      ? const DriverJoinScreen()
                      : const DevicePairingScreen(),
                ),
              ),
              child: Text(
                driverApp ? 'Change business' : 'Change server',
                style: AppText.label.copyWith(color: AppColors.primary),
              ),
            ),
            // **The way back to "what is this device".**
            //
            // Somebody reaching this screen on a device that should have been
            // a till has answered the setup question wrongly, and the answer
            // to that is not an email address. Without this the only way out
            // was to clear the app's data.
            // Not in the driver app: it is only ever a driver's phone.
            if (!driverApp)
              TextButton(
                onPressed: () =>
                    ref.read(appConfigProvider.notifier).clearDeviceRole(),
                child: Text(
                  'This is a till or a kitchen screen',
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
