import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:aws_common/aws_common.dart';
import 'package:aws_signature_v4/aws_signature_v4.dart';
import 'package:livefy/models/recentEvent/RecentEvent.dart';
import 'package:livefy/models/viewer_credentials/ViewerCredentials.dart';
import 'package:livefy/models/viewer_config/ViewerConfig.dart';

/// Handles all API calls:
///   - Your backend  →  /viewer-credentials          (Step 1)
///   - AWS KVS APIs  →  DescribeSignalingChannel,
///                       GetSignalingChannelEndpoint,
///                       GetIceServerConfig           (Steps 2a, 2b, 2c)
///
/// ViewerConfig is built LOCALLY from the above.
/// There is NO /viewer-config backend endpoint — that was invalid.
class ApiService {
  // ─── Your backend ────────────────────────────────────────────────────────

  static const String _dashboardBase =
      'https://api.fota.connectx-pioneer.com/api/mobile/dashboard';

  static const String _viewerApiBase =
      'https://l2y4ra3u6k.execute-api.ap-south-1.amazonaws.com';

  static const String _viewerCredentialsUrl =
      '$_viewerApiBase/viewer-credentials';

  // ─── AWS config ──────────────────────────────────────────────────────────

  /// Must match the region where KVS channels are created (from the doc).
  static const String _region = 'ap-south-1';

  /// KVS control-plane for DescribeSignalingChannel + GetSignalingChannelEndpoint.
  static const String _kvsControlPlane =
      'https://kinesisvideo.$_region.amazonaws.com';

  static const Duration _kTimeout = Duration(seconds: 15);

  // ═══════════════════════════════════════════════════════════════════════
  // PUBLIC API
  // ═══════════════════════════════════════════════════════════════════════

  /// Step 1 ─ POST /viewer-credentials on your backend.
  /// Returns temporary STS credentials (valid 15 min per doc).
  static Future<ViewerCredentials> fetchViewerCredentials({
    required String deviceId,
    required String camera,
    String? tenantId,
  }) async {
    final response = await http
        .post(
          Uri.parse(_viewerCredentialsUrl),
          headers: {
            'Content-Type': 'application/json',
            if (tenantId != null && tenantId.isNotEmpty)
              'tenant-id': tenantId,
          },
          body: jsonEncode({'deviceId': deviceId, 'camera': camera}),
        )
        .timeout(
          _kTimeout,
          onTimeout: () =>
              throw Exception('viewer-credentials request timed out'),
        );

    if (response.statusCode == 200) {
      print("fetchViewerCredentials response.body ${response.body}");
      return ViewerCredentials.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw Exception('Not authorized to view this stream');
    }
    if (response.statusCode >= 500) {
      throw Exception('Server error: ${response.statusCode}');
    }
    throw Exception(
        'viewer-credentials failed: ${response.statusCode} ${response.body}');
  }

