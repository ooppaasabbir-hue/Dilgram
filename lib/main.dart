// DILGRAM v4 (Instagram-style dark UI) - put this whole file in lib/main.dart
//
// pubspec.yaml -> dependencies (same as before, nothing new):
//   firebase_core, firebase_auth, cloud_firestore, image_picker, http, video_player
//
// WHAT IS IN THIS VERSION
//  - Dark Instagram look, bottom bar with 5 icons and no labels:
//    Home, Reels, Messages, Search, Profile photo
//  - Home feed shows posts of people you follow + your own posts
//  - Reels tab: swipe up/down through video posts
//  - Search tab: explore grid of all posts, search users by username
//  - Real follow system: Follow / Following button, live followers + following counts
//  - Profile: posts / followers / following, Edit profile, Share profile, post grid,
//    "Follow some accounts" suggestions
//  - Other people's profiles: Follow + Message buttons
//  - DMs: chat list, new chat, text + photo messages, call buttons (UI only)
//  - Profile photo upload (tap your photo)
//  - NEW v4: Forgot password (reset link on email) on the login screen
//  - NEW v4: Profile has 4 tabs: Posts grid, Reels (own videos), Reposts, Tagged
//  - NEW v4: Repost button on every post and reel; reposts show on your profile
//    and in your followers' home feed with 'username reposted'
//
// Firestore rules must allow read/write on: users (and its subcollections
// followers / following), posts, chats. Test mode is fine for now.

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';
import 'calls.dart';
import 'extras.dart';

const cloudName = 'w02rz1p9';
const uploadPreset = 'Dilgram';

const kBg = Color(0xFF0B0F17);
const kSurface = Color(0xFF232830);
const kAccent = Color(0xFF4C5FEF);
const kAccentLight = Color(0xFF7C8CFF);
const kMuted = Color(0xFF9AA0AB);
const kLine = Color(0xFF1E232C);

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

// newest first, sorted here so Firestore needs no extra index
List<QueryDocumentSnapshot> _newestFirst(Iterable<QueryDocumentSnapshot> docs,
    [String key = 'createdAt']) {
  final l = docs.toList();
  l.sort((a, b) {
    final ta = (a.data() as Map<String, dynamic>)[key] as Timestamp?;
    final tb = (b.data() as Map<String, dynamic>)[key] as Timestamp?;
    if (ta == null && tb == null) return 0;
    if (ta == null) return -1;
    if (tb == null) return 1;
    return tb.compareTo(ta);
  });
  return l;
}

// Cloudinary gives a picture of a video if you swap the extension for .jpg
String thumbUrl(Map<String, dynamic> d) {
  final u = (d['url'] ?? '').toString();
  if (d['type'] == 'video') {
    final i = u.lastIndexOf('.');
    if (i > u.lastIndexOf('/')) return '${u.substring(0, i)}.jpg';
  }
  return u;
}

Future<void> toggleFollow(String target, bool following) async {
  final me = _myUid;
  final mine = _db.collection('users').doc(me).collection('following').doc(target);
  final theirs = _db.collection('users').doc(target).collection('followers').doc(me);
  final b = _db.batch();
  if (following) {
    b.delete(mine);
    b.delete(theirs);
  } else {
    b.set(mine, {'at': FieldValue.serverTimestamp()});
    b.set(theirs, {'at': FieldValue.serverTimestamp()});
  }
  await b.commit();
}

// Repost: users/{me}/reposts/{postId} + posts/{postId}/reposts/{me}
Future<void> toggleRepost(String postId, bool reposted) async {
  final me = _myUid;
  final mine = _db.collection('users').doc(me).collection('reposts').doc(postId);
  final onPost = _db.collection('posts').doc(postId).collection('reposts').doc(me);
  final b = _db.batch();
  if (reposted) {
    b.delete(mine);
    b.delete(onPost);
  } else {
    b.set(mine, {'at': FieldValue.serverTimestamp()});
    b.set(onPost, {'at': FieldValue.serverTimestamp()});
  }
  await b.commit();
}

// Small repost button + live count, used under posts and on reels
class RepostButton extends StatelessWidget {
  final String postId;
  final double size;
  final bool showCount;
  const RepostButton(
      {super.key, required this.postId, this.size = 26, this.showCount = false});

  @override
  Widget build(BuildContext context) {
    final onPost = _db.collection('posts').doc(postId).collection('reposts');
    return StreamBuilder<QuerySnapshot>(
      stream: onPost.snapshots(),
      builder: (c, s) {
        final docs = s.data?.docs ?? const <QueryDocumentSnapshot>[];
        final on = docs.any((x) => x.id == _myUid);
        final btn = IconButton(
          icon: Icon(Icons.repeat,
              size: size, color: on ? const Color(0xFF3DDC84) : null),
          onPressed: () async {
            await toggleRepost(postId, on);
            if (context.mounted) {
              _toast(context, on ? 'Repost removed' : 'Reposted to your profile');
            }
          },
        );
        if (!showCount) return btn;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          btn,
          Text('${docs.length}'),
        ]);
      },
    );
  }
}

