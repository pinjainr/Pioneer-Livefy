import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:livefy/models/recentEvent/RecentEvent.dart';
import 'package:livefy/models/viewer_credentials/ViewerCredentials.dart';
import 'package:livefy/models/viewer_config/ViewerConfig.dart';

class ApiService {
  static const String baseUrl =
      'https://api.fota.connectx-pioneer.com/api/mobile/dashboard';

  static const String viewerApiBase =
      'https://l2y4ra3u6k.execute-api.ap-south-1.amazonaws.com';
  static const String viewerCredentialsUrl = '$viewerApiBase/viewer-credentials';
  static const String viewerConfigUrl = '$viewerApiBase/viewer-config';

  /// POST viewer-credentials for KVS WebRTC. [camera] must be "front", "cabin", or "rear".
  static Future<ViewerCredentials> fetchViewerCredentials({
    required String deviceId,
    required String camera,
    String? tenantId,
  }) async {
    final response = await http.post(
      Uri.parse(viewerCredentialsUrl),
      headers: {
        if (tenantId != null && tenantId.isNotEmpty) 'tenant-id': tenantId,
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'deviceId': deviceId,
        'camera': camera,
      }),
    );

    if (response.statusCode == 200) {
      final map = jsonDecode(response.body) as Map<String, dynamic>;
      print("map $map");
      return ViewerCredentials.fromJson(map);
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw Exception('Not authorized to view this stream');
    }
    if (response.statusCode >= 500) {
      throw Exception('Server error: ${response.statusCode}');
    }
    throw Exception(
        'Failed to get viewer credentials: ${response.statusCode} - ${response.body}');
  }

  /// POST viewer-config for KVS WebRTC (channel ARN, WSS, ICE servers, credentials).
  /// Backend must return { channelARN, wss, region, iceServers, credentials: { accessKeyId, secretAccessKey, sessionToken, expiration } }.
  static Future<ViewerConfig> fetchViewerConfig({
    required String deviceId,
    required String camera,
    String? tenantId,
  }) async {
    final response = await http.post(
      Uri.parse(viewerConfigUrl),
      headers: {
        if (tenantId != null && tenantId.isNotEmpty) 'tenant-id': tenantId,
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'deviceId': deviceId,
        'camera': camera,
      }),
    );

    if (response.statusCode == 200) {
      final map = jsonDecode(response.body) as Map<String, dynamic>;
      return ViewerConfig.fromJsonWithNestedCredentials(map);
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw Exception('Not authorized to view this stream');
    }
    if (response.statusCode >= 500) {
      throw Exception('Server error: ${response.statusCode}');
    }
    throw Exception(
        'Failed to get viewer config: ${response.statusCode} - ${response.body}');
  }

  static Future<List<dynamic>> getPosts() async {
    final response = await http.get(
      Uri.parse('$baseUrl/posts'),
    );
    // TODO: Handle response
    return [];
  }

  static Future<List<RecentEvent>> fetchRecentEvents({
    required String deviceId,
    required String tenantId,
  }) async {
    final url = '$baseUrl/getAllEventsForDevice/$deviceId';

    final response = await http.get(
      Uri.parse(url),
      headers: {
        'tenant-id': tenantId,
        'Content-Type': 'application/json',
      },
    );

    print('API Response Status: ${response.statusCode}');
    print('API Response Body: ${response.body}');

    if (response.statusCode == 200) {
      try {
        final dynamic decodedBody = jsonDecode(response.body);
        
        // Handle null response
        if (decodedBody == null) {
          print('API returned null response');
          return [];
        }
        
        // Handle if response is not a list
        if (decodedBody is! List) {
          print('API response is not a list: ${decodedBody.runtimeType}');
          return [];
        }
        
        final List<dynamic> jsonList = decodedBody as List<dynamic>;
        
        // Filter out null items and safely parse
        final List<RecentEvent> events = [];
        for (var item in jsonList) {
          if (item != null) {
            try {
              // Ensure item is a Map before parsing
              Map<String, dynamic>? eventMap;
              if (item is Map) {
                eventMap = Map<String, dynamic>.from(item);
              } else {
                print('Skipping non-map item: $item (type: ${item.runtimeType})');
                continue;
              }
              
              if (eventMap != null) {
                events.add(RecentEvent.fromJson(eventMap));
              }
            } catch (e) {
              print('Error parsing event item: $e');
              print('Item data: $item');
            }
          }
        }
        
        return events;
      } catch (e) {
        print('Error decoding JSON: $e');
        throw Exception('Failed to parse API response: $e');
      }
    } else {
      throw Exception(
        'API failed: ${response.statusCode} - ${response.body}',
      );
    }
  }
}