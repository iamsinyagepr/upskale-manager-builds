import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../widgets/app_input.dart';
import '../../auth/auth_controller.dart';
import '../../auth/auth_scaffold.dart';
import '../../auth/google_button.dart';
import '../../auth/password_session.dart';

/// A driver making their own account on the business they are joining.
///
/// **The account is not the gate.** Anybody may make one; what they can do
/// with it is decided when the business approves their application, which is
/// the next screen. So there is nothing here an operator has to do first —
/// the step that used to mean somebody at the business typing the driver's
/// details into the console and minting them a login.
///
/// Signing up signs in: the server answers with a session, and the gate moves
/// on to the application by itself.
class DriverSignUpScreen extends ConsumerStatefulWidget {
  const DriverSignUpScreen({super.key});

  @override
  ConsumerState<DriverSignUpScreen> createState() => _DriverSignUpScreenState();
}

class _DriverSignUpScreenState extends ConsumerState<DriverSignUpScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty ||
        _email.text.trim().isEmpty ||
        _password.text.isEmpty) {
      setState(() => _error = 'Fill in your name, email and a password.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref
          .read(passwordSessionProvider.notifier)
          .signUp(
            baseUrl: ref.read(appConfigProvider).baseUrl,
            email: _email.text,
            password: _password.text,
            displayName: _name.text,
          );
      // The application form starts from the name just typed.
      ref.read(driverApplicantNameProvider.notifier).state = _name.text.trim();
      // Signed in now: the gate, underneath, is on to the application.
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _explain(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// The same account, made with Google instead of a password.
  Future<void> _google() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final auth = ref.read(authControllerProvider.notifier);
    final signedIn = await auth.signInWithGoogle();
    if (!mounted) return;
    setState(() => _loading = false);
    if (signedIn) {
      final name = ref.read(passwordSessionProvider)?.displayName;
      if (name != null) {
        ref.read(driverApplicantNameProvider.notifier).state = name;
      }
      Navigator.of(context).pop();
    } else {
      final state = ref.read(authControllerProvider);
      if (state.hasError) setState(() => _error = state.error.toString());
    }
  }

  static String _explain(Object error) {
    if (error is ApiException) {
      if (error.error == 'email_taken') {
        return 'That email already has an account here. Go back and sign in.';
      }
      if (error.isValidation) return error.fields.values.first;
      return error.displayMessage;
    }
    return 'Could not reach the server. Try again.';
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final business = ref.watch(appConfigProvider.select((c) => c.merchantName));

    return Scaffold(
      body: AuthScaffold(
        image: 'assets/cashier.png',
        buttonLabel: 'Create account',
        info:
            'Your own account${business == null ? '' : ' with $business'}. '
            'Next you tell them what you drive, and they approve you.',
        loading: _loading,
        onCancelLoading: () => setState(() => _loading = false),
        onBack: () => Navigator.of(context).pop(),
        error: _error,
        onSubmit: _submit,
        footer: GoogleButton(onPressed: _loading ? null : _google),
        fields: [
          AppInput(
            controller: _name,
            placeholder: 'Your name',
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.name],
            autofocus: true,
            fill: palette.bg,
            padding: _fieldPadding,
          ),
          AppInput(
            controller: _email,
            placeholder: 'Email',
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            fill: palette.bg,
            padding: _fieldPadding,
          ),
          AppInput(
            controller: _password,
            placeholder: 'Password',
            obscure: true,
            textInputAction: TextInputAction.go,
            autofillHints: const [AutofillHints.newPassword],
            fill: palette.bg,
            padding: _fieldPadding,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    );
  }
}

const _fieldPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 20);

/// The name typed at sign-up, so the application does not ask for it twice.
/// Only a convenience: the application form is the record.
final driverApplicantNameProvider = StateProvider<String?>((ref) => null);