Future<void> pickAndUploadPfp(BuildContext context) async {
  final f = await ImagePicker()
      .pickImage(source: ImageSource.gallery, imageQuality: 80, maxWidth: 800);
  if (f == null) return;
  try {
    final url = await uploadMedia(f);
    await _db
        .collection('users')
        .doc(_myUid)
        .set({'photoUrl': url}, SetOptions(merge: true));
    if (context.mounted) _toast(context, 'Profile photo updated');
  } catch (e) {
    if (context.mounted) _toast(context, 'Error: $e');
  }
}

void openProfile(BuildContext context, String uid) {
  Navigator.push(
      context, MaterialPageRoute(builder: (_) => UserProfilePage(uid: uid)));
}

// ---------------- SMALL WIDGETS ----------------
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
          backgroundColor: kSurface,
          backgroundImage: url.isNotEmpty ? NetworkImage(url) : null,
          child: url.isEmpty
              ? Icon(Icons.person, size: radius, color: kMuted)
              : null,
        );
      },
    );
  }
}

class FollowButton extends StatelessWidget {
  final String target;
  final double? width;
  const FollowButton({super.key, required this.target, this.width});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: _db
          .collection('users')
          .doc(_myUid)
          .collection('following')
          .doc(target)
          .snapshots(),
      builder: (c, s) {
        final f = s.data?.exists ?? false;
        return SizedBox(
          width: width,
          height: 34,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: f ? kSurface : kAccent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () => toggleFollow(target, f),
            child: Text(f ? 'Following' : 'Follow',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        );
      },
    );
  }
}

class _GreyBtn extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _GreyBtn(this.label, this.onTap);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: kSurface,
          foregroundColor: Colors.white,
          padding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        onPressed: onTap,
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final int n;
  final String label;
  const _Stat(this.n, this.label);

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$n',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text(label, style: const TextStyle(fontSize: 14)),
        ],
      );
}

class _CountStat extends StatelessWidget {
  final Stream<QuerySnapshot> stream;
  final String single;
  final String plural;
  const _CountStat(
      {required this.stream, required this.single, required this.plural});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: stream,
      builder: (c, s) {
        final n = s.data?.size ?? 0;
        return _Stat(n, n == 1 ? single : plural);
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
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          scaffoldBackgroundColor: kBg,
          colorScheme: const ColorScheme.dark(primary: kAccent, surface: kBg),
          appBarTheme: const AppBarTheme(
              backgroundColor: kBg,
              elevation: 0,
              scrolledUnderElevation: 0,
              centerTitle: false),
        ),
        home: StreamBuilder<User?>(
          stream: FirebaseAuth.instance.authStateChanges(),
          builder: (c, s) => s.hasData
              ? const IncomingCallWrapper(child: HomePage())
              : const AuthPage(),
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

  Future<void> _forgot() async {
    final email = _email.text.trim();
    if (email.isEmpty) {
      _toast(context, 'Type your email above first');
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) {
        _toast(context, 'Reset link sent to $email (check spam too)');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) _toast(context, e.message ?? 'Error');
    }
  }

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
          'name': '',
          'bio': '',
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
                style: TextStyle(fontSize: 42, fontWeight: FontWeight.w800)),
            const SizedBox(height: 28),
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
                style: FilledButton.styleFrom(
                    backgroundColor: kAccent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10))),
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(_login ? 'Log in' : 'Sign up'),
              ),
            ),
            if (_login)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _forgot,
                  child: const Text('Forgot password?',
                      style: TextStyle(color: kAccentLight)),
                ),
              ),
            TextButton(
              onPressed: () => setState(() => _login = !_login),
              child: Text(
                  _login ? 'New here? Sign up' : 'Already have an account? Log in',
                  style: const TextStyle(color: kAccentLight)),
            ),
          ]),
        ),
      ),
    );
  }
}

// ---------------- HOME + BOTTOM BAR ----------------
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _i = 0;

  PreferredSizeWidget? _appBar() {
    switch (_i) {
      case 0:
        return AppBar(
          title: const Text('Dilgram',
              style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  fontStyle: FontStyle.italic)),
          actions: [
            IconButton(
                icon: const Icon(Icons.add_box_outlined, size: 28),
                onPressed: () => showModalBottomSheet(
                      context: context,
                      builder: (_) => SafeArea(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          ListTile(
                            leading: const Icon(Icons.grid_on),
                            title: const Text('Post'),
                            onTap: () {
                              Navigator.pop(context);
                              Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const UploadPage()));
                            },
                          ),
                          ListTile(
                            leading: const Icon(Icons.add_circle_outline),
                            title: const Text('Story'),
                            onTap: () {
                              Navigator.pop(context);
                              postStory(context, video: false);
                            },
                          ),
                          ListTile(
                            leading: const Icon(Icons.videocam_outlined),
                            title: const Text('Video story'),
                            onTap: () {
                              Navigator.pop(context);
                              postStory(context, video: true);
                            },
                          ),
                        ]),
                      ),
                    )),
          ],
        );
      case 1:
        return AppBar(
            title: const Text('Reels',
                style: TextStyle(fontWeight: FontWeight.w700)));
      case 2:
        return AppBar(
          title: const Text('Messages',
              style: TextStyle(fontWeight: FontWeight.w700)),
          actions: [
            IconButton(
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const UsersPage(chat: true)))),
          ],
        );
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      FeedPage(onFindPeople: () => setState(() => _i = 3)),
      const ReelsPage(),
      const MessagesPage(),
      const SearchPage(),
      const ProfilePage(),
    ];
    return Scaffold(
      appBar: _appBar(),
      body: _i >= 3 ? SafeArea(bottom: false, child: pages[_i]) : pages[_i],
      bottomNavigationBar: _NavBar(index: _i, onTap: (v) => setState(() => _i = v)),
    );
  }
}

