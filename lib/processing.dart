import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'models.dart';
import 'dither_options.dart';

class RenderRequest {
  final Uint8List bytes;
  final RenderSettings settings;
  final bool packedF13;
  final bool decodePanel, packOnly;
  final bool jpeg;
  const RenderRequest(
    this.bytes,
    this.settings, {
    this.packedF13 = false,
    this.decodePanel = false,
    this.packOnly = false,
    this.jpeg = false,
  });
}

// Top-level entry point so all decoding and diffusion runs off the UI isolate.
Uint8List renderPhoto(RenderRequest request) {
  final s = request.settings;
  s.validate();
  if (request.decodePanel) {
    return Uint8List.fromList(
      img.encodePng(decodeF13(request.bytes, s.palette)),
    );
  }
  if (request.packedF13 &&
      (!s.quantize ||
          !((s.width == 1600 && s.height == 1200) ||
              (s.width == 1200 && s.height == 1600)))) {
    throw ArgumentError(
      'F13 uploads require six-ink 1600×1200 or 1200×1600 output.',
    );
  }
  final decoder = img.findDecoderForData(request.bytes);
  final info = decoder?.startDecode(request.bytes);
  if (info == null) {
    throw const FormatException(
      'Unsupported image. Use JPEG, PNG, WebP, BMP or TIFF.',
    );
  }
  if (info.width * info.height > 40000000) {
    throw const FormatException(
      'Image exceeds 40 megapixels. Resize it before importing.',
    );
  }
  var source = decoder!.decodeFrame(0);
  if (source == null) {
    throw const FormatException('Image could not be decoded.');
  }
  source = img.bakeOrientation(source);
  if (request.jpeg) {
    return Uint8List.fromList(
      img.encodeJpg(
        img.copyResize(
          source,
          width: s.width,
          height: s.height,
          interpolation: img.Interpolation.average,
        ),
        quality: 92,
      ),
    );
  }
  if (request.packOnly) return encodeF13(source, s.palette);
  if (s.rotation != 0) source = img.copyRotate(source, angle: s.rotation * 90);
  if (s.cropLeft != 0 ||
      s.cropTop != 0 ||
      s.cropRight != 1 ||
      s.cropBottom != 1) {
    final left = (source.width * s.cropLeft).floor();
    final top = (source.height * s.cropTop).floor();
    source = img.copyCrop(
      source,
      x: left,
      y: top,
      width: math.max(1, (source.width * s.cropRight).ceil() - left),
      height: math.max(1, (source.height * s.cropBottom).ceil() - top),
    );
  }
  final ratio = s.crop
      ? math.max(s.width / source.width, s.height / source.height)
      : math.min(s.width / source.width, s.height / source.height);
  final resized = img.copyResize(
    source,
    width: math.max(1, (source.width * ratio).round()),
    height: math.max(1, (source.height * ratio).round()),
    interpolation: img.Interpolation.average,
  );
  final canvas = img.Image(width: s.width, height: s.height, numChannels: 3);
  img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
  // Composite explicitly: transparent pixels land on white and centered crop is bounded.
  final ox = (s.width - resized.width) ~/ 2,
      oy = (s.height - resized.height) ~/ 2;
  for (var y = 0; y < s.height; y++) {
    for (var x = 0; x < s.width; x++) {
      final sx = x - ox, sy = y - oy;
      if (sx < 0 || sy < 0 || sx >= resized.width || sy >= resized.height) {
        continue;
      }
      final p = resized.getPixel(sx, sy);
      final alpha = p.aNormalized;
      canvas.setPixelRgb(
        x,
        y,
        p.rNormalized * 255 * alpha + 255 * (1 - alpha),
        p.gNormalized * 255 * alpha + 255 * (1 - alpha),
        p.bNormalized * 255 * alpha + 255 * (1 - alpha),
      );
    }
  }
  if (s.sharpness > 0) {
    final blurred = img.gaussianBlur(img.Image.from(canvas), radius: 1);
    for (final pixel in canvas) {
      final soft = blurred.getPixel(pixel.x, pixel.y);
      pixel.setRgb(
        (pixel.r + s.sharpness * (pixel.r - soft.r)).round().clamp(0, 255),
        (pixel.g + s.sharpness * (pixel.g - soft.g)).round().clamp(0, 255),
        (pixel.b + s.sharpness * (pixel.b - soft.b)).round().clamp(0, 255),
      );
    }
  }
  if (s.quantize && s.colorProfile != 'legacy') {
    _linearDither(canvas, s);
    return request.packedF13
        ? encodeF13(canvas, s.palette)
        : Uint8List.fromList(img.encodePng(canvas));
  }
  final paletteLab = s.palette
      .map((p) => _lab(p[0].toDouble(), p[1].toDouble(), p[2].toDouble()))
      .toList();
  var errors = Float64List((s.width + 2) * 3);
  final factor = math.pow(2, s.exposure).toDouble();
  for (var y = 0; y < s.height; y++) {
    final next = Float64List(errors.length);
    final reverse = y.isOdd;
    final direction = reverse ? -1 : 1;
    for (var step = 0; step < s.width; step++) {
      final x = reverse ? s.width - 1 - step : step;
      final p = canvas.getPixel(x, y);
      final rgb = [p.r.toDouble(), p.g.toDouble(), p.b.toDouble()];
      final luma = rgb[0] * .2126 + rgb[1] * .7152 + rgb[2] * .0722;
      for (var c = 0; c < 3; c++) {
        var value = luma + (rgb[c] - luma) * s.saturation;
        value =
            ((value * factor - 127.5) * s.contrast +
                    127.5 +
                    (c == 0
                        ? s.warmth
                        : c == 2
                        ? -s.warmth
                        : 0))
                .clamp(0, 255)
                .toDouble();
        value = 255 * math.pow(value / 255, 1 / s.gamma).toDouble();
        const bayer = [
          [0, 8, 2, 10],
          [12, 4, 14, 6],
          [3, 11, 1, 9],
          [15, 7, 13, 5],
        ];
        final ordered = s.quantize && s.dither && s.ditherMethod == 'ordered'
            ? (bayer[y % 4][x % 4] / 16 - .46875) * 64
            : 0;
        rgb[c] = (value + errors[(x + 1) * 3 + c] + ordered)
            .clamp(0, 255)
            .toDouble();
      }
      if (!s.quantize) {
        canvas.setPixelRgb(
          x,
          y,
          rgb[0].round(),
          rgb[1].round(),
          rgb[2].round(),
        );
        continue;
      }
      final lab = _lab(rgb[0], rgb[1], rgb[2]);
      var best = 0, distance = double.infinity;
      for (var i = 0; i < paletteLab.length; i++) {
        final q = paletteLab[i];
        final d =
            _square(lab[0] - q[0]) +
            _square(lab[1] - q[1]) +
            _square(lab[2] - q[2]);
        if (d < distance) {
          distance = d;
          best = i;
        }
      }
      final selected = s.palette[best];
      canvas.setPixelRgb(x, y, selected[0], selected[1], selected[2]);
      if (s.dither && s.ditherMethod == 'floydSteinberg') {
        for (var c = 0; c < 3; c++) {
          final e = rgb[c] - selected[c];
          errors[(x + 1 + direction) * 3 + c] += e * 7 / 16;
          next[(x + 1 - direction) * 3 + c] += e * 3 / 16;
          next[(x + 1) * 3 + c] += e * 5 / 16;
          next[(x + 1 + direction) * 3 + c] += e / 16;
        }
      }
    }
    errors = next;
  }
  if (request.packedF13) return encodeF13(canvas, s.palette);
  return Uint8List.fromList(img.encodePng(canvas));
}

