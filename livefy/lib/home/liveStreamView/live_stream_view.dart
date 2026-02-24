import 'package:flutter/material.dart';
import 'package:livefy/models/viewer_config/ViewerConfig.dart';
import 'kvs_stream_viewer.dart';

/// Live stream view: shows KVS WebRTC viewer (Steps 2–6) when [viewerConfig] is provided.
class LiveStreamView extends StatelessWidget {
  final ViewerConfig viewerConfig;
  final VoidCallback toggleCameraCallback;
  /// Label shown in fullscreen title bar (e.g. "Front Camera").
  final String cameraLabel;

  const LiveStreamView({
    super.key,
    required this.viewerConfig,
    required this.toggleCameraCallback,
    this.cameraLabel = 'Camera',
  });

  @override
  Widget build(BuildContext context) {
    return KvsStreamViewer(
      config: viewerConfig,
      toggleCameraCallback: toggleCameraCallback,
      cameraLabel: cameraLabel,
    );
  }
}