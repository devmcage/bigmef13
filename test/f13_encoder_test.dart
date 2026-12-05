import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:bigme_studio/models.dart';
import 'package:bigme_studio/processing.dart';

void main() {
  test('F13 ink codes, portrait rotation and even/odd scan banks', () {
    final palette = RenderSettings.estimatedPalette;
    final source = img.Image(width: 1600, height: 1200);
    source.clear(img.ColorRgb8(palette[1][0], palette[1][1], palette[1][2]));
    void color(int x, int y, int ink) => source.setPixelRgb(
      x,
      y,
      palette[ink][0],
      palette[ink][1],
      palette[ink][2],
    );
    // At destination portrait scan pixels 0,1,600,601,1200,1201.
    color(1599, 0, 0);
    color(1599, 1, 2); // black/red: 03
    color(1599, 600, 3);
    color(1599, 601, 4); // yellow/blue: 25
    color(1598, 0, 5);
    color(1598, 1, 1); // green/white: 61
    final bytes = encodeF13(source, palette);
    expect(bytes.length, 960000);
    expect(bytes[0], 0x03);
    expect(bytes[300], 0x61);
    expect(bytes[480000], 0x25);
    expect(bytes[1], 0x11);
    expect(bytes[480001], 0x11);
  });
  test('encoder rejects image containers and non-panel dimensions', () {
    expect(
      () => encodeF13(
        img.Image(width: 16, height: 16),
        RenderSettings.estimatedPalette,
      ),
      throwsArgumentError,
    );
    expect(
      () => renderPhoto(
        RenderRequest(
          Uint8List(0),
          const RenderSettings(quantize: false),
          packedF13: true,
        ),
      ),
      throwsArgumentError,
    );
  });
  test('portrait output keeps scan orientation and high nibble first', () {
    final palette = RenderSettings.estimatedPalette;
    final source = img.Image(width: 1200, height: 1600);
    source.clear(img.ColorRgb8(palette[1][0], palette[1][1], palette[1][2]));
    source.setPixelRgb(0, 0, palette[5][0], palette[5][1], palette[5][2]);
    source.setPixelRgb(1, 0, palette[4][0], palette[4][1], palette[4][2]);
    expect(encodeF13(source, palette)[0], 0x65);
  });
}
