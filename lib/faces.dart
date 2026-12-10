import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:face_detection_tflite/face_detection_tflite.dart' as fdt;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

/// On-device grouping of the same face (model ships inside face_detection_tflite).
class People {
  fdt.FaceDetector? detector;
  List people = [];

  Future<File> _file(String n) async => File('${(await getApplicationDocumentsDirectory()).path}/$n');

  Future<bool> load() async {
    final f = await _file('people.json');
    if (await f.exists()) people = jsonDecode(await f.readAsString());
    try {
      detector ??= await fdt.FaceDetector.create();
    } catch (e) {
      debugPrint('Face model load failed: $e');
    }
    return detector != null;
  }

  Future<void> save() async => (await _file('people.json')).writeAsString(jsonEncode(people));

  Future<void> rename(String old, String name) async {
    for (final p in people) {
      if (p['name'] == old) p['name'] = name;
    }
    await save();
  }

  Future<List<String>> namesIn(AssetEntity a) async {
    final bytes = await a.thumbnailDataWithSize(const ThumbnailSize(1600, 1600), quality: 95);
    if (bytes == null) return [];
    final found = await detector!.detectFacesFromBytes(bytes, mode: fdt.FaceDetectionMode.full);
    final names = <String>{};
    for (final face in found) {
      if (face.widthFraction < 0.05) continue;
      final emb = await detector!.getFaceEmbedding(face, bytes);
      final vec = List<double>.from(emb);
      Map? best;
      var score = 0.6; // higher = stricter matching
      for (final p in people) {
        for (final v in p['v']) {
          var dot = 0.0, x = 0.0, y = 0.0;
          for (var i = 0; i < vec.length; i++) {
            final double w = (v[i] as num).toDouble();
            dot += vec[i] * w;
            x += vec[i] * vec[i];
            y += w * w;
          }
          final sim = dot / sqrt(x * y);
          if (sim > score) {
            score = sim;
            best = p;
          }
        }
      }
      if (best == null) {
        best = {'name': 'Person ${people.length + 1}', 'v': [vec]};
        people.add(best);
      } else if (best['v'].length < 8) {
        best['v'].add(vec);
      }
      if (best['name'] != 'ignore') names.add(best['name']);
    }
    await save();
    return names.toList();
  }
}

class Slideshow extends StatefulWidget {
  final List<AssetEntity> photos;
  const Slideshow(this.photos, {super.key});
  @override
  State<Slideshow> createState() => _SlideshowState();
}

class _SlideshowState extends State<Slideshow> {
  int i = 0;
  late final Timer timer = Timer.periodic(const Duration(seconds: 3), (_) => setState(() => i = (i + 1) % widget.photos.length));
  @override
  void initState() {
    super.initState();
    timer.isActive;
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
      onTap: () => Navigator.pop(context),
      child: ColoredBox(
          color: Colors.black,
          child: FutureBuilder(
              key: ValueKey(i),
              future: widget.photos[i].thumbnailDataWithSize(const ThumbnailSize(1600, 1600)),
              builder: (_, s) => s.data == null ? const SizedBox() : Image.memory(s.data!, fit: BoxFit.contain))));
}
