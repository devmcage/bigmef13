import 'dart:io';

import 'package:bigme_studio/library.dart';
import 'package:bigme_studio/models.dart';
import 'package:bigme_studio/frame_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('bigme-test-');
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });
  test('import copies originals, persists playlists, and local removal preserves source', () async {
    final original = File(p.join(temp.path, 'original.png'));
    await original.writeAsBytes(
      img.encodePng(img.Image(width: 16, height: 16)),
    );
    final lib = Library(Directory(p.join(temp.path, 'library')));
    await lib.load();
    final photo = await lib.importPhoto(original.path, 'My photo.png');
    expect(await File(lib.photoPath(photo)).exists(), isTrue);
    lib.playlists.add(
      Playlist(id: 'list', name: 'Gallery', photoIds: [photo.id], minutes: 30),
    );
    await lib.save();
    final reloaded = Library(lib.root);
    await reloaded.load();
    expect(reloaded.photos.single.name, 'My photo.png');
    expect(reloaded.playlists.single.minutes, 30);
    await reloaded.remove(reloaded.photos.single);
    expect(await original.exists(), isTrue);
    expect(await File(lib.photoPath(photo)).exists(), isFalse);
    expect(reloaded.playlists.single.photoIds, isEmpty);
  });
  test(
    'damaged library recovers its last backup and preserves damaged data',
    () async {
      final lib = Library(Directory(p.join(temp.path, 'library')));
      await lib.load();
      await lib.save();
      await lib.save();
      await File(p.join(lib.root.path, 'library.json'))
          .writeAsString('{broken');
      final reloaded = Library(lib.root);
      await reloaded.load();
      expect(reloaded.recoveryMessage, isNotNull);
      expect(
        await lib.root.list().where((f) => f.path.contains('.damaged-')).length,
        1,
      );
    },
  );
  test(
    'saved color presets survive reopening and leave photo composition intact',
    () async {
      final lib = Library(Directory(p.join(temp.path, 'library')));
      await lib.load();
      lib.colorPresets.add(
        ColorPreset(
          id: 'portrait',
          name: 'My portrait',
          settings: const RenderSettings(
            exposure: .4,
            sharpness: .3,
            colorProfile: 'balanced',
            ditherMethod: 'stucki',
            width: 1200,
            height: 1600,
            rotation: 2,
            cropLeft: .2,
          ),
        ),
      );
      await lib.save();
      final reopened = Library(lib.root);
      await reopened.load();
      final preset = reopened.colorPresets.single;
      expect(preset.name, 'My portrait');
      final applied = preset.applyTo(
        const RenderSettings(
          width: 1600,
          height: 1200,
          rotation: 1,
          crop: true,
          cropTop: .1,
        ),
      );
      expect(applied.exposure, .4);
      expect(applied.sharpness, .3);
      expect(applied.colorProfile, 'balanced');
      expect(applied.ditherMethod, 'stucki');
      expect(
        (applied.width, applied.height, applied.rotation),
        (1600, 1200, 1),
      );
      expect(applied.crop, true);
      expect(applied.cropTop, .1);
      expect(applied.cropLeft, 0);
      reopened.colorPresets.clear();
      await reopened.save();
      await lib.load();
      expect(lib.colorPresets, isEmpty);
    },
  );
  test(
    'unverified device transport never reports successful commands',
    () async {
      final transport = UnverifiedF13Transport();
      await expectLater(transport.listPhotos(), throwsUnsupportedError);
      await expectLater(
        transport.upload('photo.png', []),
        throwsUnsupportedError,
      );
      await expectLater(transport.delete('id'), throwsUnsupportedError);
      await expectLater(
        transport.startSlideshow(['id'], const Duration(minutes: 1), false),
        throwsUnsupportedError,
      );
      await expectLater(transport.stopSlideshow(), throwsUnsupportedError);
    },
  );
}
