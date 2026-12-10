import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/api_exception.dart';
import '../../../core/control_plane/join_client.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart' show AppPalette;
import '../../../core/theme/app_text.dart';
import '../../../widgets/app_input.dart';
import '../../auth/auth_scaffold.dart';
import '../../control_plane/device_qr_scan_screen.dart';

/// Upskale Driver's first question: which business do you drive for?
///
/// **In place of the till's pairing code, and deliberately unlike it.** A till
/// is a fixture the owner sets up, so its code is minted for it and spent. A
/// driver's phone is their own, and nobody at the business has to be present
/// for them to start: the business puts its code on a notice board (the
/// console's Drivers page shows it, with a QR and a link), the driver types or
/// scans it, makes an account and applies. Approving them is the gate — see
/// DriverApplicationScreen — so the code can be public.
class DriverJoinScreen extends ConsumerStatefulWidget {
  const DriverJoinScreen({super.key});

  @override
  ConsumerState<DriverJoinScreen> createState() => _DriverJoinScreenState();
}

class _DriverJoinScreenState extends ConsumerState<DriverJoinScreen> {
  final _code = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // After the first frame: _submit calls setState, and the app may have
    // been opened by an upskaledriver://join link straight onto this screen.
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePendingLink());
  }

  void _consumePendingLink() {
    final code = ref.read(pendingJoinCodeProvider);
    if (code == null) return;
    ref.read(pendingJoinCodeProvider.notifier).state = null;
    _code.text = code;
    _submit();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _scanQr() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const DeviceQrScanScreen(
          parse: extractJoinCode,
          title: 'Scan join code',
        ),
      ),
    );
    if (code == null || !mounted) return;
    _code.text = code;
    await _submit();
  }

  Future<void> _submit() async {
    final code = extractJoinCode(_code.text);
    if (code == null) {
      setState(() => _error = 'Enter the code the business gave you.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final business = await JoinClient().resolve(code);
      await ref
          .read(appConfigProvider.notifier)
          .chooseServer(business.url, merchantName: business.businessName);
      // Pushed from the sign-in screen as "Change business": go back to it,
      // now pointed somewhere else. As the gate's own first screen there is
      // nothing to pop, and the gate moves on by itself.
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error is ApiException ? error.displayMessage : 'Could not reach the server. Check your connection and try again.',
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Scaffold(
      body: AuthScaffold(
        image: 'assets/configuration.png',
        buttonLabel: 'Continue',
        info:
            'Which business do you drive for? Type the code they gave you, '
            'or scan it.',
        loading: _loading,
        onCancelLoading: () => setState(() => _loading = false),
        onBack: Navigator.of(context).canPop()
            ? () => Navigator.of(context).pop()
            : null,
        error: _error,
        onSubmit: _submit,
        fields: [
          Row(
            children: [
              Expanded(
                child: AppInput(
                  controller: _code,
                  placeholder: 'Business code',
                  textInputAction: TextInputAction.go,
                  autofocus: true,
                  fill: palette.bg,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 20,
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: _scanQr,
                tooltip: 'Scan a QR code',
                icon: Icon(Icons.qr_code_scanner, color: palette.text2),
              ),
            ],
          ),
        ],
        footer: Navigator.of(context).canPop()
            ? null
            : TextButton(
                onPressed: () =>
                    ref.read(appConfigProvider.notifier).setDemoMode(true),
                child: Text(
                  'Try it on demo data instead',
                  style: AppText.label.copyWith(color: palette.text2),
                ),
              ),
      ),
    );
  }
}
