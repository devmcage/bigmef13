import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'models.dart';

class Library extends ChangeNotifier {
  final Directory root;
  List<Photo> photos = [];
  List<Playlist> playlists = [];
  List<ColorPreset> colorPresets = [];
  RenderSettings settings = const RenderSettings();
  String? recoveryMessage;
  Library(this.root);
  static Future<Library> open() async {
    final support = await getApplicationSupportDirectory();
    final library = Library(Directory(p.join(support.path, 'BigmeStudio')));
    await library.load();
    return library;
  }

  Future<Uint8List> readPhoto(Photo photo) =>
      File(photoPath(photo)).readAsBytes();
  String photoPath(Photo photo) => p.join(root.path, 'photos', photo.file);
  Future<void> load() async {
    await Directory(p.join(root.path, 'photos')).create(recursive: true);
    final file = File(p.join(root.path, 'library.json'));
    if (!await file.exists()) return;
    try {
      _read(await file.readAsString());
    } catch (error) {
      final backup = File('${file.path}.bak');
      if (await backup.exists()) {
        try {
          _read(await backup.readAsString());
          recoveryMessage =
              'Recovered library from backup. The damaged file was preserved.';
        } catch (_) {
          rethrow;
        }
      } else {
        rethrow;
      }
      await file.copy(
        '${file.path}.damaged-${DateTime.now().millisecondsSinceEpoch}',
      );
    }
  }

  void _read(String data) {
    final j = jsonDecode(data) as Map<String, dynamic>;
    if (j['version'] != 1) {
      throw const FormatException('Unsupported library version.');
    }
    final loaded = (j['photos'] as List)
        .map((v) => Photo.fromJson(v as Map<String, dynamic>))
        .toList();
    if (loaded.any((v) => p.basename(v.file) != v.file)) {
      throw const FormatException('Invalid photo path.');
    }
    final lists = (j['playlists'] as List)
        .map((v) => Playlist.fromJson(v as Map<String, dynamic>))
        .toList();
    final options = RenderSettings.fromJson(
      j['settings'] as Map<String, dynamic>,
    );
    final presets = (j['colorPresets'] as List? ?? [])
        .map((v) => ColorPreset.fromJson(v as Map<String, dynamic>))
        .toList();
    photos = loaded;
    playlists = lists;
    settings = options;
    colorPresets = presets;
  }

  Future<void> save() async {
    final file = File(p.join(root.path, 'library.json'));
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'version': 1,
        'photos': photos.map((v) => v.toJson()).toList(),
        'playlists': playlists.map((v) => v.toJson()).toList(),
        'settings': settings.toJson(),
        'colorPresets': colorPresets.map((v) => v.toJson()).toList(),
      }),
      flush: true,
    );
    if (await file.exists()) await file.copy('${file.path}.bak');
    await temp.rename(file.path);
    notifyListeners();
  }

  Future<Photo> importPhoto(String path, String name) async {
    final source = File(path);
    if (await source.length() > 40 * 1024 * 1024) {
      throw const FormatException('File exceeds 40 MB.');
    }
    final bytes = await source.readAsBytes();
    return importBytes(bytes, name);
  }

  Future<Photo> importBytes(Uint8List bytes, String name) async {
    if (bytes.length > 40 * 1024 * 1024) {
      throw const FormatException('File exceeds 40 MB.');
    }
    final valid = await compute(_validImage, bytes);
    if (!valid) {
      throw const FormatException(
        'Unsupported image or larger than 40 megapixels.',
      );
    }
    final id = newId();
    final file = '$id${p.extension(p.basename(name)).toLowerCase()}';
    await File(p.join(root.path, 'photos', file))
        .writeAsBytes(bytes, flush: true);
    final photo = Photo(
      id: id,
      name: p.basename(name),
      file: file,
      imported: DateTime.now(),
    );
    photos.add(photo);
    await save();
    return photo;
  }

  // Remove only app-managed copies, never the originals selected at import.
  Future<void> remove(Photo photo) async {
    photos.removeWhere((v) => v.id == photo.id);
    for (final list in playlists) {
      list.photoIds.removeWhere((v) => v == photo.id);
    }
    await save();
    final file = File(photoPath(photo));
    if (await file.exists()) await file.delete();
  }
}

bool _validImage(Uint8List bytes) {
  try {
    final info = img.findDecoderForData(bytes)?.startDecode(bytes);
    return info != null &&
        info.width > 0 &&
        info.height > 0 &&
        info.width * info.height <= 40000000;
  } catch (_) {
    return false;
  }
}