  /// Steps 1–3 ─ Get STS credentials from your backend, then sign and call
  /// the three KVS control-plane APIs to collect everything needed for WebRTC,
  /// then assemble [ViewerConfig] entirely on device.
  ///
  /// Channel name convention (from integration doc, section 3):
  ///   channel-{deviceId}-{camera}
  static Future<ViewerConfig> fetchViewerConfig({
    required String deviceId,
    required String camera,
    String? tenantId,
  }) async {
    // ── Step 1: STS credentials from your backend ─────────────────────────
    final creds = await fetchViewerCredentials(
      deviceId: deviceId,
      camera: camera,
      tenantId: tenantId,
    );

    // Channel name = doc section 3 convention
    final channelName = 'channel-$deviceId-$camera';

    // Create AWS session using the STS credentials.
    // AWSSigV4Signer automatically injects X-Amz-Security-Token (session
    // token) which is mandatory when using AssumeRole / STS credentials.
    final signer = AWSSigV4Signer(
      credentialsProvider: AWSCredentialsProvider(
        AWSCredentials(
          creds.accessKeyId,
          creds.secretAccessKey,
          creds.sessionToken, // required for STS — without this KVS returns 403
        ),
      ),
    );

    // ── Step 2a: DescribeSignalingChannel → channelARN ────────────────────
    final channelARN = await _describeSignalingChannel(
      channelName: channelName,
      signer: signer,
    );

    // ── Step 2b: GetSignalingChannelEndpoint → WSS + HTTPS endpoints ──────
    final endpoints = await _getSignalingChannelEndpoint(
      channelARN: channelARN,
      signer: signer,
    );
    final wssEndpoint  = endpoints['WSS']!;
    final httpsEndpoint = endpoints['HTTPS']!;


    // ── Step 2c: GetIceServerConfig → ICE server list ─────────────────────
    // Called on the HTTPS endpoint from Step 2b, not the control-plane URL.
    final iceServers = await _getIceServerConfig(
      channelARN: channelARN,
      httpsEndpoint: httpsEndpoint,
      signer: signer,
    );

    // ── Step 3: build ViewerConfig locally ────────────────────────────────
    return ViewerConfig(
      channelARN: channelARN,
      wssEndpoint: wssEndpoint,
      region: _region,
      iceServers: iceServers,
      accessKeyId: creds.accessKeyId,
      secretAccessKey: creds.secretAccessKey,
      sessionToken: creds.sessionToken,
      expiration: creds.expiration,
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // KVS CONTROL-PLANE HELPERS (private)
  // ═══════════════════════════════════════════════════════════════════════

  /// POST /describeSignalingChannel → channelARN.
  static Future<String> _describeSignalingChannel({
    required String channelName,
    required AWSSigV4Signer signer,
  }) async {
    final response = await _signedPost(
      uri: Uri.parse('$_kvsControlPlane/describeSignalingChannel'),
      body: jsonEncode({'ChannelName': channelName}),
      signer: signer,
    );
    _assertOk(response, 'DescribeSignalingChannel');

    final map = jsonDecode(response.body) as Map<String, dynamic>;
    return (map['ChannelInfo'] as Map<String, dynamic>)['ChannelARN'] as String;
  }

  /// POST /getSignalingChannelEndpoint → { 'WSS': url, 'HTTPS': url }.
  static Future<Map<String, String>> _getSignalingChannelEndpoint({
    required String channelARN,
    required AWSSigV4Signer signer,
  }) async {
    final response = await _signedPost(
      uri: Uri.parse('$_kvsControlPlane/getSignalingChannelEndpoint'),
      body: jsonEncode({
        'ChannelARN': channelARN,
        'SingleMasterChannelEndpointConfiguration': {
          'Protocols': ['WSS', 'HTTPS'],
          'Role': 'VIEWER',        // must be VIEWER per doc section 3
        },
      }),
      signer: signer,
    );
    _assertOk(response, 'GetSignalingChannelEndpoint');

    final map  = jsonDecode(response.body) as Map<String, dynamic>;
    final list = map['ResourceEndpointList'] as List<dynamic>;

    final result = <String, String>{};
    for (final entry in list) {
      final e = entry as Map<String, dynamic>;
      result[e['Protocol'] as String] = e['ResourceEndpoint'] as String;
    }

    if (!result.containsKey('WSS')) {
      throw Exception('KVS did not return a WSS endpoint');
    }
    if (!result.containsKey('HTTPS')) {
      throw Exception('KVS did not return an HTTPS endpoint');
    }
    return result;
  }

  /// POST {httpsEndpoint}/v1/get-ice-server-config → ICE server list.
  ///
  /// Returns entries in the format flutter_webrtc expects:
  ///   [{ 'urls': [...], 'username': '...', 'credential': '...' }]
  static Future<List<Map<String, dynamic>>> _getIceServerConfig({
    required String channelARN,
    required String httpsEndpoint, // channel-specific host from Step 2b
    required AWSSigV4Signer signer,
  }) async {
    final response = await _signedPost(
      uri: Uri.parse('$httpsEndpoint/v1/get-ice-server-config'),
      body: jsonEncode({
        'ChannelARN': channelARN,
        'Service': 'TURN',
      }),
      signer: signer,
    );
    _assertOk(response, 'GetIceServerConfig');

    final map     = jsonDecode(response.body) as Map<String, dynamic>;
    final servers = map['IceServerList'] as List<dynamic>;

    // Map KVS ICE format → RTCIceServer format for createPeerConnection()
    return servers.map((s) {
      final e = s as Map<String, dynamic>;
      return <String, dynamic>{
        'urls':       e['Uris'],      // List<String>  turn:/stun: URIs
        'username':   e['Username'],
        'credential': e['Password'],
      };
    }).toList();
  }

  // ═══════════════════════════════════════════════════════════════════════
  // AWS SIGNATURE V4 SIGNING
  // ═══════════════════════════════════════════════════════════════════════

  /// Signs an HTTP POST with AWS Signature V4 and sends it.
  ///
  /// The signer is already bound to the STS credentials. It adds:
  ///   Authorization, X-Amz-Date, X-Amz-Security-Token headers.
  static Future<http.Response> _signedPost({
    required Uri uri,
    required String body,
    required AWSSigV4Signer signer,
  }) async {
    final scope = AWSCredentialScope.raw(
      region: _region,
      service: 'kinesisvideo',
    );

    final request = AWSHttpRequest.post(
      uri,
      headers: const {'Content-Type': 'application/json'},
      body: utf8.encode(body),
    );

    final signed        = await signer.sign(request, credentialScope: scope);
    final signedHeaders = await signed.headers;

    return http
        .post(
          uri,
          headers: {
            ...signedHeaders,
            'Content-Type': 'application/json',
          },
          body: body,
        )
        .timeout(
          _kTimeout,
          onTimeout: () =>
              throw Exception('KVS request timed out: $uri'),
        );
  }

  /// Throws a clear exception for any non-200 KVS response.
  static void _assertOk(http.Response response, String api) {
    if (response.statusCode == 200) return;
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw Exception(
          '$api: access denied (${response.statusCode}). '
          'Check IAM policy on the kvs-mobile-viewer-role.');
    }
    throw Exception('$api failed: ${response.statusCode} — ${response.body}');
  }

  // ═══════════════════════════════════════════════════════════════════════
  // OTHER ENDPOINTS (unchanged)
  // ═══════════════════════════════════════════════════════════════════════

  static Future<List<RecentEvent>> fetchRecentEvents({
    required String deviceId,
    required String tenantId,
  }) async {
    final response = await http.get(
      Uri.parse('$_dashboardBase/getAllEventsForDevice/$deviceId'),
      headers: {'tenant-id': tenantId, 'Content-Type': 'application/json'},
    );

    if (response.statusCode == 200) {
      try {
        final dynamic decoded = jsonDecode(response.body);
        if (decoded == null || decoded is! List) return [];
        final events = <RecentEvent>[];
        for (final item in decoded) {
          if (item == null || item is! Map) continue;
          try {
            events.add(
                RecentEvent.fromJson(Map<String, dynamic>.from(item)));
          } catch (_) {}
        }
        return events;
      } catch (e) {
        throw Exception('Failed to parse recent events: $e');
      }
    }
    throw Exception(
        'fetchRecentEvents failed: ${response.statusCode} — ${response.body}');
  }
}