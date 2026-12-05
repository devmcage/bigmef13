import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bigme_studio/dither_options.dart';
import 'package:bigme_studio/models.dart';
import 'package:bigme_studio/processing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List png(img.Image image) => Uint8List.fromList(img.encodePng(image));

void main() {
  test(
    'diffusion kernels conserve error with only the documented Atkinson loss',
    () {
      for (final entry in diffusionKernels.entries) {
        expect(
          entry.value.fold<double>(0, (sum, tap) => sum + tap.$3),
          closeTo(entry.key == 'atkinson' ? .75 : 1, 1e-12),
          reason: entry.key,
        );
        for (final tap in entry.value) {
          expect(tap.$3, greaterThan(0));
          expect(tap.$2, inInclusiveRange(0, 2));
          expect(tap.$2 > 0 || tap.$1 > 0, true);
        }
      }
    },
  );

  test(
    'all dither options render six inks and survive saved-preset serialization',
    () {
      final source = img.Image(width: 48, height: 32);
      for (final p in source) {
        p.setRgb(
          (p.x * 17 + p.y * 11) % 256,
          (p.x * 7 + p.y * 31) % 256,
          (p.x * 29 + p.y * 3) % 256,
        );
      }
      final bytes = png(source);
      final original = Uint8List.fromList(bytes);
      for (final profile in ['standard', 'balanced']) {
        final outputs = <String>{};
        for (final option in DitherOption.values) {
          final settings = RenderSettings(
            width: 48,
            height: 32,
            colorProfile: profile,
            ditherMethod: option.id,
          );
          final image = img.decodePng(
            renderPhoto(RenderRequest(bytes, settings)),
          )!;
          final inks = settings.palette.map((ink) => ink.join(',')).toSet();
          for (final p in image) {
            expect(
              inks.contains('${p.r},${p.g},${p.b}'),
              true,
              reason: option.id,
            );
          }
          outputs.add(image.getBytes().join(','));
          final saved = ColorPreset(
            id: option.id,
            name: option.label,
            settings: settings,
          );
          final loaded = ColorPreset.fromJson(saved.toJson());
          expect(
            loaded.applyTo(const RenderSettings()).ditherMethod,
            option.id,
          );
        }
        expect(outputs.length, DitherOption.values.length, reason: profile);
      }
      expect(bytes, original);
    },
  );

  test('wide kernels agree with an independent scalar reference at borders and reversed rows', () {
    // Full-image scalar buffers intentionally differ from the production RGB
    // three-row ring. Independent coefficient lists cover reach-2 and 6/8 loss.
    const references = <String, (double, List<(int, int, int)>)>{
      'jarvis': (
        48,
        [
          (1, 0, 7),
          (2, 0, 5),
          (-2, 1, 3),
          (-1, 1, 5),
          (0, 1, 7),
          (1, 1, 5),
          (2, 1, 3),
          (-2, 2, 1),
          (-1, 2, 3),
          (0, 2, 5),
          (1, 2, 3),
          (2, 2, 1),
        ],
      ),
      'atkinson': (
        8,
        [(1, 0, 1), (2, 0, 1), (-1, 1, 1), (0, 1, 1), (1, 1, 1), (0, 2, 1)],
      ),
    };
    final source = img.Image(width: 16, height: 16);
    for (final p in source) {
      final gray = 48 + (p.x * 13 + p.y * 19) % 160;
      p.setRgb(gray, gray, gray);
    }
    for (final method in references.entries) {
      final residuals = List.generate(16, (_) => List.filled(16, 0.0));
      final expected = List.generate(16, (_) => List.filled(16, 0));
      for (var y = 0; y < 16; y++) {
        final direction = y.isOdd ? -1 : 1;
        for (var n = 0; n < 16; n++) {
          final x = y.isOdd ? 15 - n : n;
          final gamma = source.getPixel(x, y).r / 255;
          final light = gamma <= .04045
              ? gamma / 12.92
              : math.pow((gamma + .055) / 1.055, 2.4).toDouble();
          final value = light + residuals[y][x];
          final selected = value <= .5 ? 0 : 1;
          expected[y][x] = selected;
          for (final tap in method.value.$2) {
            final nx = x + tap.$1 * direction, ny = y + tap.$2;
            if (nx >= 0 && nx < 16 && ny < 16) {
              residuals[ny][nx] +=
                  (value - selected) * (tap.$3 / method.value.$1);
            }
          }
        }
      }
      final actual = img.decodePng(
        renderPhoto(
          RenderRequest(
            png(source),
            RenderSettings(width: 16, height: 16, ditherMethod: method.key),
          ),
        ),
      )!;
      for (final p in actual) {
        final ink = RenderSettings.referencePalette[expected[p.y][p.x]];
        expect([p.r, p.g, p.b], ink, reason: '${method.key}: ${p.x},${p.y}');
      }
    }
  });

  test('Lab matching is perceptual rather than an alias for RGB matching', () {
    final source = img.Image(width: 16, height: 16);
    img.fill(source, color: img.ColorRgb8(100, 150, 190));
    for (final method in ['floydRgb', 'floydLabRgb', 'floydLab']) {
      final image = img.decodePng(
        renderPhoto(
          RenderRequest(
            png(source),
            RenderSettings(
              width: 16,
              height: 16,
              dither: false,
              ditherMethod: method,
            ),
          ),
        ),
      )!;
      final expected =
          RenderSettings.referencePalette[method == 'floydRgb' ? 4 : 1];
      expect([
        image.getPixel(8, 8).r,
        image.getPixel(8, 8).g,
        image.getPixel(8, 8).b,
      ], expected);
    }
  });

  test(
    'Lab diffusion packs full-resolution output using only supported F13 codes',
    () {
      final source = img.Image(width: 32, height: 24);
      for (final p in source) {
        p.setRgb(p.x * 8, p.y * 10, (p.x + p.y) * 4);
      }
      final bytes = renderPhoto(
        RenderRequest(
          png(source),
          const RenderSettings(
            colorProfile: 'balanced',
            ditherMethod: 'floydLab',
          ),
          packedF13: true,
        ),
      );
      expect(bytes.length, 960000);
      const codes = {0, 1, 2, 3, 5, 6};
      expect(
        bytes.every((b) => codes.contains(b >> 4) && codes.contains(b & 15)),
        true,
      );
    },
  );
}
