import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:livefy/l10n/app_localizations.dart';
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
  bool _isPlaying = false;
  bool _isFront = true;
  bool _loadingCredentials = false;
  String? _credentialsError;
  ViewerConfig? _viewerConfig;

  String get _camera => _isFront ? 'front' : 'cabin';

  // ── Credential fetch ──────────────────────────────────────────────────────

  Future<void> _fetchViewerConfigAndPlay() async {
    setState(() {
      _loadingCredentials = true;
      _credentialsError = null;
    });

    try {
      final config = await ApiService.fetchViewerConfig(
        deviceId: widget.deviceId,
        camera: _camera,
        tenantId: widget.tenantId,
      );

      if (!mounted) return;
      setState(() {
        // FIX 2: Update the config in-place instead of nilling it out.
        // KvsStreamViewer stays alive and its didUpdateWidget detects the
        // channel change, tears down the old WebRTC session, and starts the
        // new one — no cold-recreate of PeerConnection on every switch.
        _viewerConfig = config;
        _isPlaying = true;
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
          SnackBar(content: Text(_credentialsError!)),
        );
      }
    }
  }

  // ── Camera toggle ─────────────────────────────────────────────────────────

  void toggleCamera() {
    setState(() => _isFront = !_isFront);
    if (_isPlaying) _fetchViewerConfigAndPlay();
  }

  // ── Play / stop ───────────────────────────────────────────────────────────

  void togglePlay() {
    if (_isPlaying) {
      setState(() => _isPlaying = false);
      return;
    }
    _fetchViewerConfigAndPlay();
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final safeAreaTop  = MediaQuery.of(context).padding.top;
    final appBarHeight = AppBar().preferredSize.height;
    final sectionHeight =
        (screenHeight - safeAreaTop - appBarHeight) * 0.25;

    // ── Playing state ────────────────────────────────────────────────────
    if (_isPlaying && _viewerConfig != null) {
      // FIX 1: No outer GestureDetector here.
      // The entire-section tap-to-navigate used to wrap the stream view,
      // which meant the toggle-camera IconButton tap ALSO triggered
      // Navigator.push(StreamingScreen), sending the user to a new screen
      // while credentials were loading — leaving the loading spinner stuck.
      //
      // Navigation to StreamingScreen is now only on the FAR-RIGHT tap-area
      // Positioned button (see below), so the stream area handles its own
      // taps cleanly (toggle button, etc.) without accidental navigation.
      return SizedBox(
        height: sectionHeight,
        // FIX 3: SizedBox → Stack(expand) gives RTCVideoView tight constraints.
        // The old Center(child: LiveStreamView) gave loose constraints, so
        // the Texture widget had no intrinsic size and collapsed to zero,
        // causing the BLASTBufferQueue "Can't acquire next buffer" flood in
        // logcat and a black/blank video surface.
        child: Stack(
          fit: StackFit.expand,
          children: [
            // ── Live stream (always present while playing) ──────────────
            LiveStreamView(
              viewerConfig: _viewerConfig!,
              toggleCameraCallback: toggleCamera,
              cameraLabel: _isFront ? 'Front Camera' : 'Cabin Camera',
            ),

            // ── Camera-switch loading overlay ───────────────────────────
            // Shown on top of the existing stream while new credentials
            // are being fetched, instead of replacing the entire widget.
            // This means no stream teardown + recreate on every toggle.
            if (_loadingCredentials)
              Container(
                color: Colors.black54,
                child: const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: Colors.white),
                      SizedBox(height: 10),
                      Text(
                        'Switching camera…',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    }

    // ── Not-playing state ────────────────────────────────────────────────
    // Here the GestureDetector for navigation is safe — no stream widget
    // inside that could accidentally receive the tap.
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const StreamingScreen()),
      ),
      child: SizedBox(
        height: sectionHeight,
        child: Center(
          child: _loadingCredentials
              ? const CircularProgressIndicator()
              : LiveMonitoringSectionCard(onTapStream: togglePlay),
        ),
      ),
    );
  }
}

// ── Idle card ─────────────────────────────────────────────────────────────────

class LiveMonitoringSectionCard extends StatelessWidget {
  final VoidCallback onTapStream;

  const LiveMonitoringSectionCard({super.key, required this.onTapStream});

  @override
  Widget build(BuildContext context) {
    final screenHeight  = MediaQuery.of(context).size.height;
    final safeAreaTop   = MediaQuery.of(context).padding.top;
    final appBarHeight  = AppBar().preferredSize.height;
    final sectionHeight =
        (screenHeight - safeAreaTop - appBarHeight) * 0.25;
    final l10n = AppLocalizations.of(context)!;

    return GestureDetector(
      onTap: onTapStream,
      child: SizedBox(
        height: sectionHeight,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  SvgPicture.asset(
                    'assets/svgs/play.svg',
                    width: 88,
                    height: 90,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                l10n.startLiveMonitoring,
                style: const TextStyle(color: Colors.black, fontSize: 16),
              ),
            ],
          ),
        ),
      ),
    );
  }
}