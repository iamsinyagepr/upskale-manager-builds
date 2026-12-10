import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/backend/api_exception.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text.dart';
import 'app_button.dart';
import 'app_input.dart';
import 'confirm.dart';

/// Asks for an authorization code, then runs [run] with it, before a
/// force-status or a one-time item edit takes effect.
///
/// **A code, and nothing else.** The shop's authorizer (or its owner) types
/// their code on this device. No email, no password. The server checks the
/// code and records who approved.
///
/// **The dialog makes the request itself**, so a wrong code is answered where
/// it was typed. The error shows under the field, the field clears, and the
/// person tries again without starting the override over. Only a refusal
/// that's about the order, not the code (a 409 because the order moved, say),
/// closes the dialog. That one is rethrown for the caller to show.
///
/// **[selfApprove]: the person asking may approve it themselves**, as the
/// account owner (the instance's admin) may. They're asked to confirm, not
/// for a code, and the server records them as the approver. Run with an
/// empty code; any refusal is rethrown for the caller, as below.
///
/// Returns null if the person backs out.
Future<T?> promptAuthorization<T>(
  BuildContext context, {
  required String title,
  required String detail,
  required Future<T> Function(String code) run,
  bool selfApprove = false,
}) async {
  if (selfApprove) {
    final go = await confirmAction(
      context,
      title: title,
      detail: '$detail You approve this yourself, as the owner.',
      confirmLabel: 'Approve',
      destructive: false,
    );
    if (!go) return null;
    return run('');
  }

  final outcome = await showDialog<_Outcome<T>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AuthorizationDialog<T>(title: title, detail: detail, run: run),
  );
  if (outcome == null) return null;
  final error = outcome.error;
  if (error != null) Error.throwWithStackTrace(error, outcome.stack!);
  return outcome.value;
}

class _Outcome<T> {
  const _Outcome.value(this.value) : error = null, stack = null;
  const _Outcome.error(Object this.error, StackTrace this.stack) : value = null;

  final T? value;
  final Object? error;
  final StackTrace? stack;
}

/// Whether a refusal is about the code typed, and so belongs in the dialog.
bool isAuthorizationProblem(ApiException e) =>
    e.isInvalidAuthorizationCode ||
    e.isTooManyAttempts ||
    e.fields.containsKey('authorization_code');

/// What to say under the field for a refused code.
String authorizationMessage(ApiException e) {
  if (e.isTooManyAttempts) {
    final m = e.message ?? '';
    return m.isEmpty
        ? 'Too many wrong codes. Wait a minute, then try again.'
        : '${m[0].toUpperCase()}${m.substring(1)}.';
  }
  if (e.isInvalidAuthorizationCode) {
    return e.message?.isNotEmpty == true
        ? e.message!
        : 'That authorization code isn\'t right for this shop.';
  }
  final field = e.fields['authorization_code'];
  if (field != null) return 'Authorization code $field.';
  return e.displayMessage;
}

/// **The dialog owns its text controller.** It used to be created by the
/// prompt function and disposed the moment `showDialog` returned - but
/// `showDialog` returns when the route is popped, while the dialog is still
/// animating out with its field (focused, keyboard up) on screen and using
/// that controller. Disposing it mid-animation tore the field down under the
/// framework and crashed the app on every force-status. A State's [dispose]
/// runs only once the dialog has actually left the tree.
class _AuthorizationDialog<T> extends StatefulWidget {
  const _AuthorizationDialog({
    required this.title,
    required this.detail,
    required this.run,
  });

  final String title;
  final String detail;
  final Future<T> Function(String code) run;

  @override
  State<_AuthorizationDialog<T>> createState() => _AuthorizationDialogState<T>();
}

class _AuthorizationDialogState<T> extends State<_AuthorizationDialog<T>> {
  final _code = TextEditingController();
  final _focus = FocusNode();
  bool _working = false;
  String? _problem;

  @override
  void dispose() {
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final code = _code.text.trim();
    if (_working) return;
    if (code.length < 4) {
      setState(() => _problem = 'Enter the 4 to 8 digit authorization code.');
      return;
    }

    setState(() {
      _working = true;
      _problem = null;
    });
    try {
      final value = await widget.run(code);
      if (!mounted) return;
      Navigator.of(context).pop(_Outcome<T>.value(value));
    } on ApiException catch (e, stack) {
      if (!mounted) return;
      if (isAuthorizationProblem(e)) {
        _code.clear();
        setState(() {
          _working = false;
          _problem = authorizationMessage(e);
        });
        _focus.requestFocus();
        return;
      }
      Navigator.of(context).pop(_Outcome<T>.error(e, stack));
    } catch (e, stack) {
      if (!mounted) return;
      Navigator.of(context).pop(_Outcome<T>.error(e, stack));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final problem = _problem;
    return AlertDialog(
      backgroundColor: palette.card,
      title: Text(
        widget.title,
        style: AppText.bodyStrong.copyWith(color: palette.text),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.detail, style: AppText.label.copyWith(color: palette.text2)),
          const SizedBox(height: 15),
          Text(
            'Authorization code',
            style: AppText.micro.copyWith(color: palette.text2),
          ),
          const SizedBox(height: 6),
          AppInput(
            controller: _code,
            focusNode: _focus,
            placeholder: 'Code from an authorizer',
            fill: palette.bg2,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(8),
            ],
            obscure: true,
            autofocus: true,
            onSubmitted: (_) => _submit(),
          ),
          if (problem != null) ...[
            const SizedBox(height: 8),
            Text(
              problem,
              key: const Key('authorization-problem'),
              style: AppText.label.copyWith(color: AppColors.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.of(context).pop(),
          child: Text(
            'Cancel',
            style: AppText.label.copyWith(color: palette.text2),
          ),
        ),
        AppButton(
          label: _working ? 'Checking…' : 'Authorize',
          color: AppColors.secondary,
          onPressed: _working ? null : _submit,
        ),
      ],
    );
  }
}
