// lib/calls.dart  -  Dilgram calling (voice + video) using Agora
//
// pubspec.yaml -> add under dependencies:
//   agora_rtc_engine: ^6.3.2
//   permission_handler: ^11.3.1
//
// Android: android/app/src/main/AndroidManifest.xml, inside <manifest>:
//   <uses-permission android:name="android.permission.INTERNET"/>
//   <uses-permission android:name="android.permission.RECORD_AUDIO"/>
//   <uses-permission android:name="android.permission.CAMERA"/>
//   <uses-permission android:name="android.permission.MODIFY_AUDIO_SETTINGS"/>
//   <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
//   <uses-permission android:name="android.permission.BLUETOOTH"/>
//   Also set minSdkVersion 21 (or higher) in android/app/build.gradle
//
// Agora console: keep the project in "Testing mode (App ID only)" so no token is needed.
// Firestore: rules must allow read/write on the 'calls' collection.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:permission_handler/permission_handler.dart';

const agoraAppId = '9161cc7596174bcf945b9d1371a80867';

final _fs = FirebaseFirestore.instance;
String get _me => FirebaseAuth.instance.currentUser!.uid;

// ---------------- START A CALL (caller side) ----------------
Future<void> startCall(
  BuildContext context, {
  required String otherUid,
  required String otherName,
  required bool video,
}) async {
  final prof = await _fs.collection('users').doc(_me).get();
  final myName = (prof.data()?['username'] ?? 'user').toString();
  final ref = _fs.collection('calls').doc();
  await ref.set({
    'callerId': _me,
    'callerName': myName,
    'calleeId': otherUid,
    'calleeName': otherName,
    'video': video,
    'channel': ref.id,
    'status': 'ringing',
    'createdAt': FieldValue.serverTimestamp(),
  });
  if (!context.mounted) return;
  Navigator.push(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => CallPage(
        callId: ref.id,
        channel: ref.id,
        video: video,
        otherName: otherName,
        isCaller: true,
      ),
    ),
  );
}

// ---------------- INCOMING CALL LISTENER ----------------
// Wrap HomePage with this: IncomingCallWrapper(child: HomePage())
class IncomingCallWrapper extends StatefulWidget {
  final Widget child;
  const IncomingCallWrapper({super.key, required this.child});
  @override
  State<IncomingCallWrapper> createState() => _IncomingCallWrapperState();
}

class _IncomingCallWrapperState extends State<IncomingCallWrapper> {
  StreamSubscription? _sub;
  DocumentSnapshot? _call;
  bool _inCall = false;

  @override
  void initState() {
    super.initState();
    _sub = _fs
        .collection('calls')
        .where('calleeId', isEqualTo: _me)
        .snapshots()
        .listen((q) {
      DocumentSnapshot? found;
      for (final d in q.docs) {
        final m = d.data();
        if (m['status'] != 'ringing') continue;
        final t = m['createdAt'] as Timestamp?;
        // ignore old calls nobody answered
        if (t != null && DateTime.now().difference(t.toDate()).inSeconds > 60) {
          continue;
        }
        found = d;
        break;
      }
      if (mounted) setState(() => _call = found);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _decline() async {
    await _call?.reference.update({'status': 'declined'});
  }

  Future<void> _accept() async {
    final d = _call;
    if (d == null || _inCall) return;
    final m = d.data() as Map<String, dynamic>;
    _inCall = true;
    await d.reference.update({'status': 'accepted'});
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CallPage(
          callId: d.id,
          channel: (m['channel'] ?? d.id).toString(),
          video: m['video'] == true,
          otherName: (m['callerName'] ?? 'user').toString(),
          isCaller: false,
        ),
      ),
    );
    _inCall = false;
  }

  @override
  Widget build(BuildContext context) {
    final m = _call?.data() as Map<String, dynamic>?;
    return Stack(children: [
      widget.child,
      if (m != null && !_inCall)
        Positioned.fill(
          child: Material(
            color: const Color(0xFF0B0F17),
            child: SafeArea(
              child: Column(children: [
                const Spacer(flex: 2),
                const CircleAvatar(
                    radius: 54,
                    backgroundColor: Color(0xFF232830),
                    child: Icon(Icons.person, size: 54, color: Colors.white54)),
                const SizedBox(height: 20),
                Text((m['callerName'] ?? 'user').toString(),
                    style: const TextStyle(
                        fontSize: 28, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text(
                    m['video'] == true
                        ? 'Incoming video call...'
                        : 'Incoming voice call...',
                    style: const TextStyle(fontSize: 16, color: Colors.white60)),
                const Spacer(flex: 3),
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  _RoundBtn(
                      icon: Icons.call_end,
                      color: Colors.red,
                      label: 'Decline',
                      onTap: _decline),
                  _RoundBtn(
                      icon: m['video'] == true ? Icons.videocam : Icons.call,
                      color: const Color(0xFF3DDC84),
                      label: 'Accept',
                      onTap: _accept),
                ]),
                const SizedBox(height: 60),
              ]),
            ),
          ),
        ),
    ]);
  }
}

class _RoundBtn extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;
  const _RoundBtn(
      {required this.icon,
      required this.color,
      required this.label,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      GestureDetector(
        onTap: onTap,
        child: CircleAvatar(
            radius: 34,
            backgroundColor: color,
            child: Icon(icon, color: Colors.white, size: 32)),
      ),
      const SizedBox(height: 8),
      Text(label, style: const TextStyle(color: Colors.white70)),
    ]);
  }
}