class _NavBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;
  const _NavBar({required this.index, required this.onTap});

  Widget _item(int i, Widget child) => Expanded(
        child: InkWell(
          onTap: () => onTap(i),
          child: Center(child: child),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
          color: kBg, border: Border(top: BorderSide(color: kLine))),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 56,
          child: Row(children: [
            _item(0, Icon(index == 0 ? Icons.home_filled : Icons.home_outlined, size: 29)),
            _item(1, Icon(index == 1 ? Icons.smart_display : Icons.smart_display_outlined, size: 28)),
            _item(
                2,
                Transform.rotate(
                    angle: -0.5,
                    child: Icon(index == 2 ? Icons.send : Icons.send_outlined, size: 26))),
            _item(3, Icon(Icons.search, size: index == 3 ? 32 : 28)),
            _item(
                4,
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: index == 4 ? Colors.white : Colors.transparent,
                          width: 2)),
                  child: UserAvatar(uid: _myUid, radius: 12),
                )),
          ]),
        ),
      ),
    );
  }
}

// ---------------- FEED ----------------
class _FeedItem {
  final DocumentSnapshot doc;
  final String? by; // username who reposted, null = normal post
  final Timestamp? time;
  _FeedItem(this.doc, this.by, this.time);
}

class FeedPage extends StatelessWidget {
  final VoidCallback onFindPeople;
  const FeedPage({super.key, required this.onFindPeople});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: _db.collection('users').doc(_myUid).collection('following').snapshots(),
      builder: (c, fs) {
        final ids = <String>{_myUid, ...?fs.data?.docs.map((e) => e.id)};
        return StreamBuilder<QuerySnapshot>(
          stream: _db
              .collection('posts')
              .orderBy('createdAt', descending: true)
              .snapshots(),
          builder: (c, s) {
            if (s.hasError) return Center(child: Text('Error: ${s.error}'));
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            final all = s.data!.docs;
            return Column(children: [
              const StoriesBar(),
              Expanded(
                  child: _FeedWithReposts(
                      all: all, ids: ids, onFindPeople: onFindPeople)),
            ]);
          },
        );
      },
    );
  }
}

// Collects reposts of every followed person (one small stream per person)
class _FeedWithReposts extends StatefulWidget {
  final List<QueryDocumentSnapshot> all;
  final Set<String> ids;
  final VoidCallback onFindPeople;
  const _FeedWithReposts(
      {required this.all, required this.ids, required this.onFindPeople});
  @override
  State<_FeedWithReposts> createState() => _FeedWithRepostsState();
}

class _FeedWithRepostsState extends State<_FeedWithReposts> {
  // uid -> list of (postId, time)
  final Map<String, List<MapEntry<String, Timestamp?>>> _reps = {};
  final Map<String, dynamic> _subs = {};
  final Map<String, String> _names = {};

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _FeedWithReposts old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    for (final uid in widget.ids) {
      if (_subs.containsKey(uid)) continue;
      _subs[uid] = _db
          .collection('users')
          .doc(uid)
          .collection('reposts')
          .snapshots()
          .listen((q) {
        _reps[uid] = q.docs
            .map((d) => MapEntry(d.id, (d.data()['at']) as Timestamp?))
            .toList();
        if (mounted) setState(() {});
      });
      _db.collection('users').doc(uid).get().then((d) {
        _names[uid] = (d.data()?['username'] ?? 'user').toString();
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    for (final s in _subs.values) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final byId = {for (final d in widget.all) d.id: d};
    final items = <_FeedItem>[];
    for (final d in widget.all) {
      final m = d.data() as Map<String, dynamic>;
      if (widget.ids.contains(m['uid'])) {
        items.add(_FeedItem(d, null, m['createdAt'] as Timestamp?));
      }
    }
    for (final uid in widget.ids) {
      for (final e in _reps[uid] ?? const <MapEntry<String, Timestamp?>>[]) {
        final d = byId[e.key];
        if (d == null) continue;
        // do not show your own repost of a post that is already in your feed twice
        items.add(_FeedItem(d, uid == _myUid ? 'You' : (_names[uid] ?? 'user'), e.value));
      }
    }
    items.sort((a, b) {
      if (a.time == null && b.time == null) return 0;
      if (a.time == null) return -1;
      if (b.time == null) return 1;
      return b.time!.compareTo(a.time!);
    });

    if (items.isEmpty) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.people_outline, size: 64, color: kMuted),
          const SizedBox(height: 12),
          const Text('Follow people to see their posts here',
              style: TextStyle(fontSize: 16)),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: kAccent, foregroundColor: Colors.white),
            onPressed: widget.onFindPeople,
            child: const Text('Find people'),
          ),
        ]),
      );
    }
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (c, i) => PostCard(
          key: ValueKey('${items[i].doc.id}_${items[i].by}'),
          doc: items[i].doc,
          repostedBy: items[i].by),
    );
  }
}

