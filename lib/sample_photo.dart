import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'models.dart';

Uint8List samplePhoto() {
  final image = img.Image(width: 640, height: 480);
  for (final pixel in image) {
    final x = pixel.x, y = pixel.y;
    if (y >= 360) {
      final ink = RenderSettings.estimatedPalette[(x ~/ 107).clamp(0, 5)];
      pixel.setRgb(ink[0], ink[1], ink[2]);
    } else if (y >= 280) {
      final gray = (x * 255 / 639).round();
      pixel.setRgb(gray, gray, gray);
    } else {
      pixel.setRgb(
        (x * 255 / 639).round(),
        (y * 255 / 279).round(),
        (255 - x * 255 / 639).round(),
      );
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}
