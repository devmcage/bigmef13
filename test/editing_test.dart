import 'dart:typed_data';

import 'package:bigme_studio/models.dart';
import 'package:bigme_studio/processing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test(
    'gallery JPEG encoding resizes prepared pixels without repeating edits',
    () {
      final input = img.Image(width: 16, height: 12);
      img.fill(input, color: img.ColorRgb8(90, 120, 150));
      final result = img.decodeJpg(
        renderPhoto(
          RenderRequest(
            Uint8List.fromList(img.encodePng(input)),
            const RenderSettings(
              width: 32,
              height: 24,
              rotation: 1,
              exposure: 2,
            ),
            jpeg: true,
          ),
        ),
      )!;
      expect(result.width, 32);
      expect(result.height, 24);
      expect(result.getPixel(16, 12).r, closeTo(90, 3));
      expect(result.getPixel(16, 12).g, closeTo(120, 3));
    },
  );
  test('sharpness increases local edge contrast before six-ink conversion', () {
    final input = img.Image(width: 32, height: 24);
    for (final p in input) {
      p.setRgb(p.x < 16 ? 80 : 160, p.x < 16 ? 80 : 160, p.x < 16 ? 80 : 160);
    }
    final bytes = Uint8List.fromList(img.encodePng(input));
    final normal = img.decodePng(
      renderPhoto(
        RenderRequest(
          bytes,
          const RenderSettings(width: 32, height: 24, quantize: false),
        ),
      ),
    )!;
    final sharp = img.decodePng(
      renderPhoto(
        RenderRequest(
          bytes,
          const RenderSettings(
            width: 32,
            height: 24,
            quantize: false,
            sharpness: 1,
          ),
        ),
      ),
    )!;
    expect(sharp.getPixel(15, 12).r, lessThan(normal.getPixel(15, 12).r));
    expect(sharp.getPixel(16, 12).r, greaterThan(normal.getPixel(16, 12).r));
    expect(img.decodePng(bytes)!.getPixel(15, 12).r, 80);
    expect(
      () => const RenderSettings(sharpness: 3).validate(),
      throwsArgumentError,
    );
  });

  test('optimized copies retain their source and editing recipe across metadata reload', () {
    final photo = Photo(
      id: 'prepared',
      name: 'prepared.png',
      file: 'prepared.png',
      imported: DateTime(2026),
      sourceId: 'original',
      recipe: const RenderSettings(rotation: 1, sharpness: .4, cropLeft: .1),
    );
    final reloaded = Photo.fromJson(photo.toJson());
    expect(reloaded.sourceId, 'original');
    expect(reloaded.recipe!.rotation, 1);
    expect(reloaded.recipe!.sharpness, .4);
    expect(reloaded.recipe!.cropLeft, .1);
    final old = photo.toJson()
      ..remove('sourceId')
      ..remove('recipe');
    expect(Photo.fromJson(old).recipe, isNull);
  });

  test('rotation and a normalized crop select the requested source pixels', () {
    final input = img.Image(width: 32, height: 16);
    for (final p in input) {
      p.setRgb(p.x < 16 ? 255 : 0, 0, p.x < 16 ? 0 : 255);
    }
    final bytes = Uint8List.fromList(img.encodePng(input));
    final result = img.decodePng(
      renderPhoto(
        RenderRequest(
          bytes,
          const RenderSettings(
            width: 16,
            height: 16,
            rotation: 1,
            cropTop: .5,
            quantize: false,
          ),
        ),
      ),
    )!;
    expect(result.getPixel(8, 8).b, 255);
    expect(result.getPixel(8, 8).r, 0);
    expect(img.decodePng(bytes)!.getPixel(0, 0).r, 255);
  });

  test('dither methods produce distinct, palette-constrained results', () {
    final input = img.Image(width: 32, height: 24);
    img.fill(input, color: img.ColorRgb8(130, 130, 130));
    final bytes = Uint8List.fromList(img.encodePng(input));
    final outputs = <String>[];
    for (final method in ['none', 'ordered', 'floydSteinberg']) {
      final result = img.decodePng(
        renderPhoto(
          RenderRequest(
            bytes,
            RenderSettings(width: 32, height: 24, ditherMethod: method),
          ),
        ),
      )!;
      final inks = RenderSettings.referencePalette
          .map((p) => p.join(','))
          .toSet();
      for (final pixel in result) {
        expect(inks.contains('${pixel.r},${pixel.g},${pixel.b}'), isTrue);
      }
      outputs.add(result.getBytes().join(','));
    }
    expect(outputs.toSet().length, 3);
  });

  test('panel decode inverts all six ink codes and scan-bank boundaries', () {
    final input = img.Image(width: 1200, height: 1600);
    for (final pixel in input) {
      final ink =
          RenderSettings.estimatedPalette[((pixel.x ~/ 20) + pixel.y) % 6];
      pixel.setRgb(ink[0], ink[1], ink[2]);
    }
    final packed = encodeF13(input, RenderSettings.estimatedPalette);
    final decoded = decodeF13(packed, RenderSettings.estimatedPalette);
    expect(decoded.getBytes(), input.getBytes());
    final png = Uint8List.fromList(img.encodePng(decoded));
    // Pack-only deliberately ignores tone/crop fields: the saved simulation is
    // exactly the payload, with no second pass of exposure or dithering.
    expect(
      renderPhoto(
        RenderRequest(
          png,
          const RenderSettings(
            exposure: 1,
            rotation: 2,
            palette: RenderSettings.estimatedPalette,
          ),
          packedF13: true,
          packOnly: true,
        ),
      ),
      packed,
    );
    expect(
      () => decodeF13(Uint8List(20), RenderSettings.estimatedPalette),
      throwsFormatException,
    );
  });

  test(
    'old profiles still load; new editing settings round-trip and validate',
    () {
      final old = const RenderSettings().toJson()
        ..remove('ditherMethod')
        ..remove('rotation')
        ..remove('cropLeft')
        ..remove('cropTop')
        ..remove('cropRight')
        ..remove('cropBottom');
      expect(RenderSettings.fromJson(old).rotation, 0);
      final settings = const RenderSettings(
        rotation: 2,
        cropLeft: .2,
        cropBottom: .8,
        ditherMethod: 'ordered',
      );
      expect(
        RenderSettings.fromJson(settings.toJson()).toJson(),
        settings.toJson(),
      );
      expect(
        () => const RenderSettings(cropLeft: .9, cropRight: .1).validate(),
        throwsArgumentError,
      );
      expect(
        () => const RenderSettings(rotation: 4).validate(),
        throwsArgumentError,
      );
      expect(
        () => const RenderSettings(ditherMethod: 'unknown').validate(),
        throwsArgumentError,
      );
    },
  );
}