class PostCard extends StatelessWidget {
  final DocumentSnapshot doc;
  final String? repostedBy; // username shown as "x reposted"
  const PostCard({super.key, required this.doc, this.repostedBy});

  @override
  Widget build(BuildContext context) {
    final d = doc.data() as Map<String, dynamic>? ?? {};
    final me = _myUid;
    final likes = List<String>.from(d['likes'] ?? []);
    final liked = likes.contains(me);
    final caption = (d['caption'] ?? '').toString();
    final owner = (d['uid'] ?? '').toString();
    final url = (d['url'] ?? '').toString();

    void like() {
      if (!liked) {
        doc.reference.update({'likes': FieldValue.arrayUnion([me])});
      }
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (repostedBy != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
          child: Row(children: [
            const Icon(Icons.repeat, size: 16, color: kMuted),
            const SizedBox(width: 6),
            Text('$repostedBy reposted',
                style: const TextStyle(color: kMuted, fontSize: 13)),
          ]),
        ),
      InkWell(
        onTap: owner.isEmpty ? null : () => openProfile(context, owner),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            UserAvatar(uid: owner.isEmpty ? 'none' : owner, radius: 16),
            const SizedBox(width: 10),
            Text((d['username'] ?? 'user').toString(),
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
      d['type'] == 'video'
          ? VideoTile(url: url)
          : GestureDetector(
              onDoubleTap: like,
              child: Image.network(url,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (c, e, s) => Container(
                      height: 250,
                      color: kSurface,
                      child: const Icon(Icons.broken_image, color: kMuted)),
                  loadingBuilder: (c, w, p) => p == null
                      ? w
                      : const SizedBox(
                          height: 250,
                          child: Center(child: CircularProgressIndicator()))),
            ),
      Row(children: [
        IconButton(
          icon: Icon(liked ? Icons.favorite : Icons.favorite_border,
              color: liked ? Colors.red : null, size: 28),
          onPressed: () => doc.reference.update({
            'likes': liked
                ? FieldValue.arrayRemove([me])
                : FieldValue.arrayUnion([me])
          }),
        ),
        IconButton(
          icon: const Icon(Icons.mode_comment_outlined, size: 26),
          onPressed: () => showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            builder: (_) => CommentsSheet(postRef: doc.reference),
          ),
        ),
        RepostButton(postId: doc.id),
      ]),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Text('${likes.length} ${likes.length == 1 ? 'like' : 'likes'}',
            style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
      if (caption.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
          child: Text.rich(TextSpan(children: [
            TextSpan(
                text: '${d['username'] ?? 'user'}  ',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            TextSpan(text: caption),
          ])),
        ),
      InkWell(
        onTap: () => showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          builder: (_) => CommentsSheet(postRef: doc.reference),
        ),
        child: const Padding(
          padding: EdgeInsets.fromLTRB(14, 6, 14, 16),
          child: Text('View comments', style: TextStyle(color: kMuted)),
        ),
      ),
    ]);
  }
}

class PostViewPage extends StatelessWidget {
  final DocumentReference ref;
  const PostViewPage({super.key, required this.ref});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Post')),
      body: StreamBuilder<DocumentSnapshot>(
        stream: ref.snapshots(),
        builder: (c, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          if (!s.data!.exists) return const Center(child: Text('Post not found'));
          return SingleChildScrollView(child: PostCard(doc: s.data!));
        },
      ),
    );
  }
}

// ---------------- VIDEO (inside feed) ----------------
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
      onTap: () => setState(() {
        if (_c.value.isPlaying) {
          _c.pause();
        } else {
          _c.play();
        }
      }),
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

// ---------------- REELS ----------------
class ReelsPage extends StatelessWidget {
  const ReelsPage({super.key});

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
        final docs = s.data!.docs
            .where((x) => (x.data() as Map<String, dynamic>)['type'] == 'video')
            .toList();
        if (docs.isEmpty) return const Center(child: Text('No reels yet'));
        return PageView.builder(
          scrollDirection: Axis.vertical,
          itemCount: docs.length,
          itemBuilder: (c, i) =>
              ReelItem(key: ValueKey(docs[i].id), doc: docs[i]),
        );
      },
    );
  }
}

class ReelItem extends StatefulWidget {
  final DocumentSnapshot doc;
  const ReelItem({super.key, required this.doc});
  @override
  State<ReelItem> createState() => _ReelItemState();
}

class _ReelItemState extends State<ReelItem> {
  late VideoPlayerController _c;

