// DILGRAM - put this whole file in lib/main.dart
//
// pubspec.yaml -> dependencies:
//   firebase_core: ^3.0.0
//   firebase_auth: ^5.0.0
//   cloud_firestore: ^5.0.0
//   image_picker: ^1.0.0
//   http: ^1.2.0
//   video_player: ^2.8.0
//
// Also needed:
//  1. google-services.json inside android/app/
//  2. Firebase console: Authentication > Email/Password ON, Firestore Database created
//  3. Cloudinary: upload preset "Dilgram" must be set to UNSIGNED
//  4. Android minSdkVersion 23 or higher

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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  runApp(const DilgramApp());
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

  void _msg(String t) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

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
          _msg('Enter a username');
          return;
        }
        final cred = await auth.createUserWithEmailAndPassword(
            email: email, password: pass);
        await FirebaseFirestore.instance
            .collection('users')
            .doc(cred.user!.uid)
            .set({
          'username': _name.text.trim(),
          'email': email,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    } on FirebaseAuthException catch (e) {
      _msg(e.message ?? 'Error');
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
    final pages = [const FeedPage(), const UploadPage(), const ProfilePage()];
    return Scaffold(
      appBar: AppBar(
          title: const Text('Dilgram',
              style: TextStyle(fontWeight: FontWeight.bold))),
      body: pages[_i],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        onDestinationSelected: (v) => setState(() => _i = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.add_box), label: 'Post'),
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
      stream: FirebaseFirestore.instance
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
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final likes = List<String>.from(d['likes'] ?? []);
    final liked = likes.contains(uid);
    final caption = (d['caption'] ?? '').toString();

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.person)),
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
    final prof =
        await FirebaseFirestore.instance.collection('users').doc(u.uid).get();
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

  void _msg(String t) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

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
      _msg('Pick a photo or video first');
      return;
    }
    setState(() => _busy = true);
    try {
      final req = http.MultipartRequest(
          'POST',
          Uri.parse(
              'https://api.cloudinary.com/v1_1/$cloudName/auto/upload'))
        ..fields['upload_preset'] = uploadPreset
        ..files.add(await http.MultipartFile.fromPath('file', _file!.path));
      final res = await http.Response.fromStream(await req.send());
      final j = jsonDecode(res.body);
      if (res.statusCode != 200) {
        throw Exception(j['error']?['message'] ?? 'Upload failed');
      }
      final u = FirebaseAuth.instance.currentUser!;
      final prof =
          await FirebaseFirestore.instance.collection('users').doc(u.uid).get();
      await FirebaseFirestore.instance.collection('posts').add({
        'url': j['secure_url'],
        'type': _video ? 'video' : 'image',
        'caption': _cap.text.trim(),
        'uid': u.uid,
        'username': prof.data()?['username'] ?? 'user',
        'likes': [],
        'createdAt': FieldValue.serverTimestamp(),
      });
      setState(() {
        _file = null;
        _cap.clear();
      });
      _msg('Posted!');
    } catch (e) {
      _msg('Error: $e');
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

// ---------------- PROFILE ----------------
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    final u = FirebaseAuth.instance.currentUser!;
    return FutureBuilder<DocumentSnapshot>(
      future: FirebaseFirestore.instance.collection('users').doc(u.uid).get(),
      builder: (c, s) {
        final name = (s.data?.data() as Map<String, dynamic>?)?['username'] ?? '';
        return Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircleAvatar(radius: 40, child: Icon(Icons.person, size: 40)),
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