/// Separate the physical color estimate from the RGB tokens used for packing.
/// Normalize reference reflectance to local paper black/white before matching
/// a light-emitting photograph. Diffusing gamma-encoded RGB (the old path)
/// biases spatial mixtures and clips highlights, particularly in skin tones.
/// Only standard six-ink codes are emitted; no custom waveforms are assumed.
void _linearDither(img.Image canvas, RenderSettings s) {
  final inks = s.colorProfile == 'balanced'
      ? List.generate(
          6,
          (i) => List.generate(3, (c) {
            final black = _linear(s.palette[0][c].toDouble());
            final white = _linear(s.palette[1][c].toDouble());
            if (white - black < .01) {
              throw ArgumentError(
                'The reference needs distinct black and white.',
              );
            }
            return (_linear(s.palette[i][c].toDouble()) - black) /
                (white - black);
          }),
        )
      : <List<double>>[
          [0, 0, 0],
          [1, 1, 1],
          [1, 0, 0],
          [1, 1, 0],
          [0, 0, 1],
          [0, 1, 0],
        ];
  final planes = _gamutPlanes(inks);
  // Precompute pair directions once, rather than allocate several lists for
  // each of fifteen pairs at every pixel of a two-megapixel photograph.
  final pairs = <(int, int, double, double, double, double)>[];
  if (s.dither && s.ditherMethod == 'ordered') {
    for (var i = 0; i < 6; i++) {
      for (var j = i + 1; j < 6; j++) {
        final r = inks[j][0] - inks[i][0];
        final g = inks[j][1] - inks[i][1];
        final b = inks[j][2] - inks[i][2];
        pairs.add((i, j, r, g, b, r * r + g * g + b * b));
      }
    }
  }
  final factor = math.pow(2, s.exposure).toDouble();
  final option = DitherOption.fromId(s.ditherMethod);
  final kernel = s.dither ? diffusionKernels[option.kernel] : null;
  // Match and accumulate in explicitly chosen spaces. Keep signed fractional
  // errors separate from image bytes, including values outside the gamut.
  final errorInks = switch (option.errorSpace) {
    DitherSpace.linearRgb => inks,
    DitherSpace.rgb => inks.map((ink) => ink.map(_srgb).toList()).toList(),
    DitherSpace.lab =>
      inks.map((ink) => _labFromLinear(ink[0], ink[1], ink[2])).toList(),
  };
  final matchingInks = option.labMatching
      ? inks.map((ink) => _labFromLinear(ink[0], ink[1], ink[2])).toList()
      : errorInks;
  // A three-row ring covers every supported kernel without a full-image
  // floating-point buffer. Explicit bounds prevent error wrapping at edges.
  final errorRows = List.generate(3, (_) => Float64List(canvas.width * 3));
  const bayer = [
    [0, 8, 2, 10],
    [12, 4, 14, 6],
    [3, 11, 1, 9],
    [15, 7, 13, 5],
  ];
  for (var y = 0; y < canvas.height; y++) {
    final errors = errorRows[y % 3];
    final direction = y.isOdd ? -1 : 1;
    for (var n = 0; n < canvas.width; n++) {
      final x = y.isOdd ? canvas.width - 1 - n : n;
      final pixel = canvas.getPixel(x, y);
      var rgb = [pixel.r.toDouble(), pixel.g.toDouble(), pixel.b.toDouble()];
      final luma = rgb[0] * .2126 + rgb[1] * .7152 + rgb[2] * .0722;
      for (var c = 0; c < 3; c++) {
        var value = luma + (rgb[c] - luma) * s.saturation;
        value =
            ((value * factor - 127.5) * s.contrast +
                    127.5 +
                    (c == 0
                        ? s.warmth
                        : c == 2
                        ? -s.warmth
                        : 0))
                .clamp(0, 255)
                .toDouble();
        value = 255 * math.pow(value / 255, 1 / s.gamma).toDouble();
        rgb[c] = _linear(value);
      }
      // Reduce chroma along a constant-luminance ray to the six-ink convex
      // gamut. This preserves hue instead of clipping each channel separately.
      final gray = rgb[0] * .2126 + rgb[1] * .7152 + rgb[2] * .0722;
      final chroma = rgb.map((v) => v - gray).toList();
      var amount = 1.0;
      for (final plane in planes) {
        final slope =
            plane[0] * chroma[0] + plane[1] * chroma[1] + plane[2] * chroma[2];
        if (slope > 1e-9) {
          amount = math.min(
            amount,
            (plane[3] - gray * (plane[0] + plane[1] + plane[2])) / slope,
          );
        }
      }
      amount = amount.clamp(0, 1);
      for (var c = 0; c < 3; c++) {
        rgb[c] = gray + chroma[c] * amount;
      }
      if (option.errorSpace == DitherSpace.rgb) {
        for (var c = 0; c < 3; c++) {
          rgb[c] = _srgb(rgb[c]);
        }
      } else if (option.errorSpace == DitherSpace.lab) {
        rgb = _labFromLinear(rgb[0], rgb[1], rgb[2]);
      }
      for (var c = 0; c < 3; c++) {
        rgb[c] += errors[x * 3 + c];
      }
      final matching =
          option.labMatching && option.errorSpace == DitherSpace.rgb
          ? _lab(rgb[0], rgb[1], rgb[2])
          : rgb;
      var best = 0, distance = double.infinity;
      if (s.dither && s.ditherMethod == 'ordered') {
        // Choose a two-ink mixture, then realize its coverage with a Bayer
        // tile; a small channel perturbation cannot represent dark midtones.
        for (final pair in pairs) {
          final r = rgb[0] - inks[pair.$1][0];
          final g = rgb[1] - inks[pair.$1][1];
          final b = rgb[2] - inks[pair.$1][2];
          final fraction = ((r * pair.$3 + g * pair.$4 + b * pair.$5) / pair.$6)
              .clamp(0.0, 1.0);
          final d =
              _square(r - pair.$3 * fraction) +
              _square(g - pair.$4 * fraction) +
              _square(b - pair.$5 * fraction);
          if (d < distance) {
            distance = d;
            best = (bayer[y % 4][x % 4] + .5) / 16 < fraction
                ? pair.$2
                : pair.$1;
          }
        }
      } else {
        for (var i = 0; i < 6; i++) {
          final d =
              _square(matching[0] - matchingInks[i][0]) +
              _square(matching[1] - matchingInks[i][1]) +
              _square(matching[2] - matchingInks[i][2]);
          if (d < distance) {
            distance = d;
            best = i;
          }
        }
      }
      final token = s.palette[best];
      pixel.setRgb(token[0], token[1], token[2]);
      if (kernel != null) {
        final er = rgb[0] - errorInks[best][0];
        final eg = rgb[1] - errorInks[best][1];
        final eb = rgb[2] - errorInks[best][2];
        for (final tap in kernel) {
          final nx = x + tap.$1 * direction, ny = y + tap.$2;
          if (nx < 0 || nx >= canvas.width || ny >= canvas.height) continue;
          final target = errorRows[ny % 3], index = nx * 3;
          target[index] += er * tap.$3;
          target[index + 1] += eg * tap.$3;
          target[index + 2] += eb * tap.$3;
        }
      }
    }
    errors.fillRange(0, errors.length, 0);
  }
}