  Map<String, dynamic> get _d =>
      widget.doc.data() as Map<String, dynamic>? ?? {};

  @override
  void initState() {
    super.initState();
    _c = VideoPlayerController.networkUrl(Uri.parse((_d['url'] ?? '').toString()))
      ..setLooping(true)
      ..initialize().then((_) {
        if (mounted) {
          setState(() {});
          _c.play();
        }
      });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final likes = List<String>.from(_d['likes'] ?? []);
    final liked = likes.contains(_myUid);
    final caption = (_d['caption'] ?? '').toString();
    final ready = _c.value.isInitialized;
    return GestureDetector(
      onTap: () {
        if (!ready) return;
        setState(() {
          if (_c.value.isPlaying) {
            _c.pause();
          } else {
            _c.play();
          }
        });
      },
      child: Container(
        color: Colors.black,
        child: Stack(fit: StackFit.expand, children: [
          if (ready)
            FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                  width: _c.value.size.width,
                  height: _c.value.size.height,
                  child: VideoPlayer(_c)),
            )
          else
            const Center(child: CircularProgressIndicator()),
          if (ready && !_c.value.isPlaying)
            const Center(
                child: Icon(Icons.play_arrow, size: 80, color: Colors.white70)),
          Positioned(
            right: 8,
            bottom: 24,
            child: Column(children: [
              IconButton(
                icon: Icon(liked ? Icons.favorite : Icons.favorite_border,
                    color: liked ? Colors.red : Colors.white, size: 32),
                onPressed: () => widget.doc.reference.update({
                  'likes': liked
                      ? FieldValue.arrayRemove([_myUid])
                      : FieldValue.arrayUnion([_myUid])
                }),
              ),
              Text('${likes.length}'),
              const SizedBox(height: 8),
              IconButton(
                icon: const Icon(Icons.mode_comment_outlined,
                    color: Colors.white, size: 30),
                onPressed: () => showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => CommentsSheet(postRef: widget.doc.reference),
                ),
              ),
              const SizedBox(height: 4),
              RepostButton(postId: widget.doc.id, size: 30, showCount: true),
            ]),
          ),
          Positioned(
            left: 14,
            right: 80,
            bottom: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text((_d['username'] ?? 'user').toString(),
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 16)),
                if (caption.isNotEmpty)
                  Text(caption, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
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
    _c.clear();
    final prof = await _db.collection('users').doc(_myUid).get();
    await widget.postRef.collection('comments').add({
      'text': text,
      'uid': _myUid,
      'username': prof.data()?['username'] ?? 'user',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: 440,
        child: Column(children: [
          const Padding(
              padding: EdgeInsets.all(14),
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
                      decoration: InputDecoration(
                          hintText: 'Add a comment...',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24))))),
              IconButton(
                  icon: const Icon(Icons.send, color: kAccentLight),
                  onPressed: _send),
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
      if (mounted) {
        _toast(context, 'Posted!');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) _toast(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New post')),
      body: SingleChildScrollView(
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
                  border: Border.all(color: kMuted),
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
              style: FilledButton.styleFrom(
                  backgroundColor: kAccent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10))),
              onPressed: _busy ? null : _post,
              child: _busy
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Share'),
            ),
          ),
        ]),
      ),
    );
  }
}

// ---------------- POST GRID (profile + explore) ----------------
class PostGrid extends StatelessWidget {
  final List<DocumentSnapshot> docs;
  final bool shrink;
  const PostGrid({super.key, required this.docs, this.shrink = false});

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: shrink,
      physics: shrink ? const NeverScrollableScrollPhysics() : null,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3, mainAxisSpacing: 2, crossAxisSpacing: 2),
      itemCount: docs.length,
      itemBuilder: (c, i) {
        final d = docs[i].data() as Map<String, dynamic>? ?? {};
        final video = d['type'] == 'video';
        return GestureDetector(
          onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => PostViewPage(ref: docs[i].reference))),
          child: Stack(fit: StackFit.expand, children: [
            Image.network(thumbUrl(d),
                fit: BoxFit.cover,
                errorBuilder: (c, e, s) => Container(
                    color: kSurface,
                    child: Icon(video ? Icons.videocam : Icons.broken_image,
                        color: kMuted))),
            if (video)
              const Positioned(
                  top: 6,
                  right: 6,
                  child: Icon(Icons.videocam, size: 18, color: Colors.white)),
          ]),
        );
      },
    );
  }
}

// ---------------- SEARCH ----------------
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: TextField(
          onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
          decoration: InputDecoration(
            hintText: 'Search',
            prefixIcon: const Icon(Icons.search),
            filled: true,
            fillColor: kSurface,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none),
          ),
        ),
      ),
      Expanded(
        child: _q.isEmpty
            ? StreamBuilder<QuerySnapshot>(
                stream: _db
                    .collection('posts')
                    .orderBy('createdAt', descending: true)
                    .snapshots(),
                builder: (c, s) {
                  if (!s.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (s.data!.docs.isEmpty) {
                    return const Center(child: Text('Nothing to explore yet'));
                  }
                  return PostGrid(docs: s.data!.docs);
                },
              )
            : _UserList(query: _q, chat: false),
      ),
    ]);
  }
}

