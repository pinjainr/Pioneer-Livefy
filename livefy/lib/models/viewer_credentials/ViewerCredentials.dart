/// STS credentials returned by the viewer-credentials API for KVS WebRTC.
class ViewerCredentials {
  final String accessKeyId;
  final String secretAccessKey;
  final String sessionToken;
  final String expiration;

  ViewerCredentials({
    required this.accessKeyId,
    required this.secretAccessKey,
    required this.sessionToken,
    required this.expiration,
  });

  factory ViewerCredentials.fromJson(Map<String, dynamic> json) {
    return ViewerCredentials(
      accessKeyId: json['accessKeyId'] as String? ?? '',
      secretAccessKey: json['secretAccessKey'] as String? ?? '',
      sessionToken: json['sessionToken'] as String? ?? '',
      expiration: json['expiration'] as String? ?? '',
    );
  }
}