// ---------------- THE CALL SCREEN ----------------
class CallPage extends StatefulWidget {
  final String callId;
  final String channel;
  final bool video;
  final String otherName;
  final bool isCaller;
  const CallPage({
    super.key,
    required this.callId,
    required this.channel,
    required this.video,
    required this.otherName,
    required this.isCaller,
  });
  @override
  State<CallPage> createState() => _CallPageState();
}

class _CallPageState extends State<CallPage> {
  RtcEngine? _engine;
  int? _remoteUid;
  bool _joined = false;
  bool _muted = false;
  bool _speaker = false;
  bool _camOff = false;
  bool _closing = false;
  String _error = '';
  StreamSubscription? _statusSub;
  Timer? _ringTimeout;
  Timer? _clock;
  int _secs = 0;

  DocumentReference get _ref => _fs.collection('calls').doc(widget.callId);

  @override
  void initState() {
    super.initState();
    _speaker = widget.video;
    _start();
  }

  Future<void> _start() async {
    try {
      final perms = [Permission.microphone, if (widget.video) Permission.camera];
      final res = await perms.request();
      if (res.values.any((s) => !s.isGranted)) {
        setState(() => _error = 'Microphone / camera permission is needed');
        await _hangUp();
        return;
      }

      // watch the call document (other side declined / ended)
      _statusSub = _ref.snapshots().listen((d) {
        final st = (d.data() as Map<String, dynamic>?)?['status'];
        if (st == 'declined' || st == 'ended' || st == 'missed') {
          _close();
        }
      });

      final e = createAgoraRtcEngine();
      _engine = e;
      await e.initialize(const RtcEngineContext(
        appId: agoraAppId,
        channelProfile: ChannelProfileType.channelProfileCommunication,
      ));
      e.registerEventHandler(RtcEngineEventHandler(
        onJoinChannelSuccess: (conn, elapsed) {
          if (mounted) setState(() => _joined = true);
        },
        onUserJoined: (conn, uid, elapsed) {
          _ringTimeout?.cancel();
          _clock ??= Timer.periodic(const Duration(seconds: 1), (_) {
            if (mounted) setState(() => _secs++);
          });
          if (mounted) setState(() => _remoteUid = uid);
        },
        onUserOffline: (conn, uid, reason) => _hangUp(),
        onError: (err, msg) {
          if (mounted) setState(() => _error = 'Call error: $msg');
        },
      ));

      await e.enableAudio();
      if (widget.video) {
        await e.enableVideo();
        await e.startPreview();
      }
      await e.setEnableSpeakerphone(_speaker);
      await e.joinChannel(
        token: '', // empty = Agora "Testing mode (App ID only)"
        channelId: widget.channel,
        uid: 0,
        options: const ChannelMediaOptions(
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          channelProfile: ChannelProfileType.channelProfileCommunication,
          publishMicrophoneTrack: true,
          autoSubscribeAudio: true,
        ),
      );

      // caller: nobody picked up in 45 seconds -> missed
      if (widget.isCaller) {
        _ringTimeout = Timer(const Duration(seconds: 45), () async {
          if (_remoteUid == null) {
            await _ref.update({'status': 'missed'});
            _close();
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not start call: $e');
    }
  }

  Future<void> _hangUp() async {
    try {
      await _ref.update({'status': 'ended'});
    } catch (_) {}
    _close();
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _ringTimeout?.cancel();
    _clock?.cancel();
    _statusSub?.cancel();
    final e = _engine;
    _engine = null;
    if (e != null) {
      try {
        await e.leaveChannel();
        await e.release();
      } catch (_) {}
    }
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    if (!_closing) {
      _closing = true;
      _ringTimeout?.cancel();
      _clock?.cancel();
      _statusSub?.cancel();
      final e = _engine;
      if (e != null) {
        e.leaveChannel().then((_) => e.release());
      }
    }
    super.dispose();
  }

  String get _statusText {
    if (_error.isNotEmpty) return _error;
    if (_remoteUid != null) {
      final m = (_secs ~/ 60).toString().padLeft(2, '0');
      final s = (_secs % 60).toString().padLeft(2, '0');
      return '$m:$s';
    }
    if (!_joined) return 'Connecting...';
    return widget.isCaller ? 'Ringing...' : 'Waiting...';
  }

  @override
  Widget build(BuildContext context) {
    final e = _engine;
    final showRemoteVideo = widget.video && _remoteUid != null && e != null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _hangUp();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0F17),
        body: Stack(fit: StackFit.expand, children: [
          if (showRemoteVideo)
            AgoraVideoView(
              controller: VideoViewController.remote(
                rtcEngine: e,
                canvas: VideoCanvas(uid: _remoteUid),
                connection: RtcConnection(channelId: widget.channel),
              ),
            ),
          // name + status
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 40),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (!showRemoteVideo)
                    const CircleAvatar(
                        radius: 54,
                        backgroundColor: Color(0xFF232830),
                        child:
                            Icon(Icons.person, size: 54, color: Colors.white54)),
                  const SizedBox(height: 16),
                  Text(widget.otherName,
                      style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          shadows: [Shadow(blurRadius: 8)])),
                  const SizedBox(height: 6),
                  Text(_statusText,
                      style: const TextStyle(
                          fontSize: 16,
                          color: Colors.white70,
                          shadows: [Shadow(blurRadius: 8)])),
                ]),
              ),
            ),
          ),
          // my own camera (small box)
          if (widget.video && e != null && !_camOff)
            Positioned(
              right: 14,
              top: 60,
              width: 110,
              height: 160,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: AgoraVideoView(
                  controller: VideoViewController(
                    rtcEngine: e,
                    canvas: const VideoCanvas(uid: 0),
                  ),
                ),
              ),
            ),
          // buttons
          Positioned(
            left: 0,
            right: 0,
            bottom: 36,
            child: SafeArea(
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                _CtlBtn(
                  icon: _muted ? Icons.mic_off : Icons.mic,
                  on: _muted,
                  onTap: () async {
                    setState(() => _muted = !_muted);
                    await _engine?.muteLocalAudioStream(_muted);
                  },
                ),
                _CtlBtn(
                  icon: _speaker ? Icons.volume_up : Icons.volume_down,
                  on: _speaker,
                  onTap: () async {
                    setState(() => _speaker = !_speaker);
                    await _engine?.setEnableSpeakerphone(_speaker);
                  },
                ),
                if (widget.video) ...[
                  _CtlBtn(
                    icon: _camOff ? Icons.videocam_off : Icons.videocam,
                    on: _camOff,
                    onTap: () async {
                      setState(() => _camOff = !_camOff);
                      await _engine?.muteLocalVideoStream(_camOff);
                    },
                  ),
                  _CtlBtn(
                    icon: Icons.cameraswitch,
                    on: false,
                    onTap: () => _engine?.switchCamera(),
                  ),
                ],
                GestureDetector(
                  onTap: _hangUp,
                  child: const CircleAvatar(
                      radius: 30,
                      backgroundColor: Colors.red,
                      child: Icon(Icons.call_end, color: Colors.white, size: 30)),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _CtlBtn extends StatelessWidget {
  final IconData icon;
  final bool on;
  final VoidCallback onTap;
  const _CtlBtn({required this.icon, required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: CircleAvatar(
        radius: 26,
        backgroundColor: on ? Colors.white : const Color(0x55FFFFFF),
        child: Icon(icon, color: on ? Colors.black : Colors.white),
      ),
    );
  }
}
