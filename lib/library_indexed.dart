import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:idb_shim/idb_browser.dart';
import 'package:idb_shim/idb_shim.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'models.dart';

// Binary photos live in IndexedDB, not quota-limited localStorage or server files.
class Library extends ChangeNotifier {
  final Database database;
  List<Photo> photos = [];
  List<Playlist> playlists = [];
  List<ColorPreset> colorPresets = [];
  RenderSettings settings = const RenderSettings();
  String? recoveryMessage;
  Library(this.database);
  static Future<Library> open() => openWithFactory(idbFactoryWeb);
  static Future<Library> openWithFactory(
    IdbFactory factory, {
    String name = 'bigme-studio-v1',
  }) async {
    final db = await factory.open(
      name,
      version: 1,
      onUpgradeNeeded: (event) {
        event.database.createObjectStore('photos');
        event.database.createObjectStore('meta');
      },
    );
    final library = Library(db);
    await library.load();
    return library;
  }

  Map<String, dynamic> _metadata() => {
    'version': 1,
    'photos': photos.map((v) => v.toJson()).toList(),
    'playlists': playlists.map((v) => v.toJson()).toList(),
    'settings': settings.toJson(),
    'colorPresets': colorPresets.map((v) => v.toJson()).toList(),
  };
  void _read(String data) {
    final j = jsonDecode(data) as Map<String, dynamic>;
    if (j['version'] != 1) {
      throw const FormatException('Unsupported browser library version.');
    }
    final loaded = (j['photos'] as List)
        .map((v) => Photo.fromJson(v as Map<String, dynamic>))
        .toList();
    final lists = (j['playlists'] as List)
        .map((v) => Playlist.fromJson(v as Map<String, dynamic>))
        .toList();
    final profile = RenderSettings.fromJson(
      j['settings'] as Map<String, dynamic>,
    );
    final presets = (j['colorPresets'] as List? ?? [])
        .map((v) => ColorPreset.fromJson(v as Map<String, dynamic>))
        .toList();
    photos = loaded;
    playlists = lists;
    settings = profile;
    colorPresets = presets;
  }

  Future<void> load() async {
    final tx = database.transaction('meta', idbModeReadOnly);
    final store = tx.objectStore('meta');
    final current = await store.getObject('library') as String?;
    final backup = await store.getObject('backup') as String?;
    await tx.completed;
    if (current == null) return;
    try {
      _read(current);
    } catch (_) {
      if (backup == null) rethrow;
      _read(backup);
      final recovery = database.transaction('meta', idbModeReadWrite);
      await recovery
          .objectStore('meta')
          .put(current, 'damaged-${DateTime.now().millisecondsSinceEpoch}');
      await recovery.completed;
      recoveryMessage = 'Recovered browser library from backup. Damaged metadata was preserved.';
    }
  }

  Future<void> _writeMetadata(Transaction tx) async {
    final store = tx.objectStore('meta');
    final previous = await store.getObject('library');
    if (previous != null) await store.put(previous, 'backup');
    await store.put(jsonEncode(_metadata()), 'library');
  }

  Future<void> save() async {
    final tx = database.transaction('meta', idbModeReadWrite);
    await _writeMetadata(tx);
    await tx.completed;
    notifyListeners();
  }

  Future<Uint8List> readPhoto(Photo photo) async {
    final tx = database.transaction('photos', idbModeReadOnly);
    final result = await tx.objectStore('photos').getObject(photo.id);
    await tx.completed;
    if (result == null) {
      throw StateError('Photo is missing from browser storage.');
    }
    return result is Uint8List
        ? result
        : Uint8List.fromList(List<int>.from(result as List));
  }

  Future<Photo> importBytes(Uint8List bytes, String name) async {
    if (bytes.length > 40 * 1024 * 1024) {
      throw const FormatException('File exceeds 40 MB.');
    }
    final info = img.findDecoderForData(bytes)?.startDecode(bytes);
    if (info == null ||
        info.width < 1 ||
        info.height < 1 ||
        info.width * info.height > 40000000) {
      throw const FormatException(
        'Unsupported image or larger than 40 megapixels.',
      );
    }
    final id = newId();
    final photo = Photo(
      id: id,
      name: p.basename(name),
      file: id,
      imported: DateTime.now(),
    );
    photos.add(photo);
    try {
      final tx = database.transactionList(['meta', 'photos'], idbModeReadWrite);
      await tx.objectStore('photos').put(bytes, id);
      await _writeMetadata(tx);
      await tx.completed;
    } catch (_) {
      photos.remove(photo);
      rethrow;
    }
    notifyListeners();
    return photo;
  }

  Future<void> remove(Photo photo) async {
    final oldPhotos = [...photos];
    final oldLists = {
      for (final list in playlists) list.id: [...list.photoIds],
    };
    photos.removeWhere((v) => v.id == photo.id);
    for (final list in playlists) {
      list.photoIds.removeWhere((id) => id == photo.id);
    }
    try {
      final tx = database.transactionList(['meta', 'photos'], idbModeReadWrite);
      await tx.objectStore('photos').delete(photo.id);
      await _writeMetadata(tx);
      await tx.completed;
    } catch (_) {
      photos = oldPhotos;
      for (final list in playlists) {
        list.photoIds = oldLists[list.id]!;
      }
      rethrow;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    database.close();
    super.dispose();
  }
}