class _UserList extends StatelessWidget {
  final String query;
  final bool chat;
  const _UserList({required this.query, required this.chat});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: _db.collection('users').snapshots(),
      builder: (c, s) {
        if (s.hasError) return Center(child: Text('Error: ${s.error}'));
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final list = s.data!.docs.where((x) {
          if (x.id == _myUid) return false;
          final n = ((x.data() as Map<String, dynamic>)['username'] ?? '')
              .toString()
              .toLowerCase();
          return n.contains(query);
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
              title: Text(name,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              trailing: chat ? null : FollowButton(target: x.id, width: 110),
              onTap: () {
                if (chat) {
                  Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              ChatPage(otherUid: x.id, otherName: name)));
                } else {
                  openProfile(context, x.id);
                }
              },
            );
          },
        );
      },
    );
  }
}

// Used for "New message" (chat: true) and "Discover people" (chat: false)
class UsersPage extends StatefulWidget {
  final bool chat;
  const UsersPage({super.key, this.chat = true});
  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.chat ? 'New message' : 'Discover people')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
            decoration: InputDecoration(
              hintText: 'Search username',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: kSurface,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(child: _UserList(query: _q, chat: widget.chat)),
      ]),
    );
  }
}

// ---------------- PROFILE ----------------
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(children: [
          IconButton(
              icon: const Icon(Icons.add, size: 32),
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const UploadPage()))),
          Expanded(
            child: StreamBuilder<DocumentSnapshot>(
              stream: _db.collection('users').doc(_myUid).snapshots(),
              builder: (c, s) {
                final m = s.data?.data() as Map<String, dynamic>?;
                return Center(
                  child: Text((m?['username'] ?? '').toString(),
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w700)),
                );
              },
            ),
          ),
          IconButton(
            icon: const Icon(Icons.menu, size: 30),
            onPressed: () => showModalBottomSheet(
              context: context,
              builder: (_) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  ListTile(
                    leading: const Icon(Icons.logout),
                    title: const Text('Log out'),
                    onTap: () {
                      Navigator.pop(context);
                      FirebaseAuth.instance.signOut();
                    },
                  ),
                ]),
              ),
            ),
          ),
        ]),
      ),
      Expanded(child: ProfileView(uid: _myUid)),
    ]);
  }
}

class UserProfilePage extends StatelessWidget {
  final String uid;
  const UserProfilePage({super.key, required this.uid});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: StreamBuilder<DocumentSnapshot>(
          stream: _db.collection('users').doc(uid).snapshots(),
          builder: (c, s) {
            final m = s.data?.data() as Map<String, dynamic>?;
            return Text((m?['username'] ?? '').toString(),
                style: const TextStyle(fontWeight: FontWeight.w700));
          },
        ),
      ),
      body: ProfileView(uid: uid),
    );
  }
}

class ProfileView extends StatefulWidget {
  final String uid;
  const ProfileView({super.key, required this.uid});
  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  int _tab = 0;
  bool _busy = false;

  bool get _isMe => widget.uid == _myUid;

