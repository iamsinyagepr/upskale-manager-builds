import 'package:dio/dio.dart';

import '../backend/api_exception.dart';
import '../env.dart';

/// The business a join code names: where its API answers, and what to call it.
class JoinedBusiness {
  const JoinedBusiness({required this.url, required this.businessName});

  final String url;
  final String businessName;
}

/// Pulls a join code out of whatever was typed, scanned, or opened as a link.
///
/// The code is a business's slug (`tiptap`), or `business/instance` for a
/// business running more than one system. It arrives as typed text, as a scan
/// of the console's QR, or as an `upskaledriver://join/<code>` link — one
/// parser for all three, so they all reach the same [JoinClient.resolve].
/// Lowercased, because a slug is, and somebody copying it off a poster may
/// not have noticed.
String? extractJoinCode(String raw) {
  var code = raw.trim();
  if (code.isEmpty) return null;

  final uri = Uri.tryParse(code);
  if (uri != null && uri.scheme == 'upskaledriver') {
    if (uri.host != 'join' || uri.pathSegments.isEmpty) return null;
    code = uri.pathSegments.join('/');
  }

  code = code.toLowerCase().replaceAll(RegExp(r'^/+|/+$'), '');
  return code.isEmpty ? null : code;
}

/// Asks the control plane which tenant a join code names — Upskale Driver's
/// first question, in place of the till's pairing code.
///
/// **No code to spend and nothing to protect.** A pairing code decides what a
/// device becomes, so it is minted for one device and used once. A driver
/// joining decides nothing: they make their own account and apply, and the
/// business approves them or does not. So the code is public, never expires,
/// and this call carries no credential in either direction — see
/// handleResolveDriverJoin in upskale-backend.
class JoinClient {
  Dio get _dio => Dio(
    BaseOptions(
      baseUrl: '${Env.controlPlaneUrl}/v1',
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      headers: {'Content-Type': 'application/json'},
      validateStatus: (_) => true,
    ),
  );

  Future<JoinedBusiness> resolve(String code) async {
    final res = await _dio.post<dynamic>(
      '/driver-join/resolve',
      data: {'code': code},
    );
    if (res.statusCode != 200 || res.data is! Map) {
      throw ApiException.fromResponse(res);
    }
    final body = (res.data as Map).cast<String, dynamic>();
    return JoinedBusiness(
      url: body['instance_url'] as String,
      businessName: body['business_name'] as String,
    );
  }
}
