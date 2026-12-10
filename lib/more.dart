import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import 'extras.dart';

String mb(int b) => '${(b / 1048576).toStringAsFixed(1)} MB';

/// Smaller JPG copy (also converts HEIC/PNG to JPG). Original stays.
Future<void> compressCopy(AssetEntity a) async {
  final bytes = await a.thumbnailDataWithSize(const ThumbnailSize(1600, 1600), quality: 75);
  if (bytes == null) return;
  await saveBytes(bytes, 'Album_small_${DateTime.now().microsecondsSinceEpoch}.jpg');
}

/// Sharpest photo among the selected ones (edge strength on a small copy).
Future<AssetEntity?> bestShot(List<AssetEntity> list) async {
  AssetEntity? best;
  var top = -1;
  for (final a in list) {
    // At equal size and quality, a sharper JPG needs more bytes.
    final t = await a.thumbnailDataWithSize(const ThumbnailSize(600, 600), quality: 90);
    if (t != null && t.length > top) {
      top = t.length;
      best = a;
    }
  }
  return best;
}

List<AssetEntity> memories(List<AssetEntity> all) {
  final now = DateTime.now();
  return all.where((a) {
    final d = a.createDateTime;
    return d.month == now.month && d.day == now.day && d.year < now.year;
  }).toList();
}

class Report extends StatefulWidget {
  final Map<String, dynamic> db;
  final List<AssetEntity> photos;
  const Report(this.db, this.photos, {super.key});
  @override
  State<Report> createState() => _ReportState();
}

class _ReportState extends State<Report> {
  List<(AssetEntity, int)> videos = [];
  int videoBytes = 0;
  String note = 'Videos gin raha hoon...';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final p = await PhotoManager.requestPermissionExtend(
        requestOption: const PermissionRequestOption(
            androidPermission: AndroidPermission(type: RequestType.common, mediaLocation: false)));
    if (!p.hasAccess) return;
    final albums = await PhotoManager.getAssetPathList(type: RequestType.video, onlyAll: true);
    final all = albums.isEmpty ? <AssetEntity>[] : await albums.first.getAssetListRange(start: 0, end: await albums.first.assetCountAsync);
    final out = <(AssetEntity, int)>[];
    for (final a in all) {
      final f = await a.originFile;
      if (f != null) out.add((a, await f.length()));
    }
    out.sort((a, b) => b.$2.compareTo(a.$2));
    if (!mounted) return;
    setState(() {
      videos = out;
      videoBytes = out.fold(0, (s, v) => s + v.$2);
      note = '${out.length} videos, ${mb(videoBytes)}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final v in widget.db.values) {
      for (final k in v['auto']) {
        counts[k] = (counts[k] ?? 0) + 1;
      }
    }
    final monthly = <String, int>{};
    for (final a in widget.photos) {
      final k = '${a.createDateTime.month}/${a.createDateTime.year}';
      monthly[k] = (monthly[k] ?? 0) + 1;
    }
    return Scaffold(
        appBar: AppBar(title: const Text('Storage report')),
        body: ListView(children: [
          ListTile(title: Text('${widget.photos.length} photos'), subtitle: Text(note)),
          for (final e in counts.entries) ListTile(dense: true, title: Text(e.key), trailing: Text('${e.value}')),
          const ListTile(title: Text('Mahine ke hisaab se')),
          for (final e in monthly.entries) ListTile(dense: true, title: Text(e.key), trailing: Text('${e.value}')),
          const ListTile(title: Text('Sabse bade videos (long-press = delete)')),
          for (final v in videos.take(20))
            ListTile(
                title: Text(v.$1.title ?? 'Video'),
                trailing: Text(mb(v.$2)),
                onLongPress: () async {
                  final yes = await ask(context, 'Delete karne ke liye HAAN likho');
                  if (yes?.trim().toUpperCase() != 'HAAN') return;
                  final gone = await PhotoManager.editor.deleteWithIds([v.$1.id]);
                  if (gone.isNotEmpty) await load();
                }),
        ]));
  }
}
