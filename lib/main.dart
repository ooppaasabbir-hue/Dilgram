// DILGRAM v2 - put this whole file in lib/main.dart
//
// pubspec.yaml -> dependencies (same as before, nothing new):
//   firebase_core: ^3.0.0
//   firebase_auth: ^5.0.0
//   cloud_firestore: ^5.0.0
//   image_picker: ^1.0.0
//   http: ^1.2.0
//   video_player: ^2.8.0
//
// NEW in this version:
//  - Messages tab in bottom bar (chat list)
//  - Pencil button to start a new chat (search users)
//  - Chat screen: text, photo from gallery, photo from camera
//  - Call + video call buttons in chat (UI only, real calling needs Agora/Zego)
//  - Profile picture upload (tap your avatar on Profile)
//  - Everyone's avatar shows on posts, chats and comments
//
// Firestore rules must allow reads/writes on: users, posts, chats (test mode is fine for now)

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';

const cloudName = 'w02rz1p9';
const uploadPreset = 'Dilgram';

final _db = FirebaseFirestore.instance;
String get _myUid => FirebaseAuth.instance.currentUser!.uid;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  runApp(const DilgramApp());
}

// ---------------- HELPERS ----------------
Future<String> uploadMedia(XFile f) async {
  final req = http.MultipartRequest(
      'POST', Uri.parse('https://api.cloudinary.com/v1_1/$cloudName/auto/upload'))
    ..fields['upload_preset'] = uploadPreset
    ..files.add(await http.MultipartFile.fromPath('file', f.path));
  final res = await http.Response.fromStream(await req.send());
  final j = jsonDecode(res.body);
  if (res.statusCode != 200) {
    throw Exception(j['error']?['message'] ?? 'Upload failed');
  }
  return j['secure_url'] as String;
}

void _toast(BuildContext c, String t) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t)));

// Shows a user's profile picture (live from Firestore)
class UserAvatar extends StatelessWidget {
  final String uid;
  final double radius;
  const UserAvatar({super.key, required this.uid, this.radius = 20});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: _db.collection('users').doc(uid).snapshots(),
      builder: (c, s) {
        final m = s.data?.data() as Map<String, dynamic>?;
        final url = (m?['photoUrl'] ?? '').toString();
        return CircleAvatar(
          radius: radius,
          backgroundImage: url.isNotEmpty ? NetworkImage(url) : null,
          child: url.isEmpty ? Icon(Icons.person, size: radius) : null,
        );
      },
    );
  }
}

class DilgramApp extends StatelessWidget {
  const DilgramApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Dilgram',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.pink),
        home: StreamBuilder<User?>(
          stream: FirebaseAuth.instance.authStateChanges(),
          builder: (c, s) => s.hasData ? const HomePage() : const AuthPage(),
        ),
      );
}

// ---------------- LOGIN / SIGNUP ----------------
class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _name = TextEditingController();
  bool _login = true;
  bool _busy = false;

  Future<void> _submit() async {
    setState(() => _busy = true);
    try {
      final auth = FirebaseAuth.instance;
      final email = _email.text.trim();
      final pass = _pass.text.trim();
      if (_login) {
        await auth.signInWithEmailAndPassword(email: email, password: pass);
      } else {
        if (_name.text.trim().isEmpty) {
          _toast(context, 'Enter a username');
          return;
        }
        final cred = await auth.createUserWithEmailAndPassword(
            email: email, password: pass);
        await _db.collection('users').doc(cred.user!.uid).set({
          'username': _name.text.trim(),
          'email': email,
          'photoUrl': '',
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    } on FirebaseAuthException catch (e) {
      _toast(context, e.message ?? 'Error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const Text('Dilgram',
                style: TextStyle(fontSize: 42, fontWeight: FontWeight.bold)),
            const SizedBox(height: 24),
            if (!_login)
              TextField(
                  controller: _name,
                  decoration: const InputDecoration(
                      labelText: 'Username', border: OutlineInputBorder())),
            if (!_login) const SizedBox(height: 12),
            TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                    labelText: 'Email', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextField(
                controller: _pass,
                obscureText: true,
                decoration: const InputDecoration(
                    labelText: 'Password', border: OutlineInputBorder())),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(_login ? 'Log in' : 'Sign up'),
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _login = !_login),
              child: Text(_login
                  ? 'New here? Sign up'
                  : 'Already have an account? Log in'),
            ),
          ]),
        ),
      ),
    );
  }
}

