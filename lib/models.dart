import 'dart:math';

import 'dither_options.dart';

String newId() {
  final random = Random.secure();
  final suffix = List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return '${DateTime.now().microsecondsSinceEpoch}-$suffix';
}

class Photo {
  final String id;
  String name;
  final String file;
  final DateTime imported;
  String? sourceId;
  RenderSettings? recipe;
  Photo({
    required this.id,
    required this.name,
    required this.file,
    required this.imported,
    this.sourceId,
    this.recipe,
  });
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'file': file,
    'imported': imported.toIso8601String(),
    'sourceId': sourceId,
    'recipe': recipe?.toJson(),
  };
  factory Photo.fromJson(Map<String, dynamic> j) => Photo(
    id: j['id'] as String,
    name: j['name'] as String,
    file: j['file'] as String,
    imported: DateTime.parse(j['imported'] as String),
    sourceId: j['sourceId'] as String?,
    recipe: j['recipe'] is Map<String, dynamic>
        ? RenderSettings.fromJson(j['recipe'] as Map<String, dynamic>)
        : null,
  );
}

class Playlist {
  final String id;
  String name;
  List<String> photoIds;
  int minutes;
  bool shuffle;
  Playlist({
    required this.id,
    required this.name,
    List<String>? photoIds,
    this.minutes = 60,
    this.shuffle = false,
  }) : photoIds = photoIds ?? [];
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'photoIds': photoIds,
    'minutes': minutes,
    'shuffle': shuffle,
  };
  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
    id: j['id'] as String,
    name: j['name'] as String,
    photoIds: List<String>.from(j['photoIds'] as List),
    minutes: (j['minutes'] as int).clamp(1, 1440),
    shuffle: j['shuffle'] as bool,
  );
}

class ColorPreset {
  final String id, name;
  final RenderSettings settings;

  ColorPreset({
    required this.id,
    required String name,
    required RenderSettings settings,
  }) : name = name.trim(),
       settings = _colors(settings) {
    if (id.isEmpty || this.name.isEmpty || this.name.length > 60) {
      throw ArgumentError('Use a preset name of 1–60 characters.');
    }
    this.settings.validate();
  }

  // Capture color/detail only; composition belongs to the individual photo.
  static RenderSettings _colors(RenderSettings s) => RenderSettings(
    exposure: s.exposure,
    contrast: s.contrast,
    saturation: s.saturation,
    gamma: s.gamma,
    warmth: s.warmth,
    sharpness: s.sharpness,
    dither: s.dither,
    ditherMethod: s.ditherMethod,
    colorProfile: s.colorProfile,
    palette: s.palette.map((ink) => List<int>.from(ink)).toList(),
  );

