import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/money.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_button.dart';
import '../../widgets/page_body.dart';
import '../../widgets/states.dart';
import 'shift_controller.dart';
import '../../widgets/confirm.dart';
import '../auth/password_session.dart';
import '../../core/providers.dart';

/// The till, waiting for whoever is working it.
///
/// **This is what a till shows when nobody is on it.** It is not a sign-in
/// screen wearing a different hat: the device already knows which shop it is,
/// and the only open question is which cashier has arrived. Four digits at a
/// counter, in front of a queue, is the right shape for that — a password typed
/// there is a password everyone waiting has watched.
///
/// Opening a shift also signs this device in as that person, so from the next
/// tap onwards every sale is recorded against them.
class AccessCodeScreen extends ConsumerStatefulWidget {
  const AccessCodeScreen({
    super.key,
    required this.storeId,
    required this.storeName,
  });

  final String storeId;
  final String storeName;

  @override
  ConsumerState<AccessCodeScreen> createState() => _AccessCodeScreenState();
}

class _AccessCodeScreenState extends ConsumerState<AccessCodeScreen> {
  String _code = '';
  String _float = '';
  bool _askingFloat = false;

  static const _maxCode = 8;

  void _key(String key) {
    setState(() {
      if (_askingFloat) {
        if (key == 'x') {
          _float = _float.isEmpty ? '' : _float.substring(0, _float.length - 1);
        } else if (key == '.') {
          if (!_float.contains('.')) _float += '.';
        } else {
          _float += key;
        }
        return;
      }

      if (key == 'x') {
        _code = _code.isEmpty ? '' : _code.substring(0, _code.length - 1);
      } else if (key != '.' && _code.length < _maxCode) {
        _code += key;
      }
    });
  }

  /// Takes the device back to being unconfigured.
  ///
  /// **Not to a sign-in screen.** This device is a counter, so the gate sends
  /// it straight back to this keypad - signing out here simply landed on the
  /// same screen it left, which is not an escape at all. What somebody is
  /// actually asking for when they reach for this is "this device is set up
  /// wrong", and the answer to that is the setup question.
  ///
  /// Clears the stored session with it: the device may be holding a token that
  /// has run out, and leaving it would follow whoever sets this up next.
  Future<void> _setUpAgain() async {
    final go = await confirmAction(
      context,
      title: 'Unpair or unlink this device?',
      detail:
          'It goes back to asking what kind of device it is and which shop it '
          'belongs to. Any open shift stays open and can be cashed up from '
          'another device.',
      confirmLabel: 'Unpair device',
      destructive: false,
    );
    if (!go || !mounted) return;

    await ref.read(passwordSessionProvider.notifier).signOut();
    if (!mounted) return;
    await ref.read(appConfigProvider.notifier).clearDeviceRole();
  }

  Future<void> _start() async {
    final controller = ref.read(
      shiftControllerProvider(widget.storeId).notifier,
    );
    final ok = await controller.open(
      accessCode: _code,
      openingFloatCents: parseAmountToCents(_float),
    );
    if (!ok && mounted) {
      // Clear the code, keep the float: a wrong code is retyped, and making
      // somebody count the drawer into the app twice is how they stop doing it.
      setState(() {
        _code = '';
        _askingFloat = false;
      });
    }
  }

