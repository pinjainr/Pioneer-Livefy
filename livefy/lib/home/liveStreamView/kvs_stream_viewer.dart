import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:kinesis_video_webrtc/kinesis_video_webrtc.dart';
import 'package:livefy/fullscreen/fullscreen_stream_screen.dart';
import 'package:livefy/models/viewer_config/ViewerConfig.dart';

/// KVS WebRTC viewer: Steps 2–6 (session credentials → connect as viewer → receive live stream).
class KvsStreamViewer extends StatefulWidget {
  final ViewerConfig config;
  final VoidCallback toggleCameraCallback;

  /// Human-readable label shown in the fullscreen title bar (e.g. "Front Camera").
  final String cameraLabel;

  const KvsStreamViewer({
    super.key,
    required this.config,
    required this.toggleCameraCallback,
    this.cameraLabel = 'Camera',
  });

  @override
  State<KvsStreamViewer> createState() => _KvsStreamViewerState();
}

class _KvsStreamViewerState extends State<KvsStreamViewer> {
  final RTCVideoRenderer _remoteVideoRenderer = RTCVideoRenderer();
  RTCPeerConnection? _peerConnection;
  SignalingClient? _signalingClient;
  MediaStream? _localStream;
  bool _isConnecting = true;
  String? _errorMessage;
  bool _rendererInitialized = false;
  StreamSubscription? _onOpenSub;
  StreamSubscription? _onSdpAnswerSub;
  StreamSubscription? _onIceCandidateSub;
  StreamSubscription? _onErrorSub;
  StreamSubscription? _onCloseSub;

