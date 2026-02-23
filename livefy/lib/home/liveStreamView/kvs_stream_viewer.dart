import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:kinesis_video_webrtc/kinesis_video_webrtc.dart';
import 'package:livefy/models/viewer_config/ViewerConfig.dart';

/// KVS WebRTC viewer: Steps 2–6 (session credentials → connect as viewer → receive live stream).
class KvsStreamViewer extends StatefulWidget {
  final ViewerConfig config;
  final VoidCallback toggleCameraCallback;

  const KvsStreamViewer({
    super.key,
    required this.config,
    required this.toggleCameraCallback,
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

  @override
  void initState() {
    super.initState();
    _initRendererAndStart();
  }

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

  void _startViewer() {
    final cfg = widget.config;
    // Step 2: Create AWS session credentials (used in SignalingClientConfig)
    final config = SignalingClientConfig(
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

    _signalingClient = SignalingClient(config);

    _onOpenSub = _signalingClient!.onOpen.listen((_) => _onSignalingOpen(cfg));
    _onSdpAnswerSub =
        _signalingClient!.onSdpAnswer.listen((answer) => _onSdpAnswer(answer));
    _onIceCandidateSub = _signalingClient!.onIceCandidate.listen((candidate) {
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
    _onCloseSub = _signalingClient!.onClose.listen((_) {});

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
      // Step 4: Create PeerConnection with ICE servers from Step 3
      _peerConnection = await createPeerConnection({
        'iceServers': cfg.iceServers,
        'iceTransportPolicy': 'all',
        'sdpSemantics': 'unified-plan',
      });

      _peerConnection!.onIceGatheringState = (state) {};
      _peerConnection!.onIceConnectionState = (state) {
        if (state == RTCIceConnectionState.RTCIceConnectionStateFailed ||
            state == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
          if (mounted) {
            setState(() {
              _isConnecting = false;
              _errorMessage = _errorMessage ?? 'Connection failed';
            });
          }
        }
      };

      // Step 6: Receive live stream — attach remote track to renderer
      _peerConnection!.onTrack = (event) {
        if (event.streams.isNotEmpty && mounted) {
          _remoteVideoRenderer.srcObject = event.streams[0];
          setState(() {
            _isConnecting = false;
            _errorMessage = null;
          });
        }
      };

      _peerConnection!.onIceCandidate = (candidate) async {
        if (candidate != null && candidate.candidate != null) {
          _signalingClient?.sendIceCandidate(candidate);
        } else {
          // End of candidates — send SDP offer (Step 5: ConnectAsViewer)
          final offer = await _peerConnection?.getLocalDescription();
          if (offer != null) {
            _signalingClient?.sendSdpOffer(offer as RTCSessionDescription);
          }
        }
      };

      // Receive-only video transceiver
      try {
        await _peerConnection!.addTransceiver(
          kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
          init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
        );
      } catch (e) {
        // Some platforms may not support addTransceiver; continue
      }

      // Optional: add local audio for two-way (viewer can send audio)
      try {
        _localStream = await navigator.mediaDevices.getUserMedia({
          'audio': true,
          'video': false,
        });
        for (var track in _localStream!.getAudioTracks()) {
          _peerConnection!.addTrack(track, _localStream!);
        }
      } catch (e) {
        // Continue without local audio (receive-only viewer)
      }

      final offer = await _peerConnection!.createOffer({
        'mandatory': {'OfferToReceiveAudio': true, 'OfferToReceiveVideo': true},
        'optional': [],
      });
      await _peerConnection!.setLocalDescription(offer);
      _signalingClient?.sendSdpOffer(
          await _peerConnection!.getLocalDescription() as RTCSessionDescription);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isConnecting = false;
          _errorMessage = 'WebRTC error: $e';
        });
      }
    }
  }

  Future<void> _onSdpAnswer(dynamic answer) async {
    await _peerConnection?.setRemoteDescription(answer);
  }

  void _disconnect() {
    _onOpenSub?.cancel();
    _onSdpAnswerSub?.cancel();
    _onIceCandidateSub?.cancel();
    _onErrorSub?.cancel();
    _onCloseSub?.cancel();
    try {
      _signalingClient?.close();
      _peerConnection?.close();
      _localStream?.getTracks().forEach((t) => t.stop());
      final remote = _remoteVideoRenderer.srcObject;
      if (remote != null) {
        remote.getTracks().forEach((t) => t.stop());
      }
      _remoteVideoRenderer.srcObject = null;
    } catch (_) {}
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

  @override
  Widget build(BuildContext context) {
    if (_errorMessage != null && !_isConnecting) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  _errorMessage!,
                  style: const TextStyle(color: Colors.red, fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Stack(
        children: [
          Container(
            color: Colors.black,
            child: Center(
              child: !_rendererInitialized || _remoteVideoRenderer.textureId == null
                  ? _isConnecting
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text(
                          'No video',
                          style: TextStyle(color: Colors.white70),
                        )
                  : AspectRatio(
                      aspectRatio: 16 / 9,
                      child: RTCVideoView(
                        _remoteVideoRenderer,
                        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                      ),
                    ),
            ),
          ),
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
        ],
      ),
    );
  }
}