List<List<double>> _gamutPlanes(List<List<double>> inks) {
  final planes = <List<double>>[];
  for (var i = 0; i < inks.length; i++) {
    for (var j = i + 1; j < inks.length; j++) {
      for (var k = j + 1; k < inks.length; k++) {
        final a = List.generate(3, (c) => inks[j][c] - inks[i][c]);
        final b = List.generate(3, (c) => inks[k][c] - inks[i][c]);
        var normal = [
          a[1] * b[2] - a[2] * b[1],
          a[2] * b[0] - a[0] * b[2],
          a[0] * b[1] - a[1] * b[0],
        ];
        if (normal.every((v) => v.abs() < 1e-9)) continue;
        var offset = List.generate(
          3,
          (c) => normal[c] * inks[i][c],
        ).reduce((a, b) => a + b);
        final sides = inks
            .map(
              (p) =>
                  normal[0] * p[0] +
                  normal[1] * p[1] +
                  normal[2] * p[2] -
                  offset,
            )
            .toList();
        if (sides.any((v) => v > 1e-8) && sides.any((v) => v < -1e-8)) continue;
        if (sides.any((v) => v > 1e-8)) {
          normal = normal.map((v) => -v).toList();
          offset = -offset;
        }
        planes.add([...normal, offset]);
      }
    }
  }
  return planes;
}

