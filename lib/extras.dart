// lib/extras.dart  -  Dilgram voice messages + stories
//
// pubspec.yaml -> add under dependencies:
//   record: ^5.1.2
//   audioplayers: ^6.1.0
//   path_provider: ^2.1.4
//
// Android: AndroidManifest.xml already needs RECORD_AUDIO (same as calls).
// iOS: Info.plist -> NSMicrophoneUsageDescription
// Firestore rules: allow read/write on 'stories' collection too.

import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';

// same Cloudinary account as main.dart
const _cloudName = 'w02rz1p9';
const _uploadPreset = 'Dilgram';
const _bg = Color(0xFF0B0F17);
const _surface = Color(0xFF232830);
const _accent = Color(0xFF4C5FEF);
const _accentLight = Color(0xFF7C8CFF);
const _muted = Color(0xFF9AA0AB);

final _fs = FirebaseFirestore.instance;
String get _me => FirebaseAuth.instance.currentUser!.uid;

// uploads any local file path (audio, image, video) to Cloudinary
Future<String> _uploadPath(String path) async {
  final req = http.MultipartRequest(
      'POST', Uri.parse('https://api.cloudinary.com/v1_1/$_cloudName/auto/upload'))
    ..fields['upload_preset'] = _uploadPreset
    ..files.add(await http.MultipartFile.fromPath('file', path));
  final res = await http.Response.fromStream(await req.send());
  final j = jsonDecode(res.body);
  if (res.statusCode != 200) {
    throw Exception(j['error']?['message'] ?? 'Upload failed');
  }
  return j['secure_url'] as String;
}

void _snack(BuildContext c, String t) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t)));

String _fmt(int secs) =>
    '${(secs ~/ 60).toString().padLeft(2, '0')}:${(secs % 60).toString().padLeft(2, '0')}';

// =====================================================================
// VOICE MESSAGES
// =====================================================================

// Mic button for the chat bar. Hold to record, let go to send, slide away to cancel.
// onSend gets the uploaded audio url and the length in seconds.
class VoiceRecordButton extends StatefulWidget {
  final Future<void> Function(String url, int seconds) onSend;
  const VoiceRecordButton({super.key, required this.onSend});
  @override
  State<VoiceRecordButton> createState() => _VoiceRecordButtonState();
}

class _VoiceRecordButtonState extends State<VoiceRecordButton> {
  final _rec = AudioRecorder();
  bool _recording = false;
  bool _sending = false;
  int _secs = 0;
  Timer? _t;
  String? _path;

  Future<void> _begin() async {
    if (_sending) return;
    if (!await _rec.hasPermission()) {
      if (mounted) _snack(context, 'Microphone permission is needed');
      return;
    }
    final dir = await getTemporaryDirectory();
    _path = '${dir.path}/vm_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _rec.start(const RecordConfig(encoder: AudioEncoder.aacLc), path: _path!);
    setState(() {
      _recording = true;
      _secs = 0;
    });
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _secs++);
    });
  }

  Future<void> _finish({required bool send}) async {
    if (!_recording) return;
    _t?.cancel();
    final secs = _secs;
    final path = await _rec.stop();
    setState(() => _recording = false);
    if (!send || path == null || secs < 1) {
      if (send && mounted) _snack(context, 'Too short, hold the mic longer');
      return;
    }
    setState(() => _sending = true);
    try {
      final url = await _uploadPath(path);
      await widget.onSend(url, secs);
    } catch (e) {
      if (mounted) _snack(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void dispose() {
    _t?.cancel();
    _rec.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_sending) {
      return const Padding(
          padding: EdgeInsets.all(12),
          child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2)));
    }
    return GestureDetector(
      onLongPressStart: (_) => _begin(),
      onLongPressEnd: (d) => _finish(send: d.localPosition.dx > -60),
      onTap: () => _snack(context, 'Hold the mic to record'),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: _recording ? Colors.red : Colors.transparent,
            shape: BoxShape.circle),
        child: _recording
            ? Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.mic, color: Colors.white),
                const SizedBox(width: 4),
                Text(_fmt(_secs), style: const TextStyle(color: Colors.white)),
              ])
            : const Icon(Icons.mic),
      ),
    );
  }
}

// The bubble content for a received/sent voice message.
class VoiceBubble extends StatefulWidget {
  final String url;
  final int seconds;
  const VoiceBubble({super.key, required this.url, required this.seconds});
  @override
  State<VoiceBubble> createState() => _VoiceBubbleState();
}

class _VoiceBubbleState extends State<VoiceBubble> {
  final _p = AudioPlayer();
  bool _playing = false;
  Duration _pos = Duration.zero;
  StreamSubscription? _a, _b;

  @override
  void initState() {
    super.initState();
    _a = _p.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _playing = s == PlayerState.playing);
    });
    _b = _p.onPositionChanged.listen((d) {
      if (mounted) setState(() => _pos = d);
    });
    _p.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _pos = Duration.zero);
    });
  }

  @override
  void dispose() {
    _a?.cancel();
    _b?.cancel();
    _p.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_playing) {
      await _p.pause();
    } else {
      await _p.play(UrlSource(widget.url));
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.seconds <= 0 ? 1 : widget.seconds;
    final prog = (_pos.inMilliseconds / (total * 1000)).clamp(0.0, 1.0);
    return SizedBox(
      width: 200,
      child: Row(children: [
        GestureDetector(
          onTap: _toggle,
          child: Icon(_playing ? Icons.pause_circle_filled : Icons.play_circle_fill,
              size: 36, color: Colors.white),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: prog,
              minHeight: 5,
              backgroundColor: Colors.white24,
              valueColor: const AlwaysStoppedAnimation(Colors.white),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(_fmt(_playing ? _pos.inSeconds : widget.seconds),
            style: const TextStyle(color: Colors.white, fontSize: 12)),
      ]),
    );
  }
}

// =====================================================================
// STORIES  (disappear after 24 hours)
// =====================================================================

Future<void> postStory(BuildContext context, {required bool video}) async {
  final p = ImagePicker();
  final f = video
      ? await p.pickVideo(source: ImageSource.gallery)
      : await p.pickImage(source: ImageSource.gallery, imageQuality: 85);
  if (f == null) return;
  if (context.mounted) _snack(context, 'Uploading your story...');
  try {
    final url = await _uploadPath(f.path);
    final prof = await _fs.collection('users').doc(_me).get();
    await _fs.collection('stories').add({
      'uid': _me,
      'username': prof.data()?['username'] ?? 'user',
      'url': url,
      'type': video ? 'video' : 'image',
      'viewers': [],
      'createdAt': FieldValue.serverTimestamp(),
    });
    if (context.mounted) _snack(context, 'Story posted');
  } catch (e) {
    if (context.mounted) _snack(context, 'Error: $e');
  }
}

void _pickStoryType(BuildContext context) {
  showModalBottomSheet(
    context: context,
    builder: (_) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.photo),
          title: const Text('Photo story'),
          onTap: () {
            Navigator.pop(context);
            postStory(context, video: false);
          },
        ),
        ListTile(
          leading: const Icon(Icons.videocam),
          title: const Text('Video story'),
          onTap: () {
            Navigator.pop(context);
            postStory(context, video: true);
          },
        ),
      ]),
    ),
  );
}

// stories newer than 24 hours, grouped by user: uid -> list of docs (oldest first)
Map<String, List<QueryDocumentSnapshot>> _groupStories(
    Iterable<QueryDocumentSnapshot> docs, Set<String> allowed) {
  final cutoff = DateTime.now().subtract(const Duration(hours: 24));
  final out = <String, List<QueryDocumentSnapshot>>{};
  for (final d in docs) {
    final m = d.data() as Map<String, dynamic>;
    final uid = (m['uid'] ?? '').toString();
    if (!allowed.contains(uid)) continue;
    final t = m['createdAt'] as Timestamp?;
    if (t != null && t.toDate().isBefore(cutoff)) continue;
    out.putIfAbsent(uid, () => []).add(d);
  }
  for (final l in out.values) {
    l.sort((a, b) {
      final ta = (a.data() as Map<String, dynamic>)['createdAt'] as Timestamp?;
      final tb = (b.data() as Map<String, dynamic>)['createdAt'] as Timestamp?;
      if (ta == null || tb == null) return 0;
      return ta.compareTo(tb);
    });
  }
  return out;
}

// The row of circles at the top of Home.
class StoriesBar extends StatelessWidget {
  const StoriesBar({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: _fs.collection('users').doc(_me).collection('following').snapshots(),
      builder: (c, fs) {
        final ids = <String>{_me, ...?fs.data?.docs.map((e) => e.id)};
        return StreamBuilder<QuerySnapshot>(
          stream: _fs.collection('stories').snapshots(),
          builder: (c, ss) {
            final groups =
                _groupStories(ss.data?.docs ?? const <QueryDocumentSnapshot>[], ids);
            final others = groups.keys.where((k) => k != _me).toList();
            final myStories = groups[_me];
            return SizedBox(
              height: 104,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                children: [
                  _StoryCircle(
                    uid: _me,
                    label: 'Your story',
                    hasStory: myStories != null,
                    showPlus: true,
                    onTap: () {
                      if (myStories != null) {
                        Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => StoryViewer(stories: myStories)));
                      } else {
                        _pickStoryType(context);
                      }
                    },
                    onPlus: () => _pickStoryType(context),
                  ),
                  for (final uid in others)
                    _StoryCircle(
                      uid: uid,
                      label: ((groups[uid]!.first.data()
                                  as Map<String, dynamic>)['username'] ??
                              'user')
                          .toString(),
                      hasStory: true,
                      seen: groups[uid]!.every((d) => List<String>.from(
                              (d.data() as Map<String, dynamic>)['viewers'] ?? [])
                          .contains(_me)),
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => StoryViewer(stories: groups[uid]!))),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _StoryCircle extends StatelessWidget {
  final String uid;
  final String label;
  final bool hasStory;
  final bool seen;
  final bool showPlus;
  final VoidCallback onTap;
  final VoidCallback? onPlus;
  const _StoryCircle({
    required this.uid,
    required this.label,
    required this.hasStory,
    required this.onTap,
    this.seen = false,
    this.showPlus = false,
    this.onPlus,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: SizedBox(
        width: 70,
        child: Column(children: [
          GestureDetector(
            onTap: onTap,
            child: Stack(alignment: Alignment.bottomRight, children: [
              Container(
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: hasStory && !seen
                      ? const LinearGradient(
                          colors: [_accentLight, _accent, Color(0xFFE040A0)])
                      : null,
                  border: hasStory && seen
                      ? Border.all(color: _muted, width: 2)
                      : null,
                ),
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration:
                      const BoxDecoration(color: _bg, shape: BoxShape.circle),
                  child: _MiniAvatar(uid: uid, radius: 28),
                ),
              ),
              if (showPlus)
                GestureDetector(
                  onTap: onPlus,
                  child: const CircleAvatar(
                    radius: 11,
                    backgroundColor: _bg,
                    child: CircleAvatar(
                        radius: 9,
                        backgroundColor: _accent,
                        child: Icon(Icons.add, size: 14, color: Colors.white)),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 4),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12)),
        ]),
      ),
    );
  }
}

class _MiniAvatar extends StatelessWidget {
  final String uid;
  final double radius;
  const _MiniAvatar({required this.uid, required this.radius});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: _fs.collection('users').doc(uid).snapshots(),
      builder: (c, s) {
        final m = s.data?.data() as Map<String, dynamic>?;
        final url = (m?['photoUrl'] ?? '').toString();
        return CircleAvatar(
          radius: radius,
          backgroundColor: _surface,
          backgroundImage: url.isNotEmpty ? NetworkImage(url) : null,
          child: url.isEmpty ? Icon(Icons.person, size: radius, color: _muted) : null,
        );
      },
    );
  }
}

// Full-screen story player: tap right = next, tap left = back, hold = pause,
// swipe down = close. Photos last 5 seconds, videos play to the end.
class StoryViewer extends StatefulWidget {
  final List<QueryDocumentSnapshot> stories;
  const StoryViewer({super.key, required this.stories});
  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer>
    with SingleTickerProviderStateMixin {
  int _i = 0;
  late AnimationController _anim;
  VideoPlayerController? _vc;

  Map<String, dynamic> get _d =>
      widget.stories[_i].data() as Map<String, dynamic>;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(vsync: this);
    _anim.addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });
    _load();
  }

  Future<void> _load() async {
    _anim.stop();
    _anim.reset();
    await _vc?.dispose();
    _vc = null;
    if (mounted) setState(() {});
    final d = _d;
    // mark as seen
    if (d['uid'] != _me) {
      widget.stories[_i].reference.update({
        'viewers': FieldValue.arrayUnion([_me])
      });
    }
    if (d['type'] == 'video') {
      final vc = VideoPlayerController.networkUrl(Uri.parse(d['url'].toString()));
      _vc = vc;
      await vc.initialize();
      if (!mounted || _vc != vc) return;
      _anim.duration = vc.value.duration;
      vc.play();
      _anim.forward();
      setState(() {});
    } else {
      _anim.duration = const Duration(seconds: 5);
      _anim.forward();
    }
  }

  void _next() {
    if (_i < widget.stories.length - 1) {
      _i++;
      _load();
    } else {
      if (mounted) Navigator.pop(context);
    }
  }

  void _prev() {
    if (_i > 0) _i--;
    _load();
  }

  Future<void> _delete() async {
    _anim.stop();
    await widget.stories[_i].reference.delete();
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _anim.dispose();
    _vc?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final mine = d['uid'] == _me;
    final isVideo = d['type'] == 'video';
    final viewers = List<String>.from(d['viewers'] ?? []);
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTapUp: (t) {
          final w = MediaQuery.of(context).size.width;
          if (t.localPosition.dx < w / 3) {
            _prev();
          } else {
            _next();
          }
        },
        onLongPressStart: (_) {
          _anim.stop();
          _vc?.pause();
        },
        onLongPressEnd: (_) {
          _anim.forward();
          _vc?.play();
        },
        onVerticalDragEnd: (v) {
          if ((v.primaryVelocity ?? 0) > 300) Navigator.pop(context);
        },
        child: Stack(fit: StackFit.expand, children: [
          if (isVideo)
            (_vc != null && _vc!.value.isInitialized)
                ? FittedBox(
                    fit: BoxFit.contain,
                    child: SizedBox(
                        width: _vc!.value.size.width,
                        height: _vc!.value.size.height,
                        child: VideoPlayer(_vc!)))
                : const Center(child: CircularProgressIndicator())
          else
            Image.network(d['url'].toString(),
                fit: BoxFit.contain,
                errorBuilder: (c, e, s) =>
                    const Center(child: Icon(Icons.broken_image, color: _muted)),
                loadingBuilder: (c, w, p) => p == null
                    ? w
                    : const Center(child: CircularProgressIndicator())),
          // progress bars + header
          SafeArea(
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: Row(children: [
                  for (int k = 0; k < widget.stories.length; k++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: k < _i
                              ? Container(height: 3, color: Colors.white)
                              : k == _i
                                  ? AnimatedBuilder(
                                      animation: _anim,
                                      builder: (c, _) => LinearProgressIndicator(
                                          value: _anim.value,
                                          minHeight: 3,
                                          backgroundColor: Colors.white30,
                                          valueColor:
                                              const AlwaysStoppedAnimation(
                                                  Colors.white)))
                                  : Container(height: 3, color: Colors.white30),
                        ),
                      ),
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(children: [
                  _MiniAvatar(uid: d['uid'].toString(), radius: 16),
                  const SizedBox(width: 10),
                  Text((d['username'] ?? 'user').toString(),
                      style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          shadows: [Shadow(blurRadius: 6)])),
                  const Spacer(),
                  if (mine)
                    IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: _delete),
                  IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context)),
                ]),
              ),
            ]),
          ),
          if (mine)
            Positioned(
              left: 16,
              bottom: 24,
              child: SafeArea(
                child: Row(children: [
                  const Icon(Icons.remove_red_eye_outlined, size: 20),
                  const SizedBox(width: 6),
                  Text('${viewers.length} seen'),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
