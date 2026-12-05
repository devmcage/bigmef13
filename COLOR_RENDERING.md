# F13 color rendering

## Evidence and scope

Reviewed 4 December 2026:

- https://docs.paperlesspaper.de/panels/overview
- https://docs.paperlesspaper.de/panels/dke-13-3-inch
- https://docs.paperlesspaper.de/panels/dke-13-3-inch/2026-11-10/measurements.json
- https://docs.paperlesspaper.de/panels/dke-13-3-inch/display-control

The reference is the DKE DEPG1330RTE133F5HP, a 1600 × 1200 Spectra 6 panel. Its camera-derived measurements are provisional, depend on lighting and vary with panel position. They are not measurements of a particular Bigme F13, and the precise panel/drive equivalence has not been established here.

The six solid RGB estimates, ordered black/white/red/yellow/blue/green, are `(33,42,57)`, `(192,192,197)`, `(163,33,44)`, `(207,191,33)`, `(7,87,173)`, `(78,107,88)`. These also provide the new panel-estimate display swatches. They are distinct from the native ink codes `0,1,3,2,5,6`.

The documentation reports linear-RGB serpentine Floyd–Steinberg dithering and local paper-white/black normalization. Its results for 16 codes and the separate Spectra35 multi-pass recipes require additional device behavior not verified in the Bigme protocol. Studio continues to emit only the six proven codes. No waveform, refresh-clock or firmware changes are attempted.

## Implementation

- Standard conversion uses ideal native primary colors in linear light, with no automatic tone, saturation or sharpening boost. Conversion/resizing are necessary for the F13 even when optional editing tools are skipped.
- The optional reference profile converts the six measured swatches to linear light and normalizes each channel between paper black and white. It uses this relative appearance to select inks and calculate signed diffusion errors; display RGB swatches remain independent packing tokens.
- Colors outside the convex six-ink gamut lose chroma along a constant-luminance ray, preserving hue instead of clipping channels independently. This is a Studio implementation choice inspired by the documented measurements, not a claimed reproduction of the published renderer.
- Floyd–Steinberg carries signed error without clipping it before propagation. Ordered dithering selects the closest two-ink mixture and realizes its coverage with a 4 × 4 Bayer tile. None selects individual inks without diffusion.
- Natural / portraits starts with the reference profile and neutral tone controls, plus mild sharpening (0.2). It does not impose a warm tint or lift exposure. Lift shadows is a separate choice.
- The rendering choices are Standard and Reference panel. Saved recipes using the retired previous renderer, including recipes without a colorProfile field, reopen with Standard and the current palette while retaining their photo adjustments. Existing image files remain unchanged.
- Frame JPEG/thumbnail companions come from the adjusted full-color photo, not a downscaled dither. The six-ink PNG is packed without repeating edits or diffusion. Local edited copies retain the original and recipe.

## Validation and practical limits

Regression tests check neutral midtone/highlight area averages, reduced modeled skin-patch error versus the previous renderer, valid six-ink outputs, scan packing, recipe compatibility, original retention, direct sending with both optional tools skipped, store-only mode and full-color gallery companions. These are software/model checks, not a physical color-accuracy measurement. The reference does not model all measured spatial-mixture nonlinearities.

Reopen an original portrait, choose Color & detail → Natural / portraits, inspect Photo and Panel estimate, then send a new copy. Compare the settled frame in the same room lighting. Existing prepared files remain unchanged until a new copy is saved/sent. A physical comparison or custom calibration is still needed to establish the improvement on a particular F13.


## Additional dither methods from the Spectra 6 discussion

Reviewed 4 December 2026. The requested [r/eink discussion](https://www.reddit.com/r/eink/comments/1rbj22p/help_with_dithering_images_in_for_spectra_6/) compares nearest-color matching in RGB and CIELAB and accumulating error in RGB versus Lab. Its author reports different trade-offs for cyan, magenta and light colors, rather than one consistently best result. The linked [comparison tool](https://github.com/mattcarter11/eink-dithering-tester) and its [Floyd implementation](https://github.com/mattcarter11/eink-dithering-tester/blob/main/src/algorithms/floyd.js) provide the primary algorithm reference.

Studio now offers thirteen Dither method choices in Color & detail:

| Method | Matching / error space | Pattern |
|---|---|---|
| Floyd–Steinberg · linear light | Linear RGB / linear RGB | Existing four-neighbor default |
| Floyd–Steinberg · RGB | Encoded sRGB / encoded sRGB | RGB comparison variant |
| Floyd–Steinberg · Lab / RGB error | CIELAB / encoded sRGB | Perceptual matching, RGB residual |
| Floyd–Steinberg · Lab / Lab error | CIELAB / CIELAB | Perceptual matching and residual |
| Atkinson | Linear RGB / linear RGB | Six neighbors; deliberately diffuses only 6/8 of error |
| Jarvis–Judice–Ninke | Linear RGB / linear RGB | Twelve neighbors over three rows |
| Stucki | Linear RGB / linear RGB | Twelve neighbors with different weights |
| Burkes | Linear RGB / linear RGB | Seven neighbors over two rows |
| Sierra · three rows | Linear RGB / linear RGB | Ten neighbors over three rows |
| Sierra · two rows | Linear RGB / linear RGB | Seven neighbors over two rows |
| Sierra Lite | Linear RGB / linear RGB | Three-neighbor Sierra-2-4A |
| Ordered | Existing linear-light two-ink coverage | Repeating Bayer tile |
| None | Existing linear RGB nearest ink | No diffusion |

The wider kernels are described by paperlesspaper's [original article](https://paperlesspaper.de/en/blog/dither-eink-tool-open-source), linked in the discussion, and the [EPD Optimize project](https://github.com/paperlesspaper/epdoptimize#dithering-algorithms). Offsets and weights were checked against its [diffusion maps](https://github.com/paperlesspaper/epdoptimize/blob/main/src/dither/data/diffusion-maps.ts). Studio uses the canonical JJN coefficients, including the 5/48 center coefficient in the second following row, and mirrors horizontal offsets on alternate scanlines.

### Adaptation and output limits

These are independent Dart implementations of the mathematical methods, not a bundled JavaScript library or an exact reproduction of the comparison tool. They retain Studio's chosen Standard or Reference panel color model, gamut compression and manual tone controls. The RGB modes use the sRGB transfer curve; CIELAB uses the D65 white point and squared Euclidean Lab distance. Signed fractional errors stay in floating-point buffers, with a three-row ring and explicit edge bounds. Error is not stored in eight-bit image channels.

The comparison tool's [palette configuration](https://github.com/mattcarter11/eink-dithering-tester/blob/main/src/config.js) includes Wenting and a twelve-candidate Full palette. Studio does not import those candidate palettes or automatic contrast/saturation boosts: changing the dither method leaves the selected color model and sliders unchanged. Every method maps directly to the same six output ink tokens and the existing F13 codes. There are no additional physical colors, waveform changes or cloud services.

The discussion also links [ESP32 PhotoFrame](https://github.com/aitjcize/esp32-photoframe#image-quality), whose measured-palette work supports distinguishing the matching model from native ink codes. That project's firmware and hardware claims do not establish calibration for the Bigme F13.

All method choices are included in saved color presets and photo recipes. Lab alternatives can produce shifts in saturated or pale colors; Atkinson intentionally loses some error and can change contrast. Use the preview to compare, then assess a settled image on the physical frame. Software tests establish algorithm behavior and valid packing, not improved physical color accuracy.