/// Inverse of the vendor scan packing. These are estimated ink swatches,
/// so this reconstructs panel pixels, not the original continuous-tone photo.
img.Image decodeF13(Uint8List bytes, List<List<int>> palette) {
  if (bytes.length != 960000) {
    throw const FormatException('Incomplete F13 panel image.');
  }
  final packed = Uint8List(bytes.length);
  var at = 0;
  for (var bank = 0; bank < 2; bank++) {
    for (var block = bank; block < 3200; block += 2) {
      packed.setRange(block * 300, block * 300 + 300, bytes, at);
      at += 300;
    }
  }
  const codes = [0, 1, 3, 2, 5, 6];
  final image = img.Image(width: 1200, height: 1600, numChannels: 3);
  for (var pixel = 0; pixel < 1920000; pixel++) {
    final byte = packed[pixel ~/ 2];
    final code = pixel.isEven ? byte >> 4 : byte & 15;
    final index = codes.indexOf(code);
    if (index < 0) throw const FormatException('Invalid F13 ink code.');
    final rgb = palette[index];
    image.setPixelRgb(pixel % 1200, pixel ~/ 1200, rgb[0], rgb[1], rgb[2]);
  }
  return image;
}

// Panel scan order recovered from the supplied app: portrait, two pixels per
// byte, followed by even 300-byte banks then odd banks. This is not a PNG.
Uint8List encodeF13(img.Image image, List<List<int>> palette) {
  if (palette.length != 6 ||
      palette.map((c) => c.join(',')).toSet().length != 6) {
    throw ArgumentError('F13 uploads require six distinct ink swatches.');
  }
  if (!((image.width == 1600 && image.height == 1200) ||
      (image.width == 1200 && image.height == 1600))) {
    throw ArgumentError('F13 panel dimensions are 1200×1600.');
  }
  const codes = [0, 1, 3, 2, 5, 6];
  final packed = Uint8List(960000);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final p = image.getPixel(x, y);
      final index = palette.indexWhere(
        (c) => c[0] == p.r && c[1] == p.g && c[2] == p.b,
      );
      if (index < 0) {
        throw ArgumentError(
          'Image contains a color outside the six-ink palette.',
        );
      }
      final pixel = image.width == 1600 ? (1599 - x) * 1200 + y : y * 1200 + x;
      packed[pixel ~/ 2] |= codes[index] << (pixel.isEven ? 4 : 0);
    }
  }
  final output = Uint8List(960000);
  var at = 0;
  for (var bank = 0; bank < 2; bank++) {
    for (var block = bank; block < 3200; block += 2) {
      output.setRange(at, at + 300, packed, block * 300);
      at += 300;
    }
  }
  return output;
}

double _square(double v) => v * v;
double _linear(double v) {
  v /= 255;
  return v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
}

List<double> _lab(double r, double g, double b) {
  return _labFromLinear(_linear(r), _linear(g), _linear(b));
}

// Inverse sRGB transfer, extended linearly below zero for signed residuals.
double _srgb(double v) =>
    255 *
    (v <= .0031308
        ? 12.92 * v
        : 1.055 * math.pow(v, 1 / 2.4).toDouble() - .055);

List<double> _labFromLinear(double r, double g, double b) {
  double f(double v) =>
      v > .008856 ? math.pow(v, 1 / 3).toDouble() : 7.787 * v + 16 / 116;
  final x = f((r * .4124564 + g * .3575761 + b * .1804375) / .95047);
  final y = f(r * .2126729 + g * .7151522 + b * .0721750);
  final z = f((r * .0193339 + g * .1191920 + b * .9503041) / 1.08883);
  return [116 * y - 16, 500 * (x - y), 200 * (y - z)];
}
