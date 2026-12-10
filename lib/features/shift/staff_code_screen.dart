import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/offline_code_cache.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../models/shift.dart';
import '../../widgets/app_button.dart';
import '../../widgets/confirm.dart';
import '../../widgets/page_body.dart';
import '../auth/password_session.dart';
import '../../core/security/hardening.dart';

/// A code, for a device that has no drawer.
///
/// **The till's keypad without the till.** A kitchen screen is a fixture in the
/// same way a counter is - it belongs to a room and is used by whoever is on
/// shift - so it should ask for four digits rather than an email, for exactly
/// the reason the counter does. What it must not do is open a shift: a shop has
/// one open shift at a time, and a kitchen taking that slot would tell the next
/// cashier somebody was already on a till they cannot see.
///
/// So this is deliberately not AccessCodeScreen with a flag. That screen counts
/// a float, offers a cash-up and polls for a handover, and none of those mean
/// anything here.
class StaffCodeScreen extends ConsumerStatefulWidget {
  const StaffCodeScreen({
    super.key,
    required this.storeId,
    required this.title,
    required this.detail,
  });

  final String storeId;

  /// What this device is, so somebody walking up knows what they are unlocking.
  final String title;
  final String detail;

  @override
  ConsumerState<StaffCodeScreen> createState() => _StaffCodeScreenState();
}

class _StaffCodeScreenState extends ConsumerState<StaffCodeScreen> {
  String _code = '';
  bool _busy = false;
  String? _problem;

  static const _maxCode = 8;

  void _key(String key) {
    setState(() {
      if (key == 'x') {
        _code = _code.isEmpty ? '' : _code.substring(0, _code.length - 1);
      } else if (key != '.' && _code.length < _maxCode) {
        _code += key;
      }
    });
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final code = _code;
    final cache = OfflineCodeCache.of(ref.read(sharedPreferencesProvider), ref.read(secretStoreProvider), ref.read(appConfigProvider).baseUrl);

    try {
      final session = await ref
          .read(backendProvider)
          .staffSession(widget.storeId, accessCode: code);

      await cache.remember(widget.storeId, code, session);
      ref.read(offlineAdoptedProvider.notifier).state = false;
      await _adopt(session);
      // The gate rebuilds on the session and takes it from here.
    } on ApiException catch (e) {
      // A code that worked here before is replayed rather than refused —
      // see OfflineCodeCache. Only for a connectivity-shaped failure: a
      // code the server actively rejected (wrong, expired, locked out) must
      // still be refused even if it once worked.
      if (e.isTransient) {
        final cached = cache.find(widget.storeId, code);
        if (cached != null) {
          ref.read(offlineAdoptedProvider.notifier).state = true;
          await _adopt(cached);
          return;
        }
      }

      if (!mounted) return;
      setState(() {
        _busy = false;
        _code = '';
        // The server's own words: it distinguishes a wrong code from a keypad
        // that is cooling off, and both are things the person standing here
        // needs to be told apart.
        _problem = e.displayMessage;
      });
    }
  }

  /// Takes the device back to being unconfigured.
  ///
  /// Always confirmed first — a stray tap here should not be able to unpair
  /// a device that is otherwise working fine. Clears the stored session with
  /// it: the device may be holding a token that has run out, and leaving it
  /// would follow whoever sets this up next.
  Future<void> _setUpAgain() async {
    final go = await confirmAction(
      context,
      title: 'Unpair or unlink this device?',
      detail:
          'It goes back to asking what kind of device it is and which shop '
          'it belongs to.',
      confirmLabel: 'Unpair device',
      destructive: false,
    );
    if (!go || !mounted) return;

    await ref.read(passwordSessionProvider.notifier).signOut();
    if (!mounted) return;
    await ref.read(appConfigProvider.notifier).clearDeviceRole();
  }

  Future<void> _adopt(StaffSession session) => ref
      .read(passwordSessionProvider.notifier)
      .adopt(
        token: session.token,
        expiresAt: session.expiresAt,
        userId: session.userId,
        displayName: session.name.isEmpty ? null : session.name,
      );

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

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
                widget.title,
                textAlign: TextAlign.center,
                style: AppText.title.copyWith(color: palette.text),
              ),
              const SizedBox(height: 4),
              Text(
                widget.detail,
                textAlign: TextAlign.center,
                style: AppText.micro.copyWith(color: palette.text2),
              ),
              const SizedBox(height: 18),

              Container(
                padding: const EdgeInsets.symmetric(vertical: 18),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.bg2,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: _Dots(count: _code.length),
              ),

              if (_problem != null) ...[
                const SizedBox(height: 10),
                Text(
                  _problem!,
                  textAlign: TextAlign.center,
                  style: AppText.label.copyWith(color: AppColors.error),
                ),
              ],

              const SizedBox(height: 14),
              Expanded(child: _Keypad(onKey: _key)),
              const SizedBox(height: 12),
              AppButton(
                label: 'Start',
                icon: Icons.login,
                loading: _busy,
                padding: const EdgeInsets.symmetric(vertical: 15),
                // Four is the shortest the server accepts, so there is nothing
                // to send below it.
                onPressed: _code.length >= 4 && !_busy ? _start : null,
              ),

              // The same escape the till has, for the same reason: a device
              // whose codes have all stopped working must be able to reach a
              // password rather than sit on a dead keypad. Under the primary
              // button rather than beside the keypad: it is the rare answer,
              // and a confirm dialog stands between a stray tap and actually
              // losing this device's setup.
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

/// What has been typed, as dots. A code entered in a kitchen is entered in
/// front of whoever else is in it.
class _Dots extends StatelessWidget {
  const _Dots({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (count == 0) {
      return Text(
        'Your code',
        style: AppText.body.copyWith(color: palette.hint),
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Container(
              height: 14,
              width: 14,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.primary,
              ),
            ),
          ),
      ],
    );
  }
}

class _Keypad extends StatelessWidget {
  const _Keypad({required this.onKey});

  final ValueChanged<String> onKey;

  static const _keys = [
    ['1', '2', '3'],
    ['4', '5', '6'],
    ['7', '8', '9'],
    ['', '0', 'x'],
  ];

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Column(
      children: [
        for (final row in _keys)
          Expanded(
            child: Row(
              children: [
                for (final key in row)
                  Expanded(
                    child: key.isEmpty
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.all(5),
                            child: InkWell(
                              onTap: () => onKey(key),
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: palette.card,
                                  border: palette.edge,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: key == 'x'
                                    ? Icon(
                                        Icons.backspace_outlined,
                                        color: palette.text2,
                                      )
                                    : Text(
                                        key,
                                        style: AppText.title.copyWith(
                                          color: palette.text,
                                          fontSize: 26,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