  /// Whose shift is blocking this one, or null for any other failure.
  ///
  /// Keyed off the server's own code rather than the message text, which is
  /// written for a person and will be reworded.
  String? _occupied(Object? error) {
    if (error is! ApiException) return null;
    if (error.error != 'shift_already_open') return null;

    final open = ref.read(shiftControllerProvider(widget.storeId)).current;
    final who = open?.cashierName;
    return who == null
        ? 'Somebody is still on this till.'
        : '$who is still on this till.';
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final state = ref.watch(shiftControllerProvider(widget.storeId));

    if (state.loading) {
      return Scaffold(backgroundColor: palette.bg, body: const Loading());
    }

    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        child: PageBody(
          maxWidth: 460,
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.storeName,
                textAlign: TextAlign.center,
                style: AppText.label.copyWith(color: palette.text2),
              ),
              const SizedBox(height: 6),
              Text(
                _askingFloat ? 'Cash in the drawer' : 'Enter your code',
                textAlign: TextAlign.center,
                style: AppText.title.copyWith(color: palette.text),
              ),
              const SizedBox(height: 4),
              Text(
                _askingFloat
                    ? 'Count what is in the drawer before you start. It is not '
                          'takings — it is what you should hand back.'
                    : 'The till is free. Type your code to take it.',
                textAlign: TextAlign.center,
                style: AppText.micro.copyWith(color: palette.text2),
              ),
              const SizedBox(height: 18),

              // What has been typed. The code is dots, the float is money —
              // one is a secret in front of a queue and the other is a figure
              // somebody is checking against a handful of notes.
              Container(
                padding: const EdgeInsets.symmetric(vertical: 18),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.bg2,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: _askingFloat
                    ? Text(
                        formatMoney(parseAmountToCents(_float), 'ZAR'),
                        style: AppText.title.copyWith(
                          color: palette.text,
                          fontSize: 34,
                        ),
                      )
                    : _Dots(count: _code.length),
              ),

              // **Two failures that look the same and are not.**
              //
              // A wrong code is the cashier's problem; a till somebody else is
              // still on is not, and it was being reported the same way - as a
              // red line under a keypad, which reads as "your code is wrong"
              // and sends the next person to look for a code that was never
              // going to work. The second one now names who is on the till and
              // offers the only thing that clears it.
              if (_occupied(state.error) case final holder?) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.bg2,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Text(
                        holder,
                        textAlign: TextAlign.center,
                        style: AppText.label.copyWith(color: palette.text),
                      ),
                      const SizedBox(height: 6),
                      // **No cash-up button here, and that is not an
                      // oversight.**
                      //
                      // Closing a shift needs a session, and only the cashier
                      // who opened it or an administrator may do it. This
                      // device has neither: it is showing a keypad precisely
                      // because it holds no credential. The button was offered
                      // anyway and answered 401 - the screen named the problem
                      // and pointed at a door that does not open.
                      //
                      // So it says who can, instead. A dead end with correct
                      // directions beats a button that fails.
                      Text(
                        'Their shift has to be cashed up before this till can '
                        'be taken over. They can do it from another device, '
                        'or an administrator can.',
                        textAlign: TextAlign.center,
                        style: AppText.micro.copyWith(color: palette.text2),
                      ),
                    ],
                  ),
                ),
              ] else if (state.error != null) ...[
                const SizedBox(height: 10),
                Text(
                  state.error is ApiException
                      ? (state.error! as ApiException).displayMessage
                      : 'That did not work. Try again.',
                  textAlign: TextAlign.center,
                  style: AppText.label.copyWith(color: AppColors.error),
                ),
              ],

              const SizedBox(height: 14),
              Expanded(child: _Keypad(onKey: _key)),
              const SizedBox(height: 12),

              if (_askingFloat)
                Row(
                  children: [
                    Expanded(
                      child: AppButton(
                        label: 'Back',
                        color: AppColors.secondary,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        onPressed: () => setState(() => _askingFloat = false),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: AppButton(
                        label: 'Start shift',
                        icon: Icons.login,
                        loading: state.busy,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        onPressed: _start,
                      ),
                    ),
                  ],
                )
              else
                AppButton(
                  label: 'Next',
                  loading: state.busy,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  // Four is the shortest code the server will accept, so
                  // there is nothing to send below it.
                  onPressed: _code.length >= 4
                      ? () => setState(() => _askingFloat = true)
                      : null,
                ),

              // **A way off this screen.**
              //
              // The keypad is the whole app while a till is unattended, and it
              // had no exit: no back, no sign-out, nothing. That is right while
              // the only question is which cashier has arrived - and wrong the
              // moment the answer is "none of these codes work", because the
              // device is then stuck on a screen whose only action cannot
              // succeed. Somebody has to be able to reach a password.
              //
              // Under the primary button rather than beside the keypad: it is
              // the rare answer, and a confirm dialog stands between a stray
              // tap and actually losing this device's setup.
              Center(
                child: TextButton.icon(
                  onPressed: _setUpAgain,
                  icon: Icon(Icons.link_off, size: 16, color: palette.text2),
                  label: Text(
                    'Unpair or unlink device',
                    style: AppText.micro.copyWith(color: palette.text2),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The code, as dots. Length is visible because somebody needs to see their
/// own typing land; the digits are not, because there is a queue behind them.
class _Dots extends StatelessWidget {
  const _Dots({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (count == 0) {
      return Text(
        'Type your code',
        style: AppText.body.copyWith(color: palette.hint),
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Container(
              width: 14,
              height: 14,
              decoration: const BoxDecoration(
                color: AppColors.primary,
                shape: BoxShape.circle,
              ),
            ),
          ),
      ],
    );
  }
}

/// The same keypad the cash screens use: big keys, reachable one-handed.
class _Keypad extends StatelessWidget {
  const _Keypad({required this.onKey});

  final ValueChanged<String> onKey;

  static const _rows = [
    ['1', '2', '3'],
    ['4', '5', '6'],
    ['7', '8', '9'],
    ['.', '0', 'x'],
  ];

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      children: [
        for (final row in _rows)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  for (final key in row) ...[
                    Expanded(
                      child: SizedBox.expand(
                        child: AppButton(
                          onPressed: () => onKey(key),
                          color: AppColors.secondary,
                          padding: EdgeInsets.zero,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              key == 'x' ? '⌫' : key,
                              style: AppText.title.copyWith(
                                color: palette.text,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (key != row.last) const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}
