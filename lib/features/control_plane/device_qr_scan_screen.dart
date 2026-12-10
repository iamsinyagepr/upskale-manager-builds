import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/control_plane/pairing_client.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';

/// A full-screen camera scan for a pairing QR code, or a driver's join code.
///
/// Pops with the extracted code once one is recognised — by [parse], which
/// is the same parser the incoming-link handler in main.dart uses
/// ([extractPairingCode] by default; Upskale Driver's join screen passes
/// extractJoinCode) — so each screen has exactly one place that turns a code
/// into an address, however it arrived.
class DeviceQrScanScreen extends StatefulWidget {
  const DeviceQrScanScreen({
    super.key,
    this.parse = extractPairingCode,
    this.title = 'Scan pairing code',
  });

  final String? Function(String raw) parse;
  final String title;

  @override
  State<DeviceQrScanScreen> createState() => _DeviceQrScanScreenState();
}

class _DeviceQrScanScreenState extends State<DeviceQrScanScreen> {
  final _controller = MobileScannerController();
  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    // The first usable code wins; every frame after it is ignored rather
    // than popping this screen a second time with a stale Navigator.
    if (_handled) return;

    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null) continue;
      final code = widget.parse(raw);
      if (code != null) {
        _handled = true;
        Navigator.of(context).pop(code);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 40, left: 24, right: 24),
              child: Text(
                'Point the camera at the QR code shown on the dashboard.',
                textAlign: TextAlign.center,
                style: AppText.body.copyWith(color: Colors.white),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: AppColors.primary,
        onPressed: () => _controller.toggleTorch(),
        child: const Icon(Icons.flash_on),
      ),
    );
  }
}
