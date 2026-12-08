class _HomePageState extends State<HomePage> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      const FeedPage(),
      const SearchPage(),
      const UploadPage(),
      const ReelsPage(),
      const ProfilePage(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dilgram',
            style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            icon: const Icon(Icons.favorite_border),
            onPressed: () {},
          ),
          IconButton(
            icon: const Icon(Icons.send_outlined),
            onPressed: () {},
          ),
        ],
      ),
      body: pages[_i],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        onDestinationSelected: (v) => setState(() => _i = v),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Home'),
          NavigationDestination(
              icon: Icon(Icons.search), label: 'Search'),
          NavigationDestination(
              icon: Icon(Icons.add_box_outlined),
              selectedIcon: Icon(Icons.add_box),
              label: 'Post'),
          NavigationDestination(
              icon: Icon(Icons.movie_outlined),
              selectedIcon: Icon(Icons.movie),
              label: 'Reels'),
          NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: 'Profile'),
        ],
      ),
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
        padding: const EdgeInsets.all(12),
        child: TextField(
          onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
          decoration: InputDecoration(
            hintText: 'Search users',
            prefixIcon: const Icon(Icons.search),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ),
      Expanded(
        child: StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance.collection('users').snapshots(),
          builder: (c, s) {
            if (!s.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final docs = s.data!.docs.where((d) {
              final m = d.data() as Map<String, dynamic>;
              final n = (m['username'] ?? '').toString().toLowerCase();
              return _q.isEmpty || n.contains(_q);
            }).toList();
            if (docs.isEmpty) return const Center(child: Text('No users found'));
            return ListView.builder(
              itemCount: docs.length,
              itemBuilder: (c, i) {
                final m = docs[i].data() as Map<String, dynamic>;
                final photo = (m['photoUrl'] ?? '').toString();
                return ListTile(
                  leading: CircleAvatar(
                    backgroundImage: photo.isNotEmpty ? NetworkImage(photo) : null,
                    child: photo.isEmpty ? const Icon(Icons.person) : null,
                  ),
                  title: Text(m['username'] ?? 'user'),
                  subtitle: Text((m['bio'] ?? '').toString()),
                );
              },
            );
          },
        ),
      ),
    ]);
  }
}

// ---------------- REELS ----------------
class ReelsPage extends StatelessWidget {
  const ReelsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('posts')
          .where('type', isEqualTo: 'video')
          .snapshots(),
      builder: (c, s) {
        if (s.hasError) return Center(child: Text('Error: ${s.error}'));
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final docs = s.data!.docs;
        if (docs.isEmpty) return const Center(child: Text('No reels yet'));
        return PageView.builder(
          scrollDirection: Axis.vertical,
          itemCount: docs.length,
          itemBuilder: (c, i) {
            final d = docs[i].data() as Map<String, dynamic>;
            return Stack(children: [
              Center(child: VideoTile(url: d['url'])),
              Positioned(
                left: 16,
                bottom: 24,
                child: Text(
                  '${d['username'] ?? 'user'}  ${d['caption'] ?? ''}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      shadows: [Shadow(blurRadius: 6)]),
                ),
              ),
            ]);
          },
        );
      },
    );
  }
}
