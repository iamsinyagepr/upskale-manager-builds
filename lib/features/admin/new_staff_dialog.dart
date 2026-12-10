import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_input.dart';

/// Collecting a new staff member, shared by the store editor and the staff list.
///
/// **One dialog, two callers.** Adding somebody from a shop and adding somebody
/// from the platform-wide list ask for exactly the same four things. A second
/// copy is the one that would keep the optional password, or miss the
/// coordinator role, or validate an address differently - none of which anybody
/// notices until a cashier cannot sign in.

class NewStaff {
  const NewStaff({
    required this.email,
    required this.name,
    required this.password,
    required this.role,
  });

  final String email;
  final String name;
  final String password;
  final String role;
}

/// Adding somebody who can open this shop.
///
/// **Every field is required, including the password.** It used to be optional,
/// on the reasoning that somebody who already had an account did not need one
/// -- but that made the common case, a brand new cashier, the one you could get
/// half way through and leave with no way in. A person being added here is
/// being given a job; they get a way to sign in at the same moment. An address
/// that already has an account keeps the password it has, which the note below
/// says out loud.
class NewStaffDialog extends StatefulWidget {
  const NewStaffDialog({super.key});

  @override
  State<NewStaffDialog> createState() => NewStaffDialogState();
}

class NewStaffDialogState extends State<NewStaffDialog> {
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  String _role = 'staff';
  String? _problem;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    final email = _email.text.trim();
    final name = _name.text.trim();
    final password = _password.text;

    final problem = switch (true) {
      _ when email.isEmpty => 'An email address is needed.',
      _ when !email.contains('@') =>
        'That does not look like an email address.',
      _ when name.isEmpty => 'A name is needed.',
      _ when password.length < 8 =>
        'A password of at least 8 characters is needed.',
      _ => null,
    };
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }

    Navigator.of(
      context,
    ).pop(NewStaff(email: email, name: name, password: password, role: _role));
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return AlertDialog(
      backgroundColor: palette.card,
      title: Text(
        'Add a staff member',
        style: AppText.bodyStrong.copyWith(color: palette.text),
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AppInput(
                controller: _name,
                placeholder: 'Their name',
                fill: palette.bg2,
                autofocus: true,
              ),
              const SizedBox(height: 10),
              AppInput(
                controller: _email,
                placeholder: 'their@email.com',
                fill: palette.bg2,
                keyboardType: TextInputType.emailAddress,
              ),
              const SizedBox(height: 10),
              AppInput(
                controller: _password,
                placeholder: 'Password (at least 8 characters)',
                fill: palette.bg2,
                obscure: true,
              ),
              const SizedBox(height: 12),
              // Coordinator is the third: somebody who works this shop's queue
              // without standing at its till, usually across several shops. It
              // grants the same rights as staff - the server treats them
              // identically - and changes only what the app offers them.
              //
              // Wrapped rather than a Row: three labels, one of them long,
              // overflows a narrow dialog.
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in const [
                    'staff',
                    'owner',
                    'coordinator',
                    'kitchen',
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InkWell(
                        onTap: () => setState(() => _role = option),
                        borderRadius: BorderRadius.circular(100),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: option == _role
                                ? AppColors.primary
                                : palette.bg2,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            option,
                            style: AppText.label.copyWith(
                              color: option == _role
                                  ? AppColors.inkOn(AppColors.primary)
                                  : palette.text2,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'They sign in with this email and password. Give it to them '
                'directly - nothing is emailed. If the address already has an '
                'account, it keeps the password it has.',
                style: AppText.micro.copyWith(color: palette.text2),
              ),
              if (_problem != null) ...[
                const SizedBox(height: 10),
                Text(
                  _problem!,
                  style: AppText.micro.copyWith(color: AppColors.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Cancel',
            style: AppText.body.copyWith(color: palette.text2),
          ),
        ),
        AppButton(
          label: 'Grant access',
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          onPressed: _submit,
        ),
      ],
    );
  }
}
