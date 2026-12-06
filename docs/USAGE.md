# Personal setup and use

## Requirements and first build

Follow the exact commands in [README.md](../README.md#build-and-start). A Git source checkout needs both the image-worker compilation and the Flutter web build before the helper can run. Node.js alone is sufficient only after those outputs have been generated. Generated bundles and caches are deliberately not committed.

## Connect your own frame

Wake the frame, use the same local network and choose Find my frame. If discovery fails, read the current IP from the frame's network settings and enter it manually. Sleeping frames and isolated guest Wi-Fi networks may be unreachable. Some large networks are scanned only in bounded nearby subnets. No personal address is prefilled. Normal device pairing must already be valid; this app does not bypass ownership checks or change firmware/network settings.

## Photos and presets

Import a photo into the browser library. Adjust composition under Adjust, choose rendering and dithering under Color & detail, then optionally save a named preset. Presets retain color profile, dither method and all color/detail sliders, and can be applied to another image without changing its crop, rotation or output size. The inline Saved/Applied status confirms the action. Presets are snapshots: changing controls after applying one does not automatically overwrite the saved snapshot; save a new named preset if needed.

Save copy keeps an edited full-color image locally. Send to frame makes a new prepared copy on the frame; Show on frame now additionally requests display. Check the physical display after a transfer. Retry display does not resend a successfully stored copy. Frame library can browse, organize, delete and configure playback; confirm the selected paths before changing device files.

## Updating

Version 0.3.1 fixes deletion verification and stale gallery entries. Photo
deletion removes the selected display files; it leaves their original and
thumbnail companions on the frame. Removing an entire folder deletes all of
its contents. After a partial failure, the gallery refreshes and the error
reports how many removals were verified. Review the remaining selection before
trying another deletion.

Pull the sanitized GitHub branch, run flutter pub get, recompile the worker and rebuild web. Stop the previous helper, restart it, then hard-refresh the browser. Keeping the same browser profile and origin preserves its IndexedDB library. Do not clear site data during an update. Keep personal photos and runtime state outside the repository.

## Troubleshooting

- Windows dependency setup reports symlink support missing: enable Windows Developer Mode as requested by Flutter, then rerun flutter pub get. This checkout also retains desktop target scaffolding, which triggers the requirement.
- Web build missing: run both build commands from README.
- Old controls or missing options: hard-refresh after rebuilding; restart an outdated helper.
- Port already in use: stop the old helper. BIGME_PORT can select a different local port, but browser data belongs to each origin separately.
- Frame not found: wake it, verify current address and network, then retry. Discovery cannot prove that a sleeping frame is absent.
- Preset seems unchanged: click its preset button and check the Applied status, Color rendering and Dither method. Existing snapshots are not automatically updated by later edits.
- Color looks different on the frame: panel estimates are provisional; compare a settled image in consistent lighting. Lab and alternative kernels are comparison options, not guarantees of calibrated output.

## Development checks

Run flutter analyze, flutter test and node --test tool/*.test.mjs. Tests use synthetic frames and generated images and do not write to a real device. Native platform builds need their own SDKs and further device validation. See [WEB_TESTING.md](../WEB_TESTING.md) for manual checks.


## Manage folders on the frame

Choose Manage folders in the frame storage card. Create initializes the three photo asset directories. Rename checks stored file data and rewrites saved playlist references; an active affected slideshow is paused while verification runs, then resumed only after success. Remove requires typing the exact folder name and permanently deletes the folder and all its contents, including originals and thumbnails. Affected playlist entries are removed and playback remains paused. Back up important device photos first. Photos and Uncategorized are protected; category names are a single level and collisions are refused. Large renames are limited to 100 MB of verified data; use smaller photo moves if that limit is reached. HTTP success alone does not count as verification.

SD card / Photos in the tree is selectable and returns to the same top-level gallery as the Photos breadcrumb. Firmware support for folder mutations requires physical validation on each frame; automated checks use a synthetic device. A partial failure is reported without automatic retries.
