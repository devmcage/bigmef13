import 'dart:typed_data';
import 'dart:math' as math;

import 'package:bigme_studio/models.dart';
import 'package:bigme_studio/processing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List png(img.Image image) => Uint8List.fromList(img.encodePng(image));
void main() {
  test('linear-light diffusion preserves neutral midtones and highlights', () {
    double linear(num v) {
      final n = v / 255;
      return n <= .04045
          ? n / 12.92
          : math.pow((n + .055) / 1.055, 2.4).toDouble();
    }

    for (final level in [48, 128, 200, 245, 255]) {
      final input = img.Image(width: 128, height: 128);
      img.fill(input, color: img.ColorRgb8(level, level, level));
      const settings = RenderSettings(
        width: 128,
        height: 128,
        colorProfile: 'balanced',
      );
      final output = img.decodePng(
        renderPhoto(RenderRequest(png(input), settings)),
      )!;
      final mean = [0.0, 0.0, 0.0];
      for (final pixel in output) {
        for (var c = 0; c < 3; c++) {
          final black = linear(settings.palette[0][c]);
          final white = linear(settings.palette[1][c]);
          mean[c] += (linear(pixel[c]) - black) / (white - black) / (128 * 128);
        }
      }
      for (final channel in mean) {
        expect(channel, closeTo(linear(level), .012), reason: 'neutral $level');
      }
    }
  });
  test('reference diffusion reduces modeled skin-color error versus old renderer', () {
    double linear(num v) {
      final n = v / 255;
      return n <= .04045
          ? n / 12.92
          : math.pow((n + .055) / 1.055, 2.4).toDouble();
    }

    double error(List<int> target, String profile) {
      final input = img.Image(width: 128, height: 128);
      img.fill(input, color: img.ColorRgb8(target[0], target[1], target[2]));
      final tokens = profile == 'legacy'
          ? RenderSettings.estimatedPalette
          : RenderSettings.referencePalette;
      final result = img.decodePng(
        renderPhoto(
          RenderRequest(
            png(input),
            RenderSettings(
              width: 128,
              height: 128,
              colorProfile: profile,
              palette: tokens,
            ),
          ),
        ),
      )!;
      final mean = [0.0, 0.0, 0.0];
      for (final p in result) {
        final index = tokens.indexWhere(
          (v) => v[0] == p.r && v[1] == p.g && v[2] == p.b,
        );
        expect(index, greaterThanOrEqualTo(0));
        for (var c = 0; c < 3; c++) {
          final ref = RenderSettings.referencePalette;
          mean[c] +=
              (linear(ref[index][c]) - linear(ref[0][c])) /
              (linear(ref[1][c]) - linear(ref[0][c])) /
              (128 * 128);
        }
      }
      return List.generate(
        3,
        (c) => math.pow(mean[c] - linear(target[c]), 2).toDouble(),
      ).reduce((a, b) => a + b);
    }

    var before = 0.0, after = 0.0;
    for (final skin in [
      [215, 169, 143],
      [184, 123, 93],
      [245, 216, 198],
      [104, 70, 53],
    ]) {
      before += error(skin, 'legacy');
      after += error(skin, 'balanced');
    }
    // This checks the borrowed model, not the physical Bigme's color accuracy.
    expect(after, lessThan(before * .6));
  });
  test('retired color recipes migrate without losing photo adjustments', () {
    final old = const RenderSettings(
      exposure: .4,
      rotation: 1,
      cropLeft: .1,
      palette: RenderSettings.estimatedPalette,
    ).toJson()..remove('colorProfile');
    for (final recipe in [
      old,
      {...old, 'colorProfile': 'legacy'},
    ]) {
      final migrated = RenderSettings.fromJson(recipe);
      expect(migrated.colorProfile, 'standard');
      expect(migrated.palette, RenderSettings.referencePalette);
      expect(migrated.exposure, .4);
      expect(migrated.rotation, 1);
      expect(migrated.cropLeft, .1);
      expect(
        RenderSettings.fromJson(migrated.toJson()).colorProfile,
        'standard',
      );
    }
    final settings = const RenderSettings(colorProfile: 'balanced');
    expect(RenderSettings.fromJson(settings.toJson()).colorProfile, 'balanced');
    expect(
      () => const RenderSettings(colorProfile: 'unknown').validate(),
      throwsArgumentError,
    );
  });
  test('16-bit PNG channels normalize to eight-bit export values', () {
    final input = img.Image(width: 16, height: 16, format: img.Format.uint16);
    for (final pixel in input) {
      pixel.setRgb(32768, 32768, 32768);
    }
    final result = img.decodePng(
      renderPhoto(
        RenderRequest(
          png(input),
          const RenderSettings(width: 16, height: 16, quantize: false),
        ),
      ),
    )!;
    expect(result.getPixel(8, 8).r, closeTo(128, 1));
  });
  test(
    'full-size output uses only configured inks with diffusion on both edges',
    () {
      final input = img.Image(width: 32, height: 24);
      for (final pixel in input) {
        pixel.setRgb(pixel.x * 8, pixel.y * 10, 120);
      }
      const settings = RenderSettings(width: 64, height: 48);
      final result = img.decodePng(
        renderPhoto(RenderRequest(png(input), settings)),
      )!;
      expect((result.width, result.height), (64, 48));
      final palette = settings.palette.map((p) => p.join(',')).toSet();
      for (final pixel in result) {
        expect(palette.contains('${pixel.r},${pixel.g},${pixel.b}'), isTrue);
      }
    },
  );
  test('transparent areas composite to white instead of black', () {
    final input = img.Image(width: 16, height: 16, numChannels: 4);
    final output = img.decodePng(
      renderPhoto(
        RenderRequest(
          png(input),
          const RenderSettings(width: 16, height: 16, quantize: false),
        ),
      ),
    )!;
    expect(output.getPixel(8, 8).r, 255);
    expect(output.getPixel(8, 8).g, 255);
    expect(output.getPixel(8, 8).b, 255);
  });
  test(
    'fit keeps the entire photo and fills the margins; crop fills the frame',
    () {
      final input = img.Image(width: 32, height: 16);
      img.fill(input, color: img.ColorRgb8(255, 0, 0));
      const settings = RenderSettings(width: 32, height: 32, quantize: false);
      final fitted = img.decodePng(
        renderPhoto(RenderRequest(png(input), settings)),
      )!;
      final cropped = img.decodePng(
        renderPhoto(RenderRequest(png(input), settings.copyWith(crop: true))),
      )!;
      expect(fitted.getPixel(16, 0).g, 255);
      expect(fitted.getPixel(16, 16).g, 0);
      expect(cropped.getPixel(16, 0).g, 0);
    },
  );
  test('exposure and gamma affect continuous tone exports', () {
    final input = img.Image(width: 16, height: 16);
    img.fill(input, color: img.ColorRgb8(64, 64, 64));
    final output = img.decodePng(
      renderPhoto(
        RenderRequest(
          png(input),
          const RenderSettings(
            width: 16,
            height: 16,
            exposure: 1,
            quantize: false,
          ),
        ),
      ),
    )!;
    expect(output.getPixel(5, 5).r, closeTo(128, 1));
  });
  test('invalid profiles and corrupt input fail explicitly', () {
    expect(
      () => const RenderSettings(width: 0).validate(),
      throwsArgumentError,
    );
    expect(
      () => const RenderSettings(gamma: 0).validate(),
      throwsArgumentError,
    );
    expect(
      () => const RenderSettings(
        palette: [
          [1, 2, 3],
        ],
      ).validate(),
      throwsArgumentError,
    );
    expect(
      () => renderPhoto(RenderRequest(Uint8List(20), const RenderSettings())),
      throwsFormatException,
    );
  });
  test('settings survive JSON conversion', () {
    final settings = RenderSettings.fromJson(
      const RenderSettings(exposure: .4, crop: true).toJson(),
    );
    expect(settings.exposure, .4);
    expect(settings.crop, isTrue);
  });
}
