import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:livefy/models/viewer_config/ViewerConfig.dart';
import '../../streaming_screen.dart';
import '../liveStreamView/live_stream_view.dart';
import '../../services/apiService/ApiService.dart';

class LiveMonitoringSection extends StatefulWidget {
  final String deviceId;
  final String? tenantId;

  const LiveMonitoringSection({
    super.key,
    required this.deviceId,
    this.tenantId,
  });

  @override
  State<LiveMonitoringSection> createState() => _LiveMonitoringSectionState();
}

class _LiveMonitoringSectionState extends State<LiveMonitoringSection> {
  bool isPlaying = false;
  bool isFront = true;
  bool _loadingCredentials = false;
  String? _credentialsError;

  ViewerConfig? _viewerConfig;
  String get _camera => isFront ? 'front' : 'cabin';

  /// Fetches viewer config (Steps 1–3: credentials + channel ARN, WSS, ICE) and starts KVS viewer.
  Future<void> _fetchViewerConfigAndPlay() async {
    setState(() {
      _loadingCredentials = true;
      _credentialsError = null;
    });
    try {
      _viewerConfig = await ApiService.fetchViewerConfig(
        deviceId: widget.deviceId,
        camera: _camera,
        tenantId: widget.tenantId,
      );
      if (!mounted) return;
      setState(() {
        isPlaying = true;
        _loadingCredentials = false;
        _credentialsError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingCredentials = false;
        _credentialsError = e.toString();
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$_credentialsError')),
        );
      }
    }
  }

  void toggleCamera() {
    setState(() {
      isFront = !isFront;
    });
    if (isPlaying) {
      _fetchViewerConfigAndPlay();
    }
  }

  void togglePlay() {
    if (isPlaying) {
      setState(() => isPlaying = false);
      return;
    }
    _fetchViewerConfigAndPlay();
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final safeAreaTop = MediaQuery.of(context).padding.top;
    final appBarHeight = AppBar().preferredSize.height;
    final availableHeight = screenHeight - safeAreaTop - appBarHeight;
    final sectionHeight = availableHeight * 0.25;

    Widget content;
    if (_loadingCredentials) {
      content = const Center(child: CircularProgressIndicator());
    } else if (isPlaying && _viewerConfig != null) {
      content = LiveStreamView(
        viewerConfig: _viewerConfig!,
        toggleCameraCallback: toggleCamera,
      );
    } else {
      content = LiveMonitoringSectionCard(onTapStream: togglePlay);
    }

    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => const StreamingScreen(),
          ),
        );
      },
      child: Container(
        height: sectionHeight,
        child: Center(child: content),
      ),
    );
  }
}

class LiveMonitoringSectionCard extends StatelessWidget {
  final VoidCallback onTapStream;

  const LiveMonitoringSectionCard({
    super.key,
    required this.onTapStream
  });

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final safeAreaTop = MediaQuery.of(context).padding.top;
    final appBarHeight = AppBar().preferredSize.height;
    final availableHeight = screenHeight - safeAreaTop - appBarHeight;
    final sectionHeight = availableHeight * 0.25;
    final l10n = AppLocalizations.of(context)!;

    return GestureDetector(
      onTap: onTapStream,
      child: Container(
        height: sectionHeight,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  SvgPicture.asset("assets/svgs/play.svg", width: 88, height: 90,)
                ],
              ),
              const SizedBox(height: 16),
              Text(l10n.startLiveMonitoring,
                style: TextStyle(
                  color: Colors.black,
                  fontSize: 16,
                ),
              ),
            ]),
        ),
      ),
    );
  }
}
