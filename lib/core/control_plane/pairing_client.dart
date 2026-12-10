import 'package:dio/dio.dart';

import '../backend/api_exception.dart';
import '../config/app_config.dart';
import '../env.dart';

/// What a redeemed pairing code names — enough to point this device at a
/// tenant, and — when a superuser decided one at pairing time — what the
/// device is for and which store, so it never has to ask locally.
///
/// Replaces [AvailableServer] and the account-wide server list it came from:
/// a code names exactly one instance, so there is nothing left to pick from.
class PairedInstance {
  const PairedInstance({
    required this.url,
    required this.businessName,
    this.role,
    this.storeId,
  });

  final String url;
  final String businessName;

  /// Null for a code minted before this existed, or one deliberately left
  /// unscoped — the device falls back to asking locally via
  /// DeviceSetupScreen in that case, exactly as it always has.
  final DeviceRole? role;

  /// Set only alongside a [role] that needs one (counter, kitchen).
  final String? storeId;
}

/// Exchanges a short-lived, single-use code — minted from upskaleapp by
/// somebody already signed in to the account that owns this shop — for the
/// instance it names.
///
/// **No token, in either direction.** Unlike the Upskale Labs sign-in this
/// replaces, redeeming a code needs no Authorization header to call, and the
/// response carries nothing an account session would — see
/// handleRedeemPairingCode on the control plane. The device never sees, and
/// never caches, anything that could reach the owner's other businesses.
/// Pulls a pairing code out of whatever a QR scan or an incoming
/// `upskalemanager://pair/<CODE>` link handed over.
///
/// One function for both, so the scanner and the deep-link handler feed the
/// exact same manual-entry path — see device_pairing_screen.dart. A raw scan
/// is either the bare 8-character code (see pairingCodeLength on the control
/// plane) or the link text itself, so this tries a URI parse first and falls
/// back to treating the whole string as the code.
String? extractPairingCode(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final uri = Uri.tryParse(trimmed);
  if (uri != null && uri.scheme == 'upskalemanager' && uri.host == 'pair') {
    if (uri.pathSegments.isEmpty) return null;
    return uri.pathSegments.first.toUpperCase();
  }

  return trimmed.toUpperCase();
}

class PairingClient {
  Dio get _dio => Dio(
    BaseOptions(
      baseUrl: '${Env.controlPlaneUrl}/v1',
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      headers: {'Content-Type': 'application/json'},
      validateStatus: (_) => true,
    ),
  );

  Future<PairedInstance> redeem(String code) async {
    final res = await _dio.post<dynamic>(
      '/pairing-codes/redeem',
      data: {'code': code},
    );
    if (res.statusCode != 200 || res.data is! Map) {
      throw ApiException.fromResponse(res);
    }

    final body = (res.data as Map).cast<String, dynamic>();
    return PairedInstance(
      url: body['instance_url'] as String,
      businessName: body['business_name'] as String,
      role: DeviceRole.parse(body['role'] as String?),
      storeId: body['store_id'] as String?,
    );
  }
}
