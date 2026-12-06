# Bigme Studio

Version 0.3.1 fixes frame photo deletion and stale folder listings. See
[CHANGELOG.md](CHANGELOG.md) for the changes and update instructions below.

Prepare a photo and send it directly to your Bigme F13.

## Personal use only

This project is source-available for individual, personal, non-commercial use only. Commercial use in any form is prohibited. See [LICENSE](LICENSE). Third-party software retains its own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Build and start

On Windows, Flutter projects with desktop plugins require symbolic-link support for dependency setup. Enable Windows Developer Mode if Flutter reports a symlink error; the browser helper itself does not need elevated privileges.

The source checkout does not contain a prebuilt browser bundle. Install the [Flutter stable SDK](https://docs.flutter.dev/get-started/install) (including Dart, compatible with the Dart constraint in pubspec.yaml), [Node.js 24 LTS](https://nodejs.org/) and Git. Then run:

```sh
git clone https://github.com/devmcage/bigmef13.git
cd bigmef13
flutter pub get
dart compile js -O2 tool/renderer_worker.dart -o web/renderer_worker.js
flutter build web --no-web-resources-cdn
node tool/serve.mjs --open-browser
```

On Windows, after building, you can instead double-click **Start-Bigme-Studio.bat**. Keep the helper running while using the app; Ctrl+C stops it. Open the local URL printed by the helper if the browser does not open automatically. On macOS/Linux the same Node command starts the helper. Native platform targets are retained for development; the supported frame-connection workflow uses the browser and Node helper.

Wake your F13 and connect it to the same trusted local network as your computer. Choose **Find my frame**, or enter the current address displayed by your own frame. There is no preconfigured personal frame address or pairing identity. No Android companion package or Bigme cloud login is needed.

See [docs/USAGE.md](docs/USAGE.md) for setup, troubleshooting and backups.

Frame discovery, encrypted responses and playback controls are built into the local helper. No extra protocol files or setup are required.

After an update, close the previous helper window, start the batch file again and refresh your browser.

## Photo to frame

**Import photo** adds an original to this browser’s Photos library; it sends nothing to the frame. Open a photo and use **Send & show on frame**, or switch off **Show on frame now** to store it without changing the display.

**Adjust** and **Color & detail** are optional tools, available in any order. Crop, rotate and choose fit/fill under Adjust. For color optimization, start with **Natural / portraits**, then tune color, sharpness or dithering. **Standard** uses basic six-ink conversion without tonal enhancement. **Save copy** keeps an edited full-color copy in Photos without contacting the frame.

The preview has working **Photo** and **Panel estimate** controls, plus **Compare original**. The panel estimate shows approximate ink appearance, not a required step or proof of the physical result.

**Dither method** includes the original linear-light Floyd–Steinberg, Ordered and None choices, plus RGB/Lab Floyd comparisons, Atkinson, Jarvis–Judice–Ninke, Stucki, Burkes and three Sierra variants. The selected method is stored in presets. Sources and implementation limits are documented in [COLOR_RENDERING.md](COLOR_RENDERING.md#additional-dither-methods-from-the-spectra-6-discussion).

In **Color & detail**, the **Presets** card includes the built-in choices and **Save preset**. Give your current settings a name to reuse them on other photos. Your presets persist in this browser profile (or native app library) after restarting. Applying one changes color, detail and dithering while preserving that photo’s crop, rotation and output size. Use the preset’s × button to delete it.

A successful upload creates a unique prepared copy in Uncategorized and a local `_postprocessed` PNG backup. Device files follow the manufacturer's `<32-hex>_f13` binary naming, with matching JPEG gallery companions; the companion's metadata marks it as processed. The original is never overwritten. If upload succeeds but display refresh fails, **Retry display** requests the refresh without uploading again. Local backups retain their source and editing recipe so they can be reopened from the original.

## Frame library

Browse the F13's folders and thumbnails, open existing photos, or select photos for static/slideshow playback. **Find my frame** verifies F13 identities on nearby private networks; the frame must be awake and reachable. Multiple matches require a choice. **Pause slideshow** preserves timing/order and reads back the paused flag. Some firmware omits inactive interval/order fields; the UI reports them as unavailable rather than guessing saved preferences.

Image retrieval, uploads and display refresh use a recovered local protocol. A saved-file/configuration read-back verifies storage/settings; check the physical panel for the image and color appearance.

Some firmware 2.2.8 directory listings omit new files even after a successful
transfer. Studio also verifies the complete uploaded bundle byte for byte,
checks that a nonexistent path is rejected, and remembers verified copies for
that frame. These copies appear in the gallery after reconnecting or restarting
the helper. Refresh checks their actual data again, so manually removed copies
do not remain as stale entries.

## Organizing frame photos

Select one or more photos in **Frame library**, then choose **Move to folder**. Choose an existing destination and confirm **Move photos**. The helper moves the panel image and its original/thumbnail companions, refuses filename collisions, checks the destination bytes and source removal, and updates saved slideshow references. Photos already in that destination stay there. If a transfer is interrupted, the status reports any verified moved paths; a slideshow paused for the operation is not automatically resumed after a failure.

Use **Slideshow playlist** in Frame mode to load the playlist saved on the F13. Drag to reorder, or use each photo's menu to move it up/down or remove it from the playlist. **Add photos** browses photos across frame folders; **Add gallery selection** adds the current selection. Removing a playlist entry does not delete its photo. Interval, shuffle and the play/pause setting are editable. A paused slideshow remains paused unless **Play slideshow after saving** is enabled. **Save playlist** writes and verifies the changes; Cancel makes no changes. If another app changed the saved playlist while the dialog was open, reopen it before saving.

After updating these actions, restart **Start-Bigme-Studio.bat** so the helper loads the new move/playlist endpoints, then refresh the page.

## Storage and color

In the browser, originals and local backups stay in IndexedDB for the same browser profile and local address/port. Clearing site data can remove them. Native targets use app-private storage. Sources are limited to 40 MB / 40 megapixels; the first animated/multipage frame is used.

Processing applies EXIF orientation, composition, sharpening and tone correction. New conversions diffuse signed color error in linear light and compress colors to the six-ink gamut while preserving hue/luminance. The optional reference profile uses paperlesspaper’s camera-derived 13.3-inch Spectra 6 solid colors, normalized to local black/white. Saved recipes using the retired renderer reopen with Standard while keeping their photo adjustments. See [COLOR_RENDERING.md](COLOR_RENDERING.md) for sources and limits.

The prepared PNG is packed directly into the standard F13 format without a second dither pass. Gallery JPEGs and thumbnails are made from the adjusted continuous-tone image. Use sRGB sources; ICC color management is not supplied.

See [FRAME_PROTOCOL.md](FRAME_PROTOCOL.md) for the wire format and limits, [COLOR_RENDERING.md](COLOR_RENDERING.md) for research references, [WEB_TESTING.md](WEB_TESTING.md) for manual checks, and [PRIVACY.md](PRIVACY.md) for the data model.

## Development

```powershell
flutter pub get
dart compile js -O2 tool/renderer_worker.dart -o web/renderer_worker.js
flutter build web --no-web-resources-cdn
node --test tool/*.test.mjs
flutter test
flutter analyze
```

The shared Flutter source retains native targets. Native platform builds/file dialogs require their platform tools and device testing; frame connectivity currently uses the local Node helper.