  // Guards the 15-second "stream ended" debounce timer.
  // IMPORTANT: must be cancelled AND nulled in _disconnect() BEFORE
  // _peerConnection.close() is called — otherwise close() fires
  // onConnectionState(Closed) which re-schedules the timer on every switch.
  Timer? _reconnectTimer;

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _initRendererAndStart();
  }

  @override
  void dispose() {
    _disconnect();
    _remoteVideoRenderer.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(KvsStreamViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.channelARN != widget.config.channelARN ||
        oldWidget.config.wssEndpoint != widget.config.wssEndpoint) {
      _disconnect();
      setState(() {
        _isConnecting = true;
        _errorMessage = null;
      });
      _startViewer();
    }
  }

  // ── Init ──────────────────────────────────────────────────────────────────

  Future<void> _initRendererAndStart() async {
    try {
      await _remoteVideoRenderer.initialize();
      if (!mounted) return;
      setState(() => _rendererInitialized = true);
      _startViewer();
    } catch (e) {
      if (mounted) {
        setState(() {
          _isConnecting = false;
          _errorMessage = 'Failed to init video: $e';
        });
      }
    }
  }

  // ── Viewer start ──────────────────────────────────────────────────────────

  void _startViewer() {
    final cfg = widget.config;

    final signalingConfig = SignalingClientConfig(
      channelARN: cfg.channelARN,
      channelEndpoint: cfg.wssEndpoint,
      region: cfg.region,
      role: Role.VIEWER,
      clientId: SignalingClient.getRandomClientId(),
      credentials: Credentials(
        cfg.accessKeyId,
        cfg.secretAccessKey,
        cfg.sessionToken,
      ),
    );

    _signalingClient = SignalingClient(signalingConfig);

    _onOpenSub =
        _signalingClient!.onOpen.listen((_) => _onSignalingOpen(cfg));

    _onSdpAnswerSub = _signalingClient!.onSdpAnswer
        .listen((RTCSessionDescription answer) => _onSdpAnswer(answer));

    _onIceCandidateSub =
        _signalingClient!.onIceCandidate.listen((candidate) {
      _peerConnection?.addCandidate(candidate.iceCandidate);
    });

    _onErrorSub = _signalingClient!.onError.listen((error) {
      if (mounted) {
        setState(() {
          _isConnecting = false;
          _errorMessage = 'Signaling error: $error';
        });
      }
    });

    // When the signaling WebSocket closes unexpectedly (MASTER went offline)
    // surface an error so the retry button appears instead of a forever-spinner.
    _onCloseSub = _signalingClient!.onClose.listen((_) {
      if (mounted && _isConnecting) {
        setState(() {
          _isConnecting = false;
          _errorMessage =
              'Dashcam disconnected.\nCheck the device is powered on and streaming.';
        });
      }
    });

    try {
      _signalingClient!.open();
    } catch (e) {
      if (mounted) {
        setState(() {
          _isConnecting = false;
          _errorMessage = 'Failed to connect: $e';
        });
      }
    }
  }

  Future<void> _onSignalingOpen(ViewerConfig cfg) async {
    try {
      _peerConnection = await createPeerConnection({
        'iceServers': cfg.iceServers,
        'iceTransportPolicy': 'all',
        'sdpSemantics': 'unified-plan',
      });

      // Capture local reference so callbacks can detect if _disconnect()
      // has already swapped in a new PeerConnection (camera switch / retry).
      final pc = _peerConnection;

      _peerConnection!.onIceConnectionState = (state) {
        if (_peerConnection != pc) return; // stale — new session already started
        if (state == RTCIceConnectionState.RTCIceConnectionStateFailed ||
            state ==
                RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
          _scheduleStreamEndedError();
        }
      };

      // Catches Closed state that onIceConnectionState misses.
      // Debounced 15 s: a normal camera-switch teardown also fires Closed,
      // but _disconnect() cancels the timer before close() is called, so
      // the guard `_peerConnection != pc` stops spurious rescheduling.
      _peerConnection!.onConnectionState = (state) {
        if (_peerConnection != pc) return; // stale callback
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateClosed ||
            state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state ==
                RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          _scheduleStreamEndedError();
        } else if (state ==
            RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          // Recovered within grace window — cancel pending error.
          _reconnectTimer?.cancel();
          _reconnectTimer = null;
        }
      };

      // Receive live stream.
      _peerConnection!.onTrack = (event) {
        if (_peerConnection != pc) return; // stale callback
        if (event.streams.isNotEmpty && mounted) {
          _remoteVideoRenderer.srcObject = event.streams[0];
          _reconnectTimer?.cancel();
          _reconnectTimer = null;
          setState(() {
            _isConnecting = false;
            _errorMessage = null;
          });
        }
      };

      // Trickle ICE: send each local candidate as it is gathered.
      _peerConnection!.onIceCandidate = (candidate) {
        if (candidate != null && candidate.candidate != null) {
          _signalingClient?.sendIceCandidate(candidate);
        }
      };

      // Receive-only video transceiver.
      try {
        await _peerConnection!.addTransceiver(
          kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
          init:
              RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
        );
      } catch (_) {}

      // Receive-only audio transceiver — required so the SDP offer contains
      // an audio m-line; without it the dashcam MASTER silently rejects the offer.
      try {
        await _peerConnection!.addTransceiver(
          kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
          init:
              RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
        );
      } catch (_) {}

      final offer = await _peerConnection!.createOffer({
        'mandatory': {
          'OfferToReceiveAudio': true,
          'OfferToReceiveVideo': true,
        },
        'optional': [],
      });
      await _peerConnection!.setLocalDescription(offer);

      final localDesc = await _peerConnection!.getLocalDescription();
      if (localDesc != null) {
        _signalingClient?.sendSdpOffer(localDesc);

        // If MASTER never replies within 15 s it is likely offline.
        Future.delayed(const Duration(seconds: 15), () {
          if (mounted && _isConnecting && _errorMessage == null) {
            setState(() {
              _isConnecting = false;
              _errorMessage =
                  'No response from dashcam after 15 s.\n'
                  'Check the device is powered on and actively streaming.';
            });
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isConnecting = false;
          _errorMessage = 'WebRTC error: $e';
        });
      }
    }
  }

  Future<void> _onSdpAnswer(RTCSessionDescription answer) async {
    await _peerConnection?.setRemoteDescription(answer);
  }

  // ── Connection-lost debounce ──────────────────────────────────────────────

  /// Shows "stream ended" error after a 15-second grace window.
  /// Cancelled if the connection recovers (onTrack fires) or _disconnect() runs.
  void _scheduleStreamEndedError() {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 15), () {
      if (mounted && _errorMessage == null) {
        setState(() {
          _isConnecting = false;
          _errorMessage = 'Stream ended. Tap Retry to reconnect.';
        });
      }
    });
  }

  // ── Retry / disconnect ────────────────────────────────────────────────────

  void _retry() {
    _disconnect();
    setState(() {
      _isConnecting = true;
      _errorMessage = null;
    });
    _startViewer();
  }

  void _disconnect() {
    // Cancel the debounce timer FIRST — before close() fires onConnectionState.
    _reconnectTimer?.cancel();
    _reconnectTimer = null;

    _onOpenSub?.cancel();
    _onSdpAnswerSub?.cancel();
    _onIceCandidateSub?.cancel();
    _onErrorSub?.cancel();
    _onCloseSub?.cancel();
    _onOpenSub = null;
    _onSdpAnswerSub = null;
    _onIceCandidateSub = null;
    _onErrorSub = null;
    _onCloseSub = null;

    try {
      _signalingClient?.close();
      _signalingClient = null;

      // Null _peerConnection BEFORE calling close() so callbacks that fire
      // during close() see `_peerConnection != pc` and skip rescheduling
      // the stream-ended error timer.
      final pc = _peerConnection;
      _peerConnection = null;
      pc?.close();

      _localStream?.getTracks().forEach((t) => t.stop());
      _localStream = null;

      final remote = _remoteVideoRenderer.srcObject;
      if (remote != null) {
        remote.getTracks().forEach((t) => t.stop());
      }
      _remoteVideoRenderer.srcObject = null;
    } catch (_) {}
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Stack(
        // StackFit.expand: RTCVideoView (Texture) has no intrinsic size.
        // Without tight constraints it collapses to zero and renders blank.
        fit: StackFit.expand,
        children: [
          // ── Layer 1: video surface (always present once renderer ready) ──
          Container(
            color: Colors.black,
            child: _rendererInitialized
                ? RTCVideoView(
                    _remoteVideoRenderer,
                    objectFit:
                        RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                  )
                : const SizedBox.shrink(),
          ),

          // ── Layer 2: connecting spinner ───────────────────────────────
          if (_isConnecting)
            const ColoredBox(
              color: Colors.black54,
              child: Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
            ),

          // ── Layer 3: error overlay with retry button ──────────────────
          // Compact layout — this section is only ~25% screen height (~150 px).
          // A tall layout (large icon + long text + button) overflows and
          // clips the button out of view. Keep everything small.
          if (_errorMessage != null && !_isConnecting)
            Container(
              color: Colors.black87,
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Icon(Icons.error_outline,
                          size: 18, color: Colors.redAccent),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(
                              color: Colors.redAccent, fontSize: 11),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 34,
                    child: ElevatedButton.icon(
                      onPressed: _retry,
                      icon: const Icon(Icons.refresh, size: 15),
                      label: const Text('Retry',
                          style: TextStyle(fontSize: 13)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black87,
                        padding:
                            const EdgeInsets.symmetric(horizontal: 20),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // ── Layer 4: camera-toggle button (bottom-left) ───────────────
          Positioned(
            bottom: 12,
            left: 16,
            child: IconButton(
              onPressed: widget.toggleCameraCallback,
              icon: SvgPicture.asset(
                'assets/svgs/toggleCam.svg',
                width: 32,
                height: 32,
              ),
            ),
          ),

          // ── Layer 5: fullscreen button (bottom-right) ─────────────────
          // Shares the existing RTCVideoRenderer — no reconnect needed.
          Positioned(
            bottom: 12,
            right: 12,
            child: IconButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => FullscreenStreamScreen(
                    renderer: _remoteVideoRenderer,
                    cameraLabel: widget.cameraLabel,
                  ),
                ),
              ),
              icon: const Icon(
                Icons.fullscreen,
                color: Colors.white,
                size: 30,
              ),
            ),
          ),
        ],
      ),
    );
  }
}