  RenderSettings applyTo(RenderSettings photo) => photo.copyWith(
    exposure: settings.exposure,
    contrast: settings.contrast,
    saturation: settings.saturation,
    gamma: settings.gamma,
    warmth: settings.warmth,
    sharpness: settings.sharpness,
    dither: settings.dither,
    ditherMethod: settings.ditherMethod,
    colorProfile: settings.colorProfile,
    palette: settings.palette.map((ink) => List<int>.from(ink)).toList(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'settings': settings.toJson(),
  };

  factory ColorPreset.fromJson(Map<String, dynamic> json) => ColorPreset(
    id: json['id'] as String,
    name: json['name'] as String,
    settings: RenderSettings.fromJson(json['settings'] as Map<String, dynamic>),
  );
}

class RenderSettings {
  final int width, height;
  final double exposure, contrast, saturation, gamma, warmth, sharpness;
  final bool crop, dither, quantize;
  final String ditherMethod;
  final String colorProfile;
  final int rotation;
  final double cropLeft, cropTop, cropRight, cropBottom;
  // Estimated display swatches, not a measured Bigme factory profile.
  final List<List<int>> palette;
  static const estimatedPalette = [
    [24, 24, 24],
    [238, 235, 219],
    [175, 43, 42],
    [226, 192, 49],
    [44, 80, 145],
    [63, 107, 70],
  ];
  // Camera-derived DKE 13.3-inch reference, not a measured Bigme profile.
  // paperlesspaper.de, 2026-11-10; order matches the six native ink codes.
  static const referencePalette = [
    [33, 42, 57],
    [192, 192, 197],
    [163, 33, 44],
    [207, 191, 33],
    [7, 87, 173],
    [78, 107, 88],
  ];
  const RenderSettings({
    this.width = 1600,
    this.height = 1200,
    this.exposure = 0,
    this.contrast = 1,
    this.saturation = 1,
    this.gamma = 1,
    this.warmth = 0,
    this.sharpness = 0,
    this.crop = false,
    this.dither = true,
    this.quantize = true,
    this.ditherMethod = 'floydSteinberg',
    this.colorProfile = 'standard',
    this.rotation = 0,
    this.cropLeft = 0,
    this.cropTop = 0,
    this.cropRight = 1,
    this.cropBottom = 1,
    this.palette = referencePalette,
  });
  RenderSettings copyWith({
    int? width,
    int? height,
    double? exposure,
    double? contrast,
    double? saturation,
    double? gamma,
    double? warmth,
    double? sharpness,
    bool? crop,
    bool? dither,
    bool? quantize,
    String? ditherMethod,
    String? colorProfile,
    int? rotation,
    double? cropLeft,
    double? cropTop,
    double? cropRight,
    double? cropBottom,
    List<List<int>>? palette,
  }) => RenderSettings(
    width: width ?? this.width,
    height: height ?? this.height,
    exposure: exposure ?? this.exposure,
    contrast: contrast ?? this.contrast,
    saturation: saturation ?? this.saturation,
    gamma: gamma ?? this.gamma,
    warmth: warmth ?? this.warmth,
    sharpness: sharpness ?? this.sharpness,
    crop: crop ?? this.crop,
    dither: dither ?? this.dither,
    quantize: quantize ?? this.quantize,
    ditherMethod: ditherMethod ?? this.ditherMethod,
    colorProfile: colorProfile ?? this.colorProfile,
    rotation: rotation ?? this.rotation,
    cropLeft: cropLeft ?? this.cropLeft,
    cropTop: cropTop ?? this.cropTop,
    cropRight: cropRight ?? this.cropRight,
    cropBottom: cropBottom ?? this.cropBottom,
    palette: palette ?? this.palette,
  );
  void validate() {
    if (!['standard', 'balanced', 'legacy'].contains(colorProfile) ||
        !DitherOption.values.any((option) => option.id == ditherMethod) ||
        rotation < 0 ||
        rotation > 3 ||
        [
          cropLeft,
          cropTop,
          cropRight,
          cropBottom,
        ].any((v) => !v.isFinite || v < 0 || v > 1) ||
        cropRight - cropLeft < .01 ||
        cropBottom - cropTop < .01) {
      throw ArgumentError('Invalid rotation, crop or dither method.');
    }
    if (width < 16 ||
        height < 16 ||
        width > 4096 ||
        height > 4096 ||
        width * height > 9000000) {
      throw ArgumentError(
        'Output dimensions must be 16–4096 pixels and at most 9 megapixels.',
      );
    }
    if (palette.length != 6 ||
        palette.any((p) => p.length != 3 || p.any((c) => c < 0 || c > 255))) {
      throw ArgumentError('Use six RGB swatches with channels from 0 to 255.');
    }
    if (!sharpness.isFinite ||
        sharpness < 0 ||
        sharpness > 2 ||
        !exposure.isFinite ||
        exposure < -2 ||
        exposure > 2 ||
        !contrast.isFinite ||
        contrast < .5 ||
        contrast > 1.8 ||
        !saturation.isFinite ||
        saturation < 0 ||
        saturation > 2 ||
        !gamma.isFinite ||
        gamma < .5 ||
        gamma > 2 ||
        !warmth.isFinite ||
        warmth.abs() > 40) {
      throw ArgumentError('Invalid color settings.');
    }
  }

  Map<String, dynamic> toJson() => {
    'width': width,
    'height': height,
    'exposure': exposure,
    'contrast': contrast,
    'saturation': saturation,
    'gamma': gamma,
    'warmth': warmth,
    'sharpness': sharpness,
    'crop': crop,
    'dither': dither,
    'quantize': quantize,
    'ditherMethod': ditherMethod,
    'colorProfile': colorProfile,
    'rotation': rotation,
    'cropLeft': cropLeft,
    'cropTop': cropTop,
    'cropRight': cropRight,
    'cropBottom': cropBottom,
    'palette': palette,
  };
  factory RenderSettings.fromJson(Map<String, dynamic> j) {
    final previousRendering =
        j['colorProfile'] == null || j['colorProfile'] == 'legacy';
    final s = RenderSettings(
      width: j['width'] as int,
      height: j['height'] as int,
      exposure: (j['exposure'] as num).toDouble(),
      contrast: (j['contrast'] as num).toDouble(),
      saturation: (j['saturation'] as num).toDouble(),
      gamma: (j['gamma'] as num).toDouble(),
      warmth: (j['warmth'] as num).toDouble(),
      sharpness: (j['sharpness'] as num?)?.toDouble() ?? 0,
      crop: j['crop'] as bool,
      dither: j['dither'] as bool,
      quantize: j['quantize'] as bool,
      ditherMethod: j['ditherMethod'] as String? ?? 'floydSteinberg',
      // Retire the old rendering choice when reopening saved edits.
      colorProfile: previousRendering
          ? 'standard'
          : j['colorProfile'] as String,
      rotation: j['rotation'] as int? ?? 0,
      cropLeft: (j['cropLeft'] as num?)?.toDouble() ?? 0,
      cropTop: (j['cropTop'] as num?)?.toDouble() ?? 0,
      cropRight: (j['cropRight'] as num?)?.toDouble() ?? 1,
      cropBottom: (j['cropBottom'] as num?)?.toDouble() ?? 1,
      palette: previousRendering
          ? referencePalette
          : (j['palette'] as List)
                .map((p) => List<int>.from(p as List))
                .toList(),
    );
    s.validate();
    return s;
  }
}