// ---------------- HOME ----------------
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      const FeedPage(),
      const UploadPage(),
      const MessagesPage(),
      const ProfilePage(),
    ];
    final titles = ['Dilgram', 'New post', 'Messages', 'Profile'];
    return Scaffold(
      appBar: AppBar(
          title: Text(titles[_i],
              style: const TextStyle(fontWeight: FontWeight.bold))),
      body: pages[_i],
      floatingActionButton: _i == 2
          ? FloatingActionButton(
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const UsersPage())),
              child: const Icon(Icons.edit),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        onDestinationSelected: (v) => setState(() => _i = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.add_box), label: 'Post'),
          NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline), label: 'Messages'),
          NavigationDestination(icon: Icon(Icons.person), label: 'Profile'),
        ],
      ),
    );
  }
}

// ---------------- FEED ----------------
class FeedPage extends StatelessWidget {
  const FeedPage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: _db
          .collection('posts')
          .orderBy('createdAt', descending: true)
          .snapshots(),
      builder: (c, s) {
        if (s.hasError) return Center(child: Text('Error: ${s.error}'));
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final docs = s.data!.docs;
        if (docs.isEmpty) return const Center(child: Text('No posts yet'));
        return ListView.builder(
          itemCount: docs.length,
          itemBuilder: (c, i) => PostCard(doc: docs[i]),
        );
      },
    );
  }
}

class PostCard extends StatelessWidget {
  final QueryDocumentSnapshot doc;
  const PostCard({super.key, required this.doc});

  @override
  Widget build(BuildContext context) {
    final d = doc.data() as Map<String, dynamic>;
    final uid = _myUid;
    final likes = List<String>.from(d['likes'] ?? []);
    final liked = likes.contains(uid);
    final caption = (d['caption'] ?? '').toString();

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          leading: UserAvatar(uid: (d['uid'] ?? 'none').toString()),
          title: Text(d['username'] ?? 'user',
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
        d['type'] == 'video'
            ? VideoTile(url: d['url'])
            : Image.network(d['url'],
                width: double.infinity,
                fit: BoxFit.cover,
                loadingBuilder: (c, w, p) => p == null
                    ? w
                    : const SizedBox(
                        height: 250,
                        child: Center(child: CircularProgressIndicator()))),
        Row(children: [
          IconButton(
            icon: Icon(liked ? Icons.favorite : Icons.favorite_border,
                color: liked ? Colors.red : null),
            onPressed: () => doc.reference.update({
              'likes': liked
                  ? FieldValue.arrayRemove([uid])
                  : FieldValue.arrayUnion([uid])
            }),
          ),
          Text('${likes.length}'),
          IconButton(
            icon: const Icon(Icons.mode_comment_outlined),
            onPressed: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) => CommentsSheet(postRef: doc.reference),
            ),
          ),
        ]),
        if (caption.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Text('${d['username']}  $caption'),
          ),
      ]),
    );
  }
}

// ---------------- VIDEO ----------------
class VideoTile extends StatefulWidget {
  final String url;
  const VideoTile({super.key, required this.url});
  @override
  State<VideoTile> createState() => _VideoTileState();
}

class _VideoTileState extends State<VideoTile> {
  late VideoPlayerController _c;

  @override
  void initState() {
    super.initState();
    _c = VideoPlayerController.networkUrl(Uri.parse(widget.url))
      ..initialize().then((_) {
        if (mounted) setState(() {});
      });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_c.value.isInitialized) {
      return const SizedBox(
          height: 250, child: Center(child: CircularProgressIndicator()));
    }
    return GestureDetector(
      onTap: () =>
          setState(() => _c.value.isPlaying ? _c.pause() : _c.play()),
      child: AspectRatio(
        aspectRatio: _c.value.aspectRatio,
        child: Stack(alignment: Alignment.center, children: [
          VideoPlayer(_c),
          if (!_c.value.isPlaying)
            const Icon(Icons.play_circle, size: 64, color: Colors.white70),
        ]),
      ),
    );
  }
}

// ---------------- COMMENTS ----------------
class CommentsSheet extends StatefulWidget {
  final DocumentReference postRef;
  const CommentsSheet({super.key, required this.postRef});
  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  final _c = TextEditingController();

