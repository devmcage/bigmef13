import 'package:bigme_studio/library_indexed.dart';
import 'package:bigme_studio/models.dart';
import 'package:bigme_studio/sample_photo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_shim.dart';

void main() {
  test(
    'browser database persists image bytes and playlists across reopen',
    () async {
      final factory = newIdbFactoryMemory();
      final library = await Library.openWithFactory(factory);
      final bytes = samplePhoto();
      final photo = await library.importBytes(bytes, 'Example.png');
      library.playlists.add(
        Playlist(id: 'p', name: 'Gallery', photoIds: [photo.id]),
      );
      await library.save();
      library.dispose();
      final reopened = await Library.openWithFactory(factory);
      expect(reopened.photos.single.name, 'Example.png');
      expect(await reopened.readPhoto(reopened.photos.single), bytes);
      expect(reopened.playlists.single.photoIds, [photo.id]);
      await reopened.remove(reopened.photos.single);
      expect(reopened.playlists.single.photoIds, isEmpty);
      await expectLater(reopened.readPhoto(photo), throwsStateError);
      reopened.dispose();
    },
  );
  test(
    'browser color presets persist independently of photos across reopen',
    () async {
      final factory = newIdbFactoryMemory();
      final library = await Library.openWithFactory(factory);
      library.colorPresets.add(
        ColorPreset(
          id: 'warm',
          name: 'Warm artwork',
          settings: const RenderSettings(
            exposure: .25,
            warmth: 6,
            sharpness: .4,
            saturation: 1.2,
            dither: false,
            ditherMethod: 'none',
            colorProfile: 'balanced',
          ),
        ),
      );
      await library.save();
      library.dispose();
      final reopened = await Library.openWithFactory(factory);
      final preset = reopened.colorPresets.single;
      expect(preset.name, 'Warm artwork');
      final applied = preset.applyTo(
        const RenderSettings(
          width: 1200,
          height: 1600,
          crop: true,
          rotation: 3,
        ),
      );
      expect(applied.exposure, .25);
      expect(applied.warmth, 6);
      expect(applied.saturation, 1.2);
      expect(applied.sharpness, .4);
      expect(applied.dither, false);
      expect(applied.ditherMethod, 'none');
      expect(applied.colorProfile, 'balanced');
      expect(
        (applied.width, applied.height, applied.rotation),
        (1200, 1600, 3),
      );
      expect(applied.crop, true);
      expect(reopened.photos, isEmpty);
      reopened.colorPresets.clear();
      await reopened.save();
      reopened.dispose();
      final deleted = await Library.openWithFactory(factory);
      expect(deleted.colorPresets, isEmpty);
      deleted.dispose();
    },
  );
}
