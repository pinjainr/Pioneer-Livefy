import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Displays an existing [RTCVideoRenderer] fullscreen.
///
/// The renderer is NOT disposed here — it is owned by [KvsStreamViewer].
/// We simply render a second [RTCVideoView] pointing at the same textureId,
/// which works because RTCVideoView is just a Texture widget — multiple
/// instances sharing the same renderer display the same decoded frames.
class FullscreenStreamScreen extends StatefulWidget {
  final RTCVideoRenderer renderer;
  final String cameraLabel; // e.g. "Front Camera"

  const FullscreenStreamScreen({
    super.key,
    required this.renderer,
    required this.cameraLabel,
  });

  @override
  State<FullscreenStreamScreen> createState() => _FullscreenStreamScreenState();
}

class _FullscreenStreamScreenState extends State<FullscreenStreamScreen> {
  bool _controlsVisible = true;

  @override
  void initState() {
    super.initState();
    // Lock to landscape for dashcam footage.
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    // Hide system UI for a true fullscreen experience.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    // Restore portrait + system UI when leaving fullscreen.
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: _toggleControls,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // ── Video ─────────────────────────────────────────────────────
            RTCVideoView(
              widget.renderer,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
            ),

            // ── Controls overlay (fades in/out on tap) ────────────────────
            AnimatedOpacity(
              opacity: _controlsVisible ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 250),
              child: IgnorePointer(
                ignoring: !_controlsVisible,
                child: Stack(
                  children: [
                    // Gradient at top so back button is readable
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: Container(
                        height: 80,
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.black54, Colors.transparent],
                          ),
                        ),
                      ),
                    ),

                    // Back button + label
                    Positioned(
                      top: 16,
                      left: 8,
                      child: SafeArea(
                        child: Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.arrow_back_ios_new,
                                  color: Colors.white, size: 22),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                            Text(
                              widget.cameraLabel,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Fullscreen-exit hint at bottom
                    const Positioned(
                      bottom: 16,
                      right: 16,
                      child: SafeArea(
                        child: Icon(Icons.fullscreen_exit,
                            color: Colors.white54, size: 28),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}