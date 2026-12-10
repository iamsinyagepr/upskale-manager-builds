import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/backend/api_exception.dart';
import '../../core/control_plane/pairing_client.dart';
import '../../core/providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../widgets/app_input.dart';
import '../auth/auth_scaffold.dart';
import 'device_qr_scan_screen.dart';

/// Point this device at a tenant, using a code its owner reads off
/// upskaleapp — never the owner's own account password.
///
/// **Replaces signing in to Upskale Labs on the device.** That used to be
/// the first question a fresh install asked: type the account email and
/// password that owns the shop, then pick which of its instances this
/// device is for. It worked, but it meant every till, kitchen screen and
/// driver phone ever set up had that account's real credential typed into
/// it once, and the resulting session cached on the device for up to 30
/// days — a full, unscoped session, the same one the web dashboard uses,
/// sitting on hardware that gets handed around a counter.
///
/// A code minted from the dashboard the owner is already signed into avoids
/// that entirely: redeeming it returns nothing but an address, is good for
/// one instance and one use, and expires in minutes if nobody types it in.
/// Nothing account-shaped ever touches this screen or this device.
class DevicePairingScreen extends ConsumerStatefulWidget {
  const DevicePairingScreen({super.key});

  @override
  ConsumerState<DevicePairingScreen> createState() =>
      _DevicePairingScreenState();
}

class _DevicePairingScreenState extends ConsumerState<DevicePairingScreen> {
  final _code = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Deferred to after the first frame: _submit needs a mounted, built
    // widget (it calls setState), and this screen may be the very first
    // thing on screen when the app is opened by a link.
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePendingLink());
  }

  /// A code that arrived via `upskalemanager://pair/<CODE>` while — or
  /// before — this screen was up. Only acted on here: per main.dart, a link
  /// arriving while a device is already configured and working a till never
  /// reaches this provider's readers at all, since nothing on that screen
  /// consumes it.
  void _consumePendingLink() {
    final code = ref.read(pendingPairingCodeProvider);
    if (code == null) return;
    ref.read(pendingPairingCodeProvider.notifier).state = null;
    _code.text = code;
    _submit();
  }

  Future<void> _scanQr() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const DeviceQrScanScreen()),
    );
    if (code == null || !mounted) return;
    _code.text = code;
    await _submit();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final paired = await PairingClient().redeem(_code.text.trim());
      final config = ref.read(appConfigProvider.notifier);
      await config.chooseServer(paired.url, merchantName: paired.businessName);

      // A superuser who decided this device's job at pairing time means it
      // never has to ask locally — see DeviceSetupScreen, which this skips
      // entirely once isConfigured is already true. Cleared rather than left
      // alone when the code carries no role, so a fresh, unscoped re-pair
      // (e.g. via "Change server") never inherits a stale role or store from
      // whatever this device was before.
      if (paired.role != null) {
        await config.setDeviceRole(paired.role!);
        if (paired.storeId != null) {
          await config.setStore(paired.storeId!);
        }
      } else {
        await config.clearDeviceRole();
      }
      // Nothing to navigate to: the gate reads appConfigProvider, which sees
      // the serverChosen the line above just set.
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _explain(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// The server answers every unusable code the same way regardless of
  /// whether it was wrong, expired, or already used — see
  /// handleRedeemPairingCode — so this repeats that rather than guessing
  /// which one it was.
  String _explain(Object error) {
    if (error is ApiException) return error.displayMessage;
    return 'Could not reach the server. Check your connection and try again.';
  }

  Future<void> _useDemo() async {
    await ref.read(appConfigProvider.notifier).setDemoMode(true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Scaffold(
      body: AuthScaffold(
        image: 'assets/configuration.png',
        buttonLabel: 'Continue',
        info:
            'Get this from whoever manages the business account — the '
            'dashboard has an "Add device" button on this instance.',
        loading: _loading,
        onCancelLoading: () => setState(() => _loading = false),
        error: _error,
        onSubmit: _submit,
        fields: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: AppInput(
                  controller: _code,
                  placeholder: 'Pairing code',
                  textInputAction: TextInputAction.go,
                  autofocus: true,
                  inputFormatters: [
                    // The alphabet the control plane generates from — see
                    // pairingCodeAlphabet in upskale-backend — is uppercase
                    // only; matching it here means a code typed in
                    // lowercase still works rather than failing on a
                    // technicality nobody reading it off a screen would
                    // notice.
                    TextInputFormatter.withFunction(
                      (oldValue, newValue) =>
                          newValue.copyWith(text: newValue.text.toUpperCase()),
                    ),
                  ],
                  fill: palette.bg,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 20,
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              const SizedBox(width: 8),
              // Reads the same code off the same QR the dashboard shows next
              // to the text one — see AddDevice in upskaleapp — so scanning
              // is a shortcut onto _submit, not a second way of pairing.
              IconButton(
                onPressed: _scanQr,
                tooltip: 'Scan a QR code',
                icon: Icon(Icons.qr_code_scanner, color: palette.text2),
              ),
            ],
          ),
        ],
        footer: TextButton(
          onPressed: _useDemo,
          child: Text(
            'Try it on demo data instead',
            style: AppText.label.copyWith(color: palette.text2),
          ),
        ),
      ),
    );
  }
}