  Future<void> _changePfp() async {
    setState(() => _busy = true);
    try {
      await pickAndUploadPfp(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _edit() => Navigator.push(
      context, MaterialPageRoute(builder: (_) => const EditProfilePage()));

  @override
  Widget build(BuildContext context) {
    final uid = widget.uid;
    final userRef = _db.collection('users').doc(uid);
    return StreamBuilder<DocumentSnapshot>(
      stream: userRef.snapshots(),
      builder: (c, us) {
        final m = us.data?.data() as Map<String, dynamic>?;
        final name = (m?['name'] ?? '').toString();
        final bio = (m?['bio'] ?? '').toString();
        final username = (m?['username'] ?? '').toString();
        return StreamBuilder<QuerySnapshot>(
          stream: _db.collection('posts').where('uid', isEqualTo: uid).snapshots(),
          builder: (c, ps) {
            final posts =
                _newestFirst(ps.data?.docs ?? const <QueryDocumentSnapshot>[]);
            return ListView(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(children: [
                  GestureDetector(
                    onTap: _isMe && !_busy ? _changePfp : null,
                    child: Stack(alignment: Alignment.bottomRight, children: [
                      _busy
                          ? const CircleAvatar(
                              radius: 42,
                              backgroundColor: kSurface,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : UserAvatar(uid: uid, radius: 42),
                      if (_isMe)
                        const CircleAvatar(
                          radius: 13,
                          backgroundColor: kBg,
                          child: CircleAvatar(
                              radius: 11,
                              backgroundColor: Colors.white,
                              child:
                                  Icon(Icons.add, size: 16, color: Colors.black)),
                        ),
                    ]),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _Stat(posts.length, posts.length == 1 ? 'post' : 'posts'),
                          _CountStat(
                              stream: userRef.collection('followers').snapshots(),
                              single: 'follower',
                              plural: 'followers'),
                          _CountStat(
                              stream: userRef.collection('following').snapshots(),
                              single: 'following',
                              plural: 'following'),
                        ]),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (name.isNotEmpty)
                    Text(name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 15)),
                  if (bio.isNotEmpty) Text(bio),
                  if (_isMe && name.isEmpty && bio.isEmpty)
                    GestureDetector(
                      onTap: _edit,
                      child: const Text('Add your name and bio',
                          style: TextStyle(
                              color: kAccentLight,
                              fontSize: 16,
                              fontWeight: FontWeight.w500)),
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: _isMe
                    ? Row(children: [
                        Expanded(child: _GreyBtn('Edit profile', _edit)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: _GreyBtn('Share profile', () {
                          Clipboard.setData(ClipboardData(text: 'dilgram: @$username'));
                          _toast(context, 'Profile link copied');
                        })),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 44,
                          height: 34,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: kSurface,
                              foregroundColor: Colors.white,
                              padding: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const UsersPage(chat: false))),
                            child: const Icon(Icons.person_add_alt_1, size: 20),
                          ),
                        ),
                      ])
                    : Row(children: [
                        Expanded(
                            child: FollowButton(
                                target: uid, width: double.infinity)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: _GreyBtn(
                                'Message',
                                () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (_) => ChatPage(
                                            otherUid: uid,
                                            otherName: username))))),
                      ]),
              ),
              if (_isMe) const SuggestedRow(),
              Row(children: [
                Expanded(child: _tabBtn(0, Icons.grid_on)),
                Expanded(child: _tabBtn(1, Icons.smart_display_outlined)),
                Expanded(child: _tabBtn(2, Icons.repeat)),
                Expanded(child: _tabBtn(3, Icons.person_pin_outlined)),
              ]),
              const Divider(height: 1, color: kLine),
              if (_tab == 3)
                const Padding(
                    padding: EdgeInsets.all(48),
                    child: Center(child: Text('No tagged posts')))
              else if (_tab == 2)
                _RepostsGrid(uid: uid)
              else if (_tab == 1)
                _ReelsGrid(posts: posts)
              else if (posts.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
                  child: Column(children: [
                    Text(_isMe ? 'Create your first post' : 'No posts yet',
                        style: const TextStyle(
                            fontSize: 24, fontWeight: FontWeight.w700)),
                    if (_isMe) ...[
                      const SizedBox(height: 8),
                      const Text('Give this space some love.',
                          style: TextStyle(fontSize: 16)),
                      const SizedBox(height: 20),
                      FilledButton(
                        style: FilledButton.styleFrom(
                            backgroundColor: kAccent,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 36, vertical: 14)),
                        onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const UploadPage())),
                        child: const Text('Create'),
                      ),
                    ],
                  ]),
                )
              else
                PostGrid(docs: posts, shrink: true),
            ]);
          },
        );
      },
    );
  }

  Widget _tabBtn(int i, IconData icon) {
    final sel = _tab == i;
    return InkWell(
      onTap: () => setState(() => _tab = i),
      child: Container(
        height: 46,
        decoration: BoxDecoration(
            border: Border(
                bottom: BorderSide(
                    color: sel ? Colors.white : Colors.transparent, width: 1.5))),
        child: Icon(icon, color: sel ? Colors.white : kMuted),
      ),
    );
  }
}

// Only the videos of one person (profile Reels tab)
class _ReelsGrid extends StatelessWidget {
  final List<DocumentSnapshot> posts;
  const _ReelsGrid({required this.posts});

  @override
  Widget build(BuildContext context) {
    final vids = posts
        .where((x) => (x.data() as Map<String, dynamic>?)?['type'] == 'video')
        .toList();
    if (vids.isEmpty) {
      return const Padding(
          padding: EdgeInsets.all(48),
          child: Center(child: Text('No reels yet')));
    }
    return PostGrid(docs: vids, shrink: true);
  }
}

// Posts/reels this person reposted (profile Reposts tab)
class _RepostsGrid extends StatelessWidget {
  final String uid;
  const _RepostsGrid({required this.uid});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: _db.collection('users').doc(uid).collection('reposts').snapshots(),
      builder: (c, rs) {
        if (!rs.hasData) {
          return const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator()));
        }
        final list = _newestFirst(rs.data!.docs, 'at');
        if (list.isEmpty) {
          return const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: Text('No reposts yet')));
        }
        return StreamBuilder<QuerySnapshot>(
          stream: _db.collection('posts').snapshots(),
          builder: (c, ps) {
            if (!ps.hasData) {
              return const Padding(
                  padding: EdgeInsets.all(48),
                  child: Center(child: CircularProgressIndicator()));
            }
            final byId = {for (final d in ps.data!.docs) d.id: d};
            final docs = <DocumentSnapshot>[
              for (final r in list)
                if (byId[r.id] != null) byId[r.id]!
            ];
            if (docs.isEmpty) {
              return const Padding(
                  padding: EdgeInsets.all(48),
                  child: Center(child: Text('No reposts yet')));
            }
            return PostGrid(docs: docs, shrink: true);
          },
        );
      },
    );
  }
}

