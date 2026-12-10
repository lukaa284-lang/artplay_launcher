// Based on artplay_launcher by Marlon "Eiss" Lorram (BSD-style license, see LICENSE).
import 'package:flutter/material.dart';
import 'package:samp_query/samp_query.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const App());

const _defaults = [
  'ip.artplaysamp.com:7777',
  'ip.artplaysamp.com:7778',
  'ip.artplaysamp.com:7788',
  'ip.artplaysamp.com:7789',
];

class Entry {
  final String host;
  final int port;
  Info? info;
  int? ping;
  bool loading = false;
  Entry(this.host, this.port);

  String get key => '$host:$port';

  static Entry? parse(String s) {
    final t = s.trim();
    if (t.isEmpty) return null;
    final i = t.lastIndexOf(':');
    if (i < 0) return Entry(t, 7777);
    final p = int.tryParse(t.substring(i + 1));
    if (p == null || p < 1 || p > 65535 || i == 0) return null;
    return Entry(t.substring(0, i), p);
  }
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'SA-MP Browser',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorSchemeSeed: Colors.deepOrange,
          brightness: Brightness.dark,
          useMaterial3: true,
        ),
        home: const Home(),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final _query = SAMPQuery();
  SharedPreferences? _prefs;
  List<Entry> _servers = [];
  Set<String> _favs = {};
  bool _sort = true;
  int _tab = 0;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _prefs = await SharedPreferences.getInstance();
    final saved = _prefs!.getStringList('servers') ?? _defaults;
    _favs = (_prefs!.getStringList('favs') ?? []).toSet();
    _sort = _prefs!.getBool('sort') ?? true;
    _servers = saved.map(Entry.parse).whereType<Entry>().toList();
    setState(() {});
    await _refresh();
  }

  void _save() {
    _prefs?.setStringList('servers', _servers.map((e) => e.key).toList());
    _prefs?.setStringList('favs', _favs.toList());
    _prefs?.setBool('sort', _sort);
  }

  Future<void> _refresh() => Future.wait(_servers.map(_ping));

  Future<void> _ping(Entry e) async {
    setState(() => e.loading = true);
    final sw = Stopwatch()..start();
    try {
      final info =
          await _query.send(Server(e.host, e.port)).timeout(const Duration(seconds: 5));
      e.info = info;
      e.ping = info == null ? null : sw.elapsedMilliseconds;
    } catch (_) {
      e.info = null;
      e.ping = null;
    }
    if (mounted) setState(() => e.loading = false);
  }

  Future<void> _add() async {
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add server'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'ip:port (default 7777)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Add')),
        ],
      ),
    );
    if (text == null) return;
    final e = Entry.parse(text);
    if (e == null || _servers.any((s) => s.key == e.key)) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Invalid or duplicate address')));
      }
      return;
    }
    setState(() => _servers.add(e));
    _save();
    _ping(e);
  }

  Future<void> _remove(Entry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${e.key}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _servers.remove(e);
      _favs.remove(e.key);
    });
    _save();
  }

  List<Entry> _visible(bool favOnly) {
    final q = _search.toLowerCase();
    final list = _servers.where((e) {
      if (favOnly && !_favs.contains(e.key)) return false;
      if (q.isEmpty) return true;
      final i = e.info;
      return e.key.toLowerCase().contains(q) ||
          (i != null && (i.hostname.toLowerCase().contains(q) || i.gamemode.toLowerCase().contains(q)));
    }).toList();
    if (_sort) list.sort((a, b) => (b.info?.players ?? -1).compareTo(a.info?.players ?? -1));
    return list;
  }

  Widget _tile(Entry e) {
    final i = e.info;
    final fav = _favs.contains(e.key);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ListTile(
        onLongPress: () => _remove(e),
        title: Text(i?.hostname ?? e.key, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(i == null ? (e.loading ? 'Loading...' : 'Offline') : '${e.key} · ${i.gamemode}'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (i != null)
            Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('${i.players}/${i.maxPlayers}', style: const TextStyle(fontWeight: FontWeight.bold)),
              Text('${e.ping} ms', style: const TextStyle(fontSize: 12)),
            ]),
          IconButton(
            icon: Icon(fav ? Icons.star : Icons.star_border),
            onPressed: () {
              setState(() => fav ? _favs.remove(e.key) : _favs.add(e.key));
              _save();
            },
          ),
        ]),
      ),
    );
  }

  Widget _list(bool favOnly) {
    final items = _visible(favOnly);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search name, mode or address',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: (v) => setState(() => _search = v),
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: items.isEmpty
              ? ListView(children: [
                  Padding(
                    padding: const EdgeInsets.all(40),
                    child: Center(child: Text(favOnly ? 'No favorites yet' : 'No servers')),
                  )
                ])
              : ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: items.length,
                  itemBuilder: (_, n) => _tile(items[n]),
                ),
        ),
      ),
    ]);
  }

  Widget _settings() => ListView(children: [
        SwitchListTile(
          title: const Text('Sort by players'),
          value: _sort,
          onChanged: (v) {
            setState(() => _sort = v);
            _save();
          },
        ),
        ListTile(
          title: const Text('Reset server list'),
          subtitle: const Text('Restore the default servers and clear favorites'),
          onTap: () {
            setState(() {
              _servers = _defaults.map(Entry.parse).whereType<Entry>().toList();
              _favs = {};
            });
            _save();
            _refresh();
          },
        ),
        ListTile(
          title: const Text('About'),
          subtitle: const Text('Long-press a server to remove it'),
          onTap: () => showAboutDialog(
            context: context,
            applicationName: 'SA-MP Browser',
            children: const [
              Text('Based on artplay_launcher by Marlon "Eiss" Lorram (BSD-style license).'),
            ],
          ),
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    const titles = ['Servers', 'Favorites', 'Settings'];
    return Scaffold(
      appBar: AppBar(title: Text(titles[_tab])),
      body: SafeArea(
        child: _tab == 2 ? _settings() : _list(_tab == 1),
      ),
      floatingActionButton:
          _tab == 0 ? FloatingActionButton(onPressed: _add, child: const Icon(Icons.add)) : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (v) => setState(() => _tab = v),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dns), label: 'Servers'),
          NavigationDestination(icon: Icon(Icons.star), label: 'Favorites'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }
}