  Future<void> _send() async {
    final text = _c.text.trim();
    if (text.isEmpty) return;
    final u = FirebaseAuth.instance.currentUser!;
    final prof = await _db.collection('users').doc(u.uid).get();
    await widget.postRef.collection('comments').add({
      'text': text,
      'uid': u.uid,
      'username': prof.data()?['username'] ?? 'user',
      'createdAt': FieldValue.serverTimestamp(),
    });
    _c.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: 420,
        child: Column(children: [
          const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Comments',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: widget.postRef
                  .collection('comments')
                  .orderBy('createdAt')
                  .snapshots(),
              builder: (c, s) {
                if (!s.hasData) return const SizedBox();
                final docs = s.data!.docs;
                if (docs.isEmpty) {
                  return const Center(child: Text('No comments yet'));
                }
                return ListView(
                  children: docs.map((x) {
                    final m = x.data() as Map<String, dynamic>;
                    return ListTile(
                      dense: true,
                      leading: UserAvatar(
                          uid: (m['uid'] ?? 'none').toString(), radius: 16),
                      title: Text(m['username'] ?? 'user',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(m['text'] ?? ''),
                    );
                  }).toList(),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              Expanded(
                  child: TextField(
                      controller: _c,
                      decoration: const InputDecoration(
                          hintText: 'Add a comment...',
                          border: OutlineInputBorder()))),
              IconButton(icon: const Icon(Icons.send), onPressed: _send),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ---------------- UPLOAD POST ----------------
class UploadPage extends StatefulWidget {
  const UploadPage({super.key});
  @override
  State<UploadPage> createState() => _UploadPageState();
}

class _UploadPageState extends State<UploadPage> {
  final _cap = TextEditingController();
  XFile? _file;
  bool _video = false;
  bool _busy = false;

  Future<void> _pick(bool video) async {
    final p = ImagePicker();
    final f = video
        ? await p.pickVideo(source: ImageSource.gallery)
        : await p.pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (f != null) {
      setState(() {
        _file = f;
        _video = video;
      });
    }
  }

  Future<void> _post() async {
    if (_file == null) {
      _toast(context, 'Pick a photo or video first');
      return;
    }
    setState(() => _busy = true);
    try {
      final url = await uploadMedia(_file!);
      final prof = await _db.collection('users').doc(_myUid).get();
      await _db.collection('posts').add({
        'url': url,
        'type': _video ? 'video' : 'image',
        'caption': _cap.text.trim(),
        'uid': _myUid,
        'username': prof.data()?['username'] ?? 'user',
        'likes': [],
        'createdAt': FieldValue.serverTimestamp(),
      });
      setState(() {
        _file = null;
        _cap.clear();
      });
      if (mounted) _toast(context, 'Posted!');
    } catch (e) {
      if (mounted) _toast(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(children: [
        Row(children: [
          Expanded(
              child: OutlinedButton.icon(
                  onPressed: () => _pick(false),
                  icon: const Icon(Icons.photo),
                  label: const Text('Photo'))),
          const SizedBox(width: 12),
          Expanded(
              child: OutlinedButton.icon(
                  onPressed: () => _pick(true),
                  icon: const Icon(Icons.videocam),
                  label: const Text('Video'))),
        ]),
        const SizedBox(height: 16),
        if (_file != null)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
                border: Border.all(color: Colors.grey),
                borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              Icon(_video ? Icons.videocam : Icons.photo),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(_file!.name, overflow: TextOverflow.ellipsis)),
            ]),
          ),
        const SizedBox(height: 16),
        TextField(
            controller: _cap,
            maxLines: 3,
            decoration: const InputDecoration(
                labelText: 'Caption', border: OutlineInputBorder())),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton(
            onPressed: _busy ? null : _post,
            child: _busy
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Post'),
          ),
        ),
      ]),
    );
  }
}

// ---------------- MESSAGES (CHAT LIST) ----------------
class MessagesPage extends StatelessWidget {
  const MessagesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream:
          _db.collection('chats').where('users', arrayContains: _myUid).snapshots(),
      builder: (c, s) {
        if (s.hasError) return Center(child: Text('Error: ${s.error}'));
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final docs = s.data!.docs.toList();
        // newest chat first (sorted here so no Firestore index is needed)
        docs.sort((a, b) {
          final ta = (a.data() as Map<String, dynamic>)['lastTime'] as Timestamp?;
          final tb = (b.data() as Map<String, dynamic>)['lastTime'] as Timestamp?;
          if (ta == null && tb == null) return 0;
          if (ta == null) return -1;
          if (tb == null) return 1;
          return tb.compareTo(ta);
        });
        if (docs.isEmpty) {
          return const Center(
              child: Text('No messages yet\nTap the pencil to start a chat',
                  textAlign: TextAlign.center));
        }
        return ListView.builder(
          itemCount: docs.length,
          itemBuilder: (c, i) => _ChatTile(doc: docs[i]),
        );
      },
    );
  }
}

class _ChatTile extends StatelessWidget {
  final QueryDocumentSnapshot doc;
  const _ChatTile({required this.doc});

