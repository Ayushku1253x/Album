import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:google_mlkit_image_labeling/google_mlkit_image_labeling.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'faces.dart';
import 'extras.dart';
import 'more.dart';

void main() => runApp(MaterialApp(
    title: 'Album',
    debugShowCheckedModeBanner: false,
    themeMode: ThemeMode.dark,
    darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xffc2186a), brightness: Brightness.dark),
        scaffoldBackgroundColor: const Color(0xff0f0e24)),
    home: const Home()));

const months = ['January','February','March','April','May','June','July','August','September','October','November','December'];
const rules = {
  'Food': ['Food','Cuisine','Fruit','Vegetable'],
  'Pets': ['Dog','Cat','Pet'],
  'Nature': ['Sky','Mountain','Plant','Flower','Beach','Forest','Sunset'],
  'Vehicles': ['Vehicle','Car','Motorcycle','Bicycle'],
  'Wedding': ['Bride','Marriage'],
};

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  final faces = FaceDetector(options: FaceDetectorOptions());
  final labeler = ImageLabeler(options: ImageLabelerOptions(confidenceThreshold: 0.6));
  final ocr = TextRecognizer();
  final people = People();
  Map<String, dynamic> db = {};
  List<AssetEntity> photos = [];
  final selected = <String>{};
  final search = TextEditingController();
  final thumbs = <String, Future<Uint8List?>>{};
  String query = '', status = '';
  String? undo;
  int tab = 0;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    scan();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) scan();
  }

  Future<File> store() async => File('${(await getApplicationDocumentsDirectory()).path}/index.json');
  Future<void> save() async => (await store()).writeAsString(jsonEncode(db));

  Future<void> scan() async {
    if (busy) return;
    busy = true;
    try {
      final perm = await PhotoManager.requestPermissionExtend(
          requestOption: const PermissionRequestOption(
              androidPermission: AndroidPermission(type: RequestType.image, mediaLocation: false)));
      if (!perm.hasAccess) {
        setState(() => status = 'Photos ki permission dijiye (Settings > Apps > Album)');
        return;
      }
      final f = await store();
      if (db.isEmpty && await f.exists()) db = jsonDecode(await f.readAsString());
      final albums = await PhotoManager.getAssetPathList(type: RequestType.image, onlyAll: true);
      photos = albums.isEmpty ? [] : await albums.first.getAssetListRange(start: 0, end: await albums.first.assetCountAsync);
      final canGroup = await people.load();
      var done = 0;
      for (final a in photos) {
        if (!mounted) return;
        done++;
        if (db.containsKey(a.id) && (!canGroup || db[a.id]['f'] == true)) continue;
        setState(() => status = 'Analyse: $done / ${photos.length}');
        try {
          db[a.id] ??= await analyse(a);
          if (canGroup) {
            if ((db[a.id]['auto'] as List).contains('People')) {
              db[a.id]['tags'] = {...tagsOf(a.id), ...await people.namesIn(a)}.toList();
            }
            db[a.id]['f'] = true;
          }
        } catch (_) {}
        if (done % 20 == 0) await save();
      }
      await save();
      setState(() => status = '${photos.length} photos');
    } catch (e) {
      setState(() => status = 'Scan ruk gaya: $e');
    } finally {
      busy = false;
    }
  }

  Future<Map<String, dynamic>> analyse(AssetEntity a) async {
    final file = (await a.file)!;
    final input = InputImage.fromFilePath(file.path);
    final found = await faces.processImage(input);
    final labels = (await labeler.processImage(input)).map((l) => l.label).toList();
    final text = (await ocr.processImage(input)).text;
    final auto = <String>[];
    if (found.isNotEmpty) auto.add('People');
    if (found.length > 2) auto.add('Group / Family');
    if (found.length == 1 && found.first.boundingBox.width > a.orientatedWidth * 0.3) auto.add('Close-up / Selfie');
    rules.forEach((k, v) {
      if (labels.any(v.contains)) auto.add(k);
    });
    if ((a.title ?? file.path).toLowerCase().contains('screenshot') || file.path.contains('Screenshots')) {
      auto.add('Screenshots');
    } else if (text.length > 120) {
      auto.add('Documents');
    }
    final thumb = (await a.thumbnailDataWithSize(const ThumbnailSize(256, 256)))!;
    final codec = await ui.instantiateImageCodec(thumb, targetWidth: 64, targetHeight: 64);
    final px = (await (await codec.getNextFrame()).image.toByteData())!;
    double g(int x, int y) {
      final i = (y * 64 + x) * 4;
      return .3 * px.getUint8(i) + .59 * px.getUint8(i + 1) + .11 * px.getUint8(i + 2);
    }
    var sum = 0.0, sq = 0.0;
    for (var y = 1; y < 63; y++) {
      for (var x = 1; x < 63; x++) {
        final v = 4 * g(x, y) - g(x - 1, y) - g(x + 1, y) - g(x, y - 1) - g(x, y + 1);
        sum += v;
        sq += v * v;
      }
    }
    if (sq / 3844 - (sum / 3844) * (sum / 3844) < 80) auto.add('Dhundhli');
    final hash = [for (var y = 0; y < 8; y++) for (var x = 0; x < 8; x++) g(x * 7, y * 8) > g((x + 1) * 7, y * 8) ? '1' : '0'].join();
    return {'auto': auto, 'tags': [], 'text': '${labels.join(' ')} $text', 'hash': hash};
  }

  List<String> tagsOf(String id) => List<String>.from(db[id]?['tags'] ?? []);
  String month(AssetEntity a) => '${months[a.createDateTime.month - 1]} ${a.createDateTime.year}';

  Map<String, List<AssetEntity>> groups() {
    final q = query.toLowerCase();
    final list = photos.where((a) => q.isEmpty ||
        '${month(a)} ${a.title} ${db[a.id]?['text']} ${db[a.id]?['auto']} ${tagsOf(a.id)}'.toLowerCase().contains(q)).toList();
    final out = <String, List<AssetEntity>>{};
    void put(String k, AssetEntity a) => (out[k] ??= []).add(a);
    if (tab == 3) {
      final seen = <MapEntry<String, AssetEntity>>[];
      final dup = <AssetEntity>{};
      for (final a in list) {
        final String? h = db[a.id]?['hash'];
        if (h == null) continue;
        for (final s in seen) {
          var d = 0;
          for (var i = 0; i < 64; i++) {
            if (h[i] != s.key[i]) d++;
          }
          if (d <= 4) dup.addAll([s.value, a]);
        }
        seen.add(MapEntry(h, a));
        if ((db[a.id]['auto'] as List).contains('Dhundhli')) put('Dhundhli', a);
      }
      if (dup.isNotEmpty) out['Milti-julti'] = dup.toList();
      return out;
    }
    for (final a in list) {
      if (tab == 0) {
        put(month(a), a);
      } else if (tab == 1) {
        final List k = db[a.id]?['auto'] ?? [];
        for (final n in k.isEmpty ? ['Baaki'] : k) {
          put(n, a);
        }
      } else {
        for (final n in tagsOf(a.id)) {
          put(n, a);
        }
      }
    }
    return out;
  }

  Future<String?> askName(String title) {
    var v = '';
    return showDialog<String>(context: context, builder: (c) => AlertDialog(
        title: Text(title),
        content: TextField(autofocus: true, onChanged: (s) => v = s),
        actions: [TextButton(onPressed: () => Navigator.pop(c, v.trim()), child: const Text('Save'))]));
  }

  Future<void> tag() async {
    final name = await askName('Naam / bucket (khali = hatao)');
    if (name == null) return;
    undo = jsonEncode(db);
    for (final id in selected) {
      if (db[id] != null) db[id]['tags'] = name.isEmpty ? [] : {...tagsOf(id), name}.toList();
    }
    selected.clear();
    await save();
    setState(() {});
  }

  Future<void> rename(String old) async {
    final name = await askName('"$old" ka naya naam (same naam = merge)');
    if (name == null || name.isEmpty) return;
    undo = jsonEncode(db);
    await people.rename(old, name);
    for (final id in db.keys) {
      final t = tagsOf(id);
      if (t.remove(old)) db[id]['tags'] = {...t, name}.toList();
    }
    await save();
    setState(() {});
  }

  Future<void> delete() async {
    final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
        title: Text('${selected.length} photos phone se delete karein?'),
        content: const Text('Ye Album se wapas nahi aayengi.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ]));
    if (yes != true) return;
    final gone = await PhotoManager.editor.deleteWithIds(selected.toList());
    photos.removeWhere((a) => gone.contains(a.id));
    gone.forEach(db.remove);
    selected.clear();
    await save();
    setState(() {});
  }

  Future<Uint8List?> thumb(AssetEntity a) => thumbs[a.id] ??= a.thumbnailDataWithSize(const ThumbnailSize(250, 250));

  Widget picture(AssetEntity a) => FutureBuilder<Uint8List?>(
      key: ValueKey(a.id),
      future: thumb(a),
      builder: (_, s) => s.data == null ? const ColoredBox(color: Colors.white10) : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true));

  void view(List<AssetEntity> list, int start) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black),
        body: PageView.builder(
            controller: PageController(initialPage: start),
            itemCount: list.length,
            itemBuilder: (_, i) => FutureBuilder<Uint8List?>(
                future: list[i].thumbnailDataWithSize(const ThumbnailSize(1600, 1600)),
                builder: (_, s) => s.data == null
                    ? const Center(child: CircularProgressIndicator())
                    : InteractiveViewer(child: Center(child: Image.memory(s.data!))))))));
  }

  Widget tile(List<AssetEntity> list, int i) {
    final a = list[i];
    final on = selected.contains(a.id);
    return GestureDetector(
      onLongPress: () => setState(() => selected.add(a.id)),
      onTap: () {
        if (selected.isEmpty) return view(list, i);
        setState(() => on ? selected.remove(a.id) : selected.add(a.id));
      },
      child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(fit: StackFit.expand, children: [
            picture(a),
            if (on) const ColoredBox(color: Colors.black54, child: Icon(Icons.check_circle, color: Colors.amber)),
          ])),
    );
  }

  List<AssetEntity> picked() => photos.where((a) => selected.contains(a.id)).toList();

  Future<void> act(String what) async {
    try {
      final list = picked();
      if (what == 'share') await sharePhotos(list);
      if (what == 'rotate' || what == 'square') {
        for (final a in list) {
          await editCopy(a, what == 'rotate');
        }
      }
      if (what == 'hide') {
        if (!await unlock(context)) return;
        final gone = await moveToVault(list);
        photos.removeWhere((a) => gone.contains(a.id));
        gone.forEach(db.remove);
        undo = null;
        await save();
      }
      if (what == 'vault') {
        if (!await unlock(context) || !mounted) return;
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const Vault()));
      }
      if (what == 'backup') await backup();
      if (what == 'compress') {
        for (final a in list) {
          await compressCopy(a);
        }
      }
      if (what == 'best') {
        final b = await bestShot(list);
        if (b != null) view([b], 0);
        return;
      }
      if (what == 'report') {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => Report(db, photos)));
      }
      if (what == 'memories') {
        final m = memories(photos);
        if (m.isEmpty) {
          setState(() => status = 'Aaj ke din ki koi purani yaad nahi');
        } else {
          await showDialog(context: context, builder: (_) => Slideshow(m));
        }
        return;
      }
      if (what == 'restore') {
        if (busy) {
          setState(() => status = 'Scan khatam hone do');
          return;
        }
        if (!await restore()) return;
        db = {};
      }
      setState(selected.clear);
      await scan();
    } catch (e) {
      setState(() => status = 'Nahi ho paya: $e');
    }
  }

  Widget menu(Map<String, String> items) => PopupMenuButton<String>(
      onSelected: act,
      itemBuilder: (_) => [for (final e in items.entries) PopupMenuItem(value: e.key, child: Text(e.value))]);

  Widget stories() {
    final first = <String, AssetEntity>{};
    for (final a in photos) {
      for (final n in tagsOf(a.id)) {
        first.putIfAbsent(n, () => a);
      }
    }
    if (first.isEmpty) return const SizedBox();
    return SizedBox(
        height: 100,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final e in first.entries)
            GestureDetector(
                onTap: () => setState(() {
                      query = query == e.key ? '' : e.key;
                      search.text = query;
                    }),
                onLongPress: () => rename(e.key),
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Column(children: [
                      Container(
                          width: 72,
                          height: 72,
                          padding: const EdgeInsets.all(3),
                          decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(colors: [Color(0xffffb300), Color(0xffc2186a), Color(0xff6a5cff)])),
                          child: ClipOval(child: picture(e.value))),
                      Text(e.key, style: const TextStyle(fontSize: 12)),
                    ]))),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final g = groups();
    return Scaffold(
      body: CustomScrollView(slivers: [
        SliverAppBar(
          pinned: true,
          backgroundColor: const Color(0xff0f0e24),
          title: Row(children: [
            const Logo(),
            const SizedBox(width: 8),
            Text(selected.isEmpty ? 'Album' : '${selected.length}', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
          ]),
          actions: [
            if (selected.isNotEmpty) ...[
              IconButton(onPressed: tag, icon: const Icon(Icons.label_outline)),
              IconButton(onPressed: delete, icon: const Icon(Icons.delete_outline)),
              IconButton(onPressed: () => setState(selected.clear), icon: const Icon(Icons.close)),
            ] else if (undo != null)
              IconButton(icon: const Icon(Icons.undo), onPressed: () {
                setState(() {
                  db = jsonDecode(undo!);
                  undo = null;
                });
                save();
              }),
            menu(selected.isEmpty
                ? {'memories': 'Aaj ke din', 'report': 'Storage report', 'vault': 'Private vault', 'backup': 'Backup', 'restore': 'Restore'}
                : {'share': 'Share', 'best': 'Best shot', 'compress': 'Chhoti JPG copy', 'rotate': 'Rotate copy', 'square': 'Square crop copy', 'hide': 'Vault mein chhupao'}),
          ],
        ),
        SliverToBoxAdapter(child: stories()),
        SliverToBoxAdapter(
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextField(
                    controller: search,
                    onChanged: (v) => setState(() => query = v),
                    decoration: InputDecoration(
                        hintText: 'Search: dog, bill, March',
                        prefixIcon: const Icon(Icons.search),
                        filled: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide.none))))),
        SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(8), child: Text(status, textAlign: TextAlign.center))),
        for (final e in g.entries) ...[
          SliverToBoxAdapter(
              child: ListTile(
                  title: Text('${e.key} (${e.value.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                  trailing: IconButton(
                      icon: const Icon(Icons.play_circle_outline),
                      onPressed: () => showDialog(context: context, builder: (_) => Slideshow(e.value))),
                  onLongPress: tab == 2 ? () => rename(e.key) : null)),
          SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 3, crossAxisSpacing: 3),
              itemCount: e.value.length,
              itemBuilder: (_, i) => tile(e.value, i)),
        ],
      ]),
      bottomNavigationBar: NavigationBar(
          backgroundColor: const Color(0xff17163a),
          selectedIndex: tab,
          onDestinationSelected: (i) => setState(() => tab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Timeline'),
            NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome), label: 'Buckets'),
            NavigationDestination(icon: Icon(Icons.people_outline), selectedIcon: Icon(Icons.people), label: 'Naam'),
            NavigationDestination(icon: Icon(Icons.cleaning_services_outlined), selectedIcon: Icon(Icons.cleaning_services), label: 'Cleaner'),
          ]),
    );
  }
}
