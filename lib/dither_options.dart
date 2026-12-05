// Research and coefficients: COLOR_RENDERING.md. These methods always emit
// the same six ink tokens; matching/error spaces do not add device colors.
enum DitherSpace { linearRgb, rgb, lab }

class DitherOption {
  final String id, label, description;
  final String? kernel;
  final DitherSpace errorSpace;
  final bool labMatching;
  const DitherOption(
    this.id,
    this.label,
    this.description, {
    this.kernel = 'floydSteinberg',
    this.errorSpace = DitherSpace.linearRgb,
    this.labMatching = false,
  });

  static const values = [
    DitherOption(
      'floydSteinberg',
      'Floyd–Steinberg · linear light',
      'The standard conversion: signed error diffusion in linear light.',
    ),
    DitherOption(
      'floydRgb',
      'Floyd–Steinberg · RGB',
      'RGB color matching and RGB error diffusion. A comparison option from the Spectra 6 research.',
      errorSpace: DitherSpace.rgb,
    ),
    DitherOption(
      'floydLabRgb',
      'Floyd–Steinberg · Lab / RGB error',
      'Experimental perceptual Lab matching with RGB error diffusion. Compare with Lab error on your frame.',
      errorSpace: DitherSpace.rgb,
      labMatching: true,
    ),
    DitherOption(
      'floydLab',
      'Floyd–Steinberg · Lab / Lab error',
      'Experimental Lab matching and error diffusion. Cyan, magenta and light colors may shift.',
      errorSpace: DitherSpace.lab,
      labMatching: true,
    ),
    DitherOption(
      'atkinson',
      'Atkinson · higher contrast',
      'Diffuses three quarters of the error for a more contrasty texture.',
      kernel: 'atkinson',
    ),
    DitherOption(
      'jarvis',
      'Jarvis–Judice–Ninke · wide diffusion',
      'Spreads error across twelve neighbors and two following rows.',
      kernel: 'jarvis',
    ),
    DitherOption(
      'stucki',
      'Stucki · wide diffusion',
      'A twelve-neighbor alternative with different weights from Jarvis.',
      kernel: 'stucki',
    ),
    DitherOption(
      'burkes',
      'Burkes · compact diffusion',
      'A seven-neighbor pattern using only the next row.',
      kernel: 'burkes',
    ),
    DitherOption(
      'sierra3',
      'Sierra · three rows',
      'A ten-neighbor pattern spanning the current and two following rows.',
      kernel: 'sierra3',
    ),
    DitherOption(
      'sierra2',
      'Sierra · two rows',
      'A reduced seven-neighbor Sierra pattern.',
      kernel: 'sierra2',
    ),
    DitherOption(
      'sierraLite',
      'Sierra Lite · light texture',
      'A compact three-neighbor Sierra pattern.',
      kernel: 'sierraLite',
    ),
    DitherOption(
      'ordered',
      'Ordered · regular texture',
      'A repeating Bayer pattern representing two-ink mixtures.',
      kernel: null,
    ),
    DitherOption(
      'none',
      'None · artwork / text',
      'Selects individual inks without adding a dither pattern.',
      kernel: null,
    ),
  ];

  static DitherOption fromId(String id) => values.firstWhere(
    (option) => option.id == id,
    orElse: () => throw ArgumentError('Unknown dither method: $id'),
  );
}

// (forward x offset, following row offset, fraction of quantization error).
// x is mirrored on alternate rows. All kernels conserve interior error except
// Atkinson, whose intentional 6/8 total creates its characteristic contrast.
// Canonical JJN uses 5/48 at the center of the second following row.
const diffusionKernels = <String, List<(int, int, double)>>{
  'floydSteinberg': [
    (1, 0, 7 / 16),
    (-1, 1, 3 / 16),
    (0, 1, 5 / 16),
    (1, 1, 1 / 16),
  ],
  'atkinson': [
    (1, 0, 1 / 8),
    (2, 0, 1 / 8),
    (-1, 1, 1 / 8),
    (0, 1, 1 / 8),
    (1, 1, 1 / 8),
    (0, 2, 1 / 8),
  ],
  'jarvis': [
    (1, 0, 7 / 48),
    (2, 0, 5 / 48),
    (-2, 1, 3 / 48),
    (-1, 1, 5 / 48),
    (0, 1, 7 / 48),
    (1, 1, 5 / 48),
    (2, 1, 3 / 48),
    (-2, 2, 1 / 48),
    (-1, 2, 3 / 48),
    (0, 2, 5 / 48),
    (1, 2, 3 / 48),
    (2, 2, 1 / 48),
  ],
  'stucki': [
    (1, 0, 8 / 42),
    (2, 0, 4 / 42),
    (-2, 1, 2 / 42),
    (-1, 1, 4 / 42),
    (0, 1, 8 / 42),
    (1, 1, 4 / 42),
    (2, 1, 2 / 42),
    (-2, 2, 1 / 42),
    (-1, 2, 2 / 42),
    (0, 2, 4 / 42),
    (1, 2, 2 / 42),
    (2, 2, 1 / 42),
  ],
  'burkes': [
    (1, 0, 8 / 32),
    (2, 0, 4 / 32),
    (-2, 1, 2 / 32),
    (-1, 1, 4 / 32),
    (0, 1, 8 / 32),
    (1, 1, 4 / 32),
    (2, 1, 2 / 32),
  ],
  'sierra3': [
    (1, 0, 5 / 32),
    (2, 0, 3 / 32),
    (-2, 1, 2 / 32),
    (-1, 1, 4 / 32),
    (0, 1, 5 / 32),
    (1, 1, 4 / 32),
    (2, 1, 2 / 32),
    (-1, 2, 2 / 32),
    (0, 2, 3 / 32),
    (1, 2, 2 / 32),
  ],
  'sierra2': [
    (1, 0, 4 / 16),
    (2, 0, 3 / 16),
    (-2, 1, 1 / 16),
    (-1, 1, 2 / 16),
    (0, 1, 3 / 16),
    (1, 1, 2 / 16),
    (2, 1, 1 / 16),
  ],
  'sierraLite': [(1, 0, 2 / 4), (-1, 1, 1 / 4), (0, 1, 1 / 4)],
};