  @override
  Widget build(BuildContext context) {
    final d = doc.data() as Map<String, dynamic>;
    final users = List<String>.from(d['users'] ?? []);
    final otherUid = users.firstWhere((u) => u != _myUid, orElse: () => '');
    if (otherUid.isEmpty) return const SizedBox();
    return StreamBuilder<DocumentSnapshot>(
      stream: _db.collection('users').doc(otherUid).snapshots(),
      builder: (c, s) {
        final m = s.data?.data() as Map<String, dynamic>?;
        final name = (m?['username'] ?? 'user').toString();
        return ListTile(
          leading: UserAvatar(uid: otherUid, radius: 24),
          title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text((d['lastMessage'] ?? '').toString(),
              maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => ChatPage(otherUid: otherUid, otherName: name))),
        );
      },
    );
  }
}

// ---------------- PICK A USER TO CHAT ----------------
class UsersPage extends StatefulWidget {
  const UsersPage({super.key});
  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New message')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
            decoration: const InputDecoration(
                hintText: 'Search username',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder()),
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: _db.collection('users').snapshots(),
            builder: (c, s) {
              if (s.hasError) return Center(child: Text('Error: ${s.error}'));
              if (!s.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final list = s.data!.docs.where((x) {
                if (x.id == _myUid) return false;
                final n = ((x.data() as Map<String, dynamic>)['username'] ?? '')
                    .toString()
                    .toLowerCase();
                return n.contains(_q);
              }).toList();
              if (list.isEmpty) return const Center(child: Text('No users found'));
              return ListView.builder(
                itemCount: list.length,
                itemBuilder: (c, i) {
                  final x = list[i];
                  final name =
                      ((x.data() as Map<String, dynamic>)['username'] ?? 'user')
                          .toString();
                  return ListTile(
                    leading: UserAvatar(uid: x.id, radius: 22),
                    title: Text(name),
                    onTap: () => Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(
                            builder: (_) =>
                                ChatPage(otherUid: x.id, otherName: name))),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}

// ---------------- CHAT SCREEN ----------------
class ChatPage extends StatefulWidget {
  final String otherUid;
  final String otherName;
  const ChatPage({super.key, required this.otherUid, required this.otherName});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _c = TextEditingController();
  bool _busy = false;

  String get _chatId {
    final ids = [_myUid, widget.otherUid]..sort();
    return ids.join('_');
  }

  DocumentReference get _chatRef => _db.collection('chats').doc(_chatId);

  Future<void> _send({String? text, String? image}) async {
    final last = image != null ? 'Photo' : text!;
    await _chatRef.set({
      'users': [_myUid, widget.otherUid],
      'lastMessage': last,
      'lastTime': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await _chatRef.collection('messages').add({
      'from': _myUid,
      'text': text ?? '',
      'image': image ?? '',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _sendText() async {
    final t = _c.text.trim();
    if (t.isEmpty) return;
    _c.clear();
    try {
      await _send(text: t);
    } catch (e) {
      if (mounted) _toast(context, 'Error: $e');
    }
  }

  Future<void> _sendPhoto(ImageSource src) async {
    final f = await ImagePicker().pickImage(source: src, imageQuality: 80);
    if (f == null) return;
    setState(() => _busy = true);
    try {
      final url = await uploadMedia(f);
      await _send(image: url);
    } catch (e) {
      if (mounted) _toast(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _call(String kind) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('$kind with ${widget.otherName}'),
        content: const Text(
            'Calling needs a calling service like Agora or ZegoCloud. '
            'The button is ready, the real call gets connected next.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('OK'))
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(children: [
          UserAvatar(uid: widget.otherUid, radius: 18),
          const SizedBox(width: 10),
          Expanded(
              child: Text(widget.otherName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
        actions: [
          IconButton(
              icon: const Icon(Icons.call), onPressed: () => _call('Voice call')),
          IconButton(
              icon: const Icon(Icons.videocam),
              onPressed: () => _call('Video call')),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: _chatRef
                .collection('messages')
                .orderBy('createdAt', descending: true)
                .snapshots(),
            builder: (c, s) {
              if (s.hasError) return Center(child: Text('Error: ${s.error}'));
              if (!s.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = s.data!.docs;
              if (docs.isEmpty) {
                return const Center(child: Text('Say hi \u{1F44B}'));
              }
              return ListView.builder(
                reverse: true,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: docs.length,
                itemBuilder: (c, i) {
                  final m = docs[i].data() as Map<String, dynamic>;
                  final mine = m['from'] == _myUid;
                  final img = (m['image'] ?? '').toString();
                  return Align(
                    alignment:
                        mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin:
                          const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                      padding: img.isNotEmpty
                          ? const EdgeInsets.all(4)
                          : const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                      constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(context).size.width * 0.72),
                      decoration: BoxDecoration(
                        color: mine ? cs.primary : Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: img.isNotEmpty
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.network(img,
                                  loadingBuilder: (c, w, p) => p == null
                                      ? w
                                      : const SizedBox(
                                          height: 160,
                                          width: 160,
                                          child: Center(
                                              child:
                                                  CircularProgressIndicator()))),
                            )
                          : Text((m['text'] ?? '').toString(),
                              style: TextStyle(
                                  color: mine ? cs.onPrimary : Colors.black87)),
                    ),
                  );
                },
              );
            },
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
            child: Row(children: [
              IconButton(
                  icon: const Icon(Icons.camera_alt),
                  onPressed: _busy ? null : () => _sendPhoto(ImageSource.camera)),
              IconButton(
                  icon: const Icon(Icons.photo),
                  onPressed:
                      _busy ? null : () => _sendPhoto(ImageSource.gallery)),
              Expanded(
                child: TextField(
                  controller: _c,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _sendText(),
                  decoration: InputDecoration(
                    hintText: 'Message...',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24)),
                  ),
                ),
              ),
              IconButton(
                  icon: Icon(Icons.send, color: cs.primary),
                  onPressed: _sendText),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ---------------- PROFILE ----------------
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool _busy = false;

  Future<void> _changePfp() async {
    final f = await ImagePicker()
        .pickImage(source: ImageSource.gallery, imageQuality: 80, maxWidth: 800);
    if (f == null) return;
    setState(() => _busy = true);
    try {
      final url = await uploadMedia(f);
      await _db
          .collection('users')
          .doc(_myUid)
          .set({'photoUrl': url}, SetOptions(merge: true));
      if (mounted) _toast(context, 'Profile picture updated');
    } catch (e) {
      if (mounted) _toast(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = FirebaseAuth.instance.currentUser!;
    return StreamBuilder<DocumentSnapshot>(
      stream: _db.collection('users').doc(u.uid).snapshots(),
      builder: (c, s) {
        final m = s.data?.data() as Map<String, dynamic>?;
        final name = (m?['username'] ?? '').toString();
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            GestureDetector(
              onTap: _busy ? null : _changePfp,
              child: Stack(alignment: Alignment.bottomRight, children: [
                _busy
                    ? const CircleAvatar(
                        radius: 50, child: CircularProgressIndicator())
                    : UserAvatar(uid: u.uid, radius: 50),
                CircleAvatar(
                  radius: 16,
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  child: const Icon(Icons.camera_alt,
                      size: 16, color: Colors.white),
                ),
              ]),
            ),
            const SizedBox(height: 12),
            Text(name,
                style:
                    const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            Text(u.email ?? ''),
            const SizedBox(height: 24),
            FilledButton.tonal(
              onPressed: () => FirebaseAuth.instance.signOut(),
              child: const Text('Log out'),
            ),
          ]),
        );
      },
    );
  }
}
