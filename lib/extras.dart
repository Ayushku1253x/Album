import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'package:local_auth/local_auth.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';

Future<String> docs() async => (await getApplicationDocumentsDirectory()).path;

class Logo extends StatelessWidget {
  const Logo({super.key});
  Widget card(Color c, double turn) => Transform.rotate(angle: turn,
      child: Container(width: 24, height: 28, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(6))));
  @override
  Widget build(BuildContext context) => SizedBox(width: 40, height: 36, child: Stack(alignment: Alignment.center, children: [
        card(const Color(0xff6a5cff), -.35), card(const Color(0xffc2186a), 0), card(const Color(0xffffb300), .35),
        const Icon(Icons.favorite, size: 12, color: Color(0xff1d1b4b)),
      ]));
}

Future<String?> ask(BuildContext context, String title, {bool secret = false}) {
  var v = '';
  return showDialog<String>(context: context, builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(autofocus: true, obscureText: secret, onChanged: (s) => v = s),
      actions: [TextButton(onPressed: () => Navigator.pop(c, v), child: const Text('OK'))]));
}

Future<void> sharePhotos(List<AssetEntity> list) async {
  final files = <XFile>[];
  for (final a in list) {
    final f = await a.file;
    if (f != null) files.add(XFile(f.path));
  }
  if (files.isNotEmpty) await SharePlus.instance.share(ShareParams(files: files));
}

Future<void> saveBytes(Uint8List bytes, String name) async {
  final tmp = File('${await docs()}/$name');
  await tmp.writeAsBytes(bytes);
  await PhotoManager.editor.saveImageWithPath(tmp.path, title: name);
  await tmp.delete();
}

/// Saves an edited copy; the original stays untouched.
Future<void> editCopy(AssetEntity a, bool rotate) async {
  final bytes = await a.thumbnailDataWithSize(const ThumbnailSize(3000, 3000), quality: 100);
  if (bytes == null) return;
  final img = (await (await ui.instantiateImageCodec(bytes)).getNextFrame()).image;
  final w = img.width.toDouble(), h = img.height.toDouble(), side = w < h ? w : h;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  if (rotate) {
    c.translate(h, 0);
    c.rotate(1.5707963);
    c.drawImage(img, Offset.zero, Paint());
  } else {
    c.drawImageRect(img, Rect.fromLTWH((w - side) / 2, (h - side) / 2, side, side), Rect.fromLTWH(0, 0, side, side), Paint());
  }
  final out = await rec.endRecording().toImage((rotate ? h : side).toInt(), (rotate ? w : side).toInt());
  final png = (await out.toByteData(format: ui.ImageByteFormat.png))!;
  final name = 'Album_${DateTime.now().millisecondsSinceEpoch}.png';
  final tmp = File('${await docs()}/$name');
  await tmp.writeAsBytes(png.buffer.asUint8List());
  await PhotoManager.editor.saveImageWithPath(tmp.path, title: name);
  await tmp.delete();
}

/// PIN is asked every time. The first PIN typed becomes the PIN.
Future<bool> unlock(BuildContext context) async {
  final f = File('${await docs()}/pin');
  if (await f.exists()) {
    try {
      final auth = LocalAuthentication();
      if (await auth.canCheckBiometrics && await auth.authenticate(localizedReason: 'Vault kholne ke liye')) return true;
    } catch (_) {} // PIN fallback
  }
  if (!context.mounted) return false;
  final first = !await f.exists();
  if (!context.mounted) return false;
  final pin = await ask(context, first ? 'Naya PIN banao (4+ ank)' : 'Vault PIN', secret: true);
  if (pin == null || pin.length < 4) return false;
  if (first) await f.writeAsString(pin);
  return await f.readAsString() == pin;
}

Future<List<String>> moveToVault(List<AssetEntity> list) async {
  final dir = await Directory('${await docs()}/vault').create();
  final copies = <String, File>{};
  for (final a in list) {
    final f = await a.originFile;
    if (f != null) copies[a.id] = await f.copy('${dir.path}/${DateTime.now().microsecondsSinceEpoch}.${f.path.split('.').last}');
  }
  final gone = await PhotoManager.editor.deleteWithIds(copies.keys.toList());
  for (final e in copies.entries) {
    if (!gone.contains(e.key)) await e.value.delete();
  }
  return gone;
}

class Vault extends StatefulWidget {
  const Vault({super.key});
  @override
  State<Vault> createState() => _VaultState();
}

class _VaultState extends State<Vault> {
  List<File> files = [];
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final d = await Directory('${await docs()}/vault').create();
    setState(() => files = d.listSync().whereType<File>().toList());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Private vault (long-press = wapas)')),
      body: GridView.count(crossAxisCount: 3, mainAxisSpacing: 3, crossAxisSpacing: 3, children: [
        for (final f in files)
          GestureDetector(
              onTap: () => showDialog(context: context, builder: (_) => Dialog(child: InteractiveViewer(child: Image.file(f)))),
              onLongPress: () async {
                await PhotoManager.editor.saveImageWithPath(f.path, title: f.uri.pathSegments.last);
                await f.delete();
                await load();
              },
              child: Image.file(f, fit: BoxFit.cover, cacheWidth: 300)),
      ]));
}

/// Backup holds names and buckets only, not photos.
Future<void> backup() async {
  final dir = await docs();
  final data = <String, String>{};
  for (final n in ['index.json', 'people.json']) {
    final f = File('$dir/$n');
    if (await f.exists()) data[n] = await f.readAsString();
  }
  final out = File('$dir/album-backup.json');
  await out.writeAsString(jsonEncode(data));
  await SharePlus.instance.share(ShareParams(files: [XFile(out.path)]));
}

Future<bool> restore() async {
  final picked = await openFile();
  if (picked == null) return false;
  final Map data = jsonDecode(await picked.readAsString());
  final dir = await docs();
  for (final n in ['index.json', 'people.json']) {
    if (data[n] != null) await File('$dir/$n').writeAsString(data[n]);
  }
  return true;
}