class SuggestedRow extends StatelessWidget {
  const SuggestedRow({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: _db.collection('users').doc(_myUid).collection('following').snapshots(),
      builder: (c, fs) {
        final following = <String>{...?fs.data?.docs.map((e) => e.id)};
        if (fs.hasData && following.length >= 5) return const SizedBox();
        return StreamBuilder<QuerySnapshot>(
          stream: _db.collection('users').snapshots(),
          builder: (c, us) {
            final all = us.data?.docs ?? const <QueryDocumentSnapshot>[];
            final list = all
                .where((x) => x.id != _myUid && !following.contains(x.id))
                .take(10)
                .toList();
            if (list.isEmpty) return const SizedBox();
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Row(children: [
                  const Expanded(
                      child: Text('Follow some accounts to get started',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700))),
                  GestureDetector(
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const UsersPage(chat: false))),
                    child: const Text('See all',
                        style: TextStyle(
                            color: kAccentLight, fontWeight: FontWeight.w600)),
                  ),
                ]),
              ),
              SizedBox(
                height: 215,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (c, i) {
                    final x = list[i];
                    final uname =
                        ((x.data() as Map<String, dynamic>)['username'] ?? 'user')
                            .toString();
                    return Container(
                      width: 160,
                      decoration: BoxDecoration(
                          color: const Color(0xFF14181F),
                          border: Border.all(color: kLine),
                          borderRadius: BorderRadius.circular(16)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => openProfile(context, x.id),
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              UserAvatar(uid: x.id, radius: 38),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                                child: Text(uname,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600)),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                child: FollowButton(
                                    target: x.id, width: double.infinity),
                              ),
                            ]),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
            ]);
          },
        );
      },
    );
  }
}

class EditProfilePage extends StatefulWidget {
  const EditProfilePage({super.key});
  @override
  State<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends State<EditProfilePage> {
  final _name = TextEditingController();
  final _bio = TextEditingController();

  @override
  void initState() {
    super.initState();
    _db.collection('users').doc(_myUid).get().then((d) {
      final m = d.data();
      if (!mounted || m == null) return;
      _name.text = (m['name'] ?? '').toString();
      _bio.text = (m['bio'] ?? '').toString();
    });
  }

  Future<void> _save() async {
    await _db.collection('users').doc(_myUid).set(
        {'name': _name.text.trim(), 'bio': _bio.text.trim()},
        SetOptions(merge: true));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit profile'),
        actions: [
          TextButton(
              onPressed: _save,
              child: const Text('Done',
                  style: TextStyle(
                      color: kAccentLight,
                      fontWeight: FontWeight.w700,
                      fontSize: 16))),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Center(
          child: GestureDetector(
            onTap: () => pickAndUploadPfp(context),
            child: Column(children: [
              UserAvatar(uid: _myUid, radius: 48),
              const SizedBox(height: 10),
              const Text('Change profile photo',
                  style: TextStyle(
                      color: kAccentLight, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
        const SizedBox(height: 24),
        TextField(
            controller: _name,
            decoration: const InputDecoration(
                labelText: 'Name', border: OutlineInputBorder())),
        const SizedBox(height: 14),
        TextField(
            controller: _bio,
            maxLines: 3,
            decoration: const InputDecoration(
                labelText: 'Bio', border: OutlineInputBorder())),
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
        final docs = _newestFirst(s.data!.docs, 'lastTime');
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
          leading: UserAvatar(uid: otherUid, radius: 26),
          title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text((d['lastMessage'] ?? '').toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: kMuted)),
          onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => ChatPage(otherUid: otherUid, otherName: name))),
        );
      },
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

  Future<void> _sendVoice(String url, int secs) async {
    await _chatRef.set({
      'users': [_myUid, widget.otherUid],
      'lastMessage': 'Voice message',
      'lastTime': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await _chatRef.collection('messages').add({
      'from': _myUid,
      'text': '',
      'image': '',
      'audio': url,
      'audioSecs': secs,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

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

  void _call(String kind) => startCall(context,
      otherUid: widget.otherUid,
      otherName: widget.otherName,
      video: kind == 'Video call');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: () => openProfile(context, widget.otherUid),
          child: Row(children: [
            UserAvatar(uid: widget.otherUid, radius: 18),
            const SizedBox(width: 10),
            Expanded(
                child: Text(widget.otherName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600))),
          ]),
        ),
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
                  final audio = (m['audio'] ?? '').toString();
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
                        color: mine ? kAccent : kSurface,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: audio.isNotEmpty
                          ? VoiceBubble(
                              key: ValueKey(docs[i].id),
                              url: audio,
                              seconds: (m['audioSecs'] ?? 0) as int)
                          : img.isNotEmpty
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
                              style: const TextStyle(color: Colors.white)),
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
                    filled: true,
                    fillColor: kSurface,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                        borderSide: BorderSide.none),
                  ),
                ),
              ),
              VoiceRecordButton(onSend: _sendVoice),
              IconButton(
                  icon: const Icon(Icons.send, color: kAccentLight),
                  onPressed: _sendText),
            ]),
          ),
        ),
      ]),
    );
  }
}
