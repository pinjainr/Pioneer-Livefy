/// Full viewer config for KVS WebRTC (channel ARN, WSS endpoint, ICE servers, STS credentials).
/// Backend endpoint should return this so the app can connect as VIEWER without calling KVS control plane.
class ViewerConfig {
  final String channelARN;
  final String wssEndpoint;
  final String region;
  final List<Map<String, dynamic>> iceServers;
  final String accessKeyId;
  final String secretAccessKey;
  final String sessionToken;
  final String expiration;

  ViewerConfig({
    required this.channelARN,
    required this.wssEndpoint,
    required this.region,
    required this.iceServers,
    required this.accessKeyId,
    required this.secretAccessKey,
    required this.sessionToken,
    required this.expiration,
  });

  factory ViewerConfig.fromJson(Map<String, dynamic> json) {
    final List<dynamic> raw = json['iceServers'] as List<dynamic>? ?? [];
    final iceServers = raw
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();
    return ViewerConfig(
      channelARN: json['channelARN'] as String? ?? '',
      wssEndpoint: json['wss'] as String? ?? json['wssEndpoint'] as String? ?? '',
      region: json['region'] as String? ?? 'ap-south-1',
      iceServers: iceServers,
      accessKeyId: json['accessKeyId'] as String? ?? '',
      secretAccessKey: json['secretAccessKey'] as String? ?? '',
      sessionToken: json['sessionToken'] as String? ?? '',
      expiration: json['expiration'] as String? ?? '',
    );
  }

  /// Build from viewer-credentials response + backend viewer-config response.
  /// If backend returns credentials inside a nested object:
  factory ViewerConfig.fromJsonWithNestedCredentials(Map<String, dynamic> json) {
    final creds = json['credentials'] as Map<String, dynamic>?;
    final List<dynamic> raw = json['iceServers'] as List<dynamic>? ?? [];
    final iceServers = raw
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();
    return ViewerConfig(
      channelARN: json['channelARN'] as String? ?? '',
      wssEndpoint: json['wss'] as String? ?? json['wssEndpoint'] as String? ?? '',
      region: json['region'] as String? ?? 'ap-south-1',
      iceServers: iceServers,
      accessKeyId: (creds?['accessKeyId'] ?? json['accessKeyId']) as String? ?? '',
      secretAccessKey: (creds?['secretAccessKey'] ?? json['secretAccessKey']) as String? ?? '',
      sessionToken: (creds?['sessionToken'] ?? json['sessionToken']) as String? ?? '',
      expiration: (creds?['expiration'] ?? json['expiration']) as String? ?? '',
    );
  }
}
