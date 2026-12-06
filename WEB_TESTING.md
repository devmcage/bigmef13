# Browser workflow checks

## Start

Double-click **Start-Bigme-Studio.bat** in the project folder. Leave its window open. The browser opens at the local URL printed by the helper. After updating, close the old helper window before relaunching, then refresh the page.

## Normal photo workflow

1. On **Photos**, choose **Import photo** and select an image. It is kept in this browser and opens ready to send. There are no numbered steps to complete.
2. Optionally open **Adjust** to rotate/crop, choose orientation or change the fit.
3. Optionally open **Color & detail**, choose **Natural / portraits**, and tune color/sharpness/dithering. Switch **Photo** / **Panel estimate** and **Compare original** to inspect the result. The estimate is not a physical calibration of the Bigme.
4. Open **Send to frame** directly from any tool. If needed, expand the connection section, use **Find my frame** or enter the IP and **Connect**. Wake the F13 and use the same Wi-Fi.
5. Choose **Send & show on frame** to save a unique copy and display it. Alternatively, turn off **Show on frame now** and choose **Send to frame** to save only.
6. The success screen links to **Frame library**. Confirm that the photo appears on the actual device. A PNG backup is in Photos; the original is kept.
7. If the upload succeeds but refresh fails, use **Retry display**. It must not upload another copy.
8. Reopen an optimized backup and verify that it starts from the original plus the saved adjustments, where the original is still available.

**Save copy** keeps a full-color edited copy in Photos without sending it. The original stays unchanged. Check that reopening either an edited or F13 copy restores its original and recipe when available.

## Frame playback

In **Frame library**, navigate the SD-card folders and select one photo for **Single static image**, or several in selection order for **Slideshow**. Set interval/shuffle and choose **Apply frame mode**. **Pause slideshow** retains the current image and preserves available timing/order settings. The current mode badge must change after verified pause; a verification failure must show an unknown mode rather than a stale slideshow badge.

**Change photo every** offers Half hour, 12 hours, 1 day, 1 week and Custom.
Custom exposes the minute field (1-10080 minutes). Selecting a period only edits
the form; **Apply frame mode** sends it. Existing saved intervals map to the
matching preset, or Custom when they differ.

The helper verifies saved file paths and mode read-back. Physical refresh timing and panel appearance still need checking on the F13.

## Move and playlist dialogs

- Select photos in Frame library, choose Move to folder, and cancel: no move should be sent. Choose an existing destination and confirm: verify the photos and previews in that folder, their absence in the source, and updated slideshow references.
- Open Slideshow playlist with no gallery selection: the dialog must show the saved device order. Reorder, remove an entry, and add another photo from a different folder. Cancel and reopen: the saved order must be unchanged. Save and reopen: the changes must persist. Removing an entry must not delete its image file.
- On a paused frame, Save playlist must preserve pause unless Play slideshow after saving is enabled. Test phone and desktop layouts. A file collision must block a move without overwriting existing files.
- Restart the helper after updating these endpoints. Protocol fixtures cover collisions, omitted companion listings, partial moves and stale playlist edits without manipulating user images on the hardware.

## Storage

Use the same browser profile and the exact local URL printed by the helper. Originals and backups are in IndexedDB; clearing site data can remove them. Local image processing stays in the browser. Explicit Send actions transfer packed image data through the local helper to your frame.

## Rebuild

```powershell
dart compile js -O2 tool/renderer_worker.dart -o web/renderer_worker.js
flutter build web --no-web-resources-cdn
```


## Saved color presets and preview refresh

- At desktop widths, Color & detail has a wider side panel and a Presets card with all three built-in presets on one row. On narrow screens the controls wrap. Previous rendering is no longer offered; old recipes reopen with Standard and retain their adjustments.
- Adjust color/detail, choose Save preset, enter a unique name and save. Close the photo, open another and apply the saved preset. Reopen the app in the same browser profile: the preset must still be present. Crop, rotation and output size must stay with the destination photo. Check empty/duplicate names and use × to remove a saved preset.
- Change a color/detail setting while viewing Panel estimate. The previous preview remains visible until the replacement image decodes; the new render must paint without toggling Compare original or moving another control. Repeat changes quickly, then zoom and change settings again: the latest settings must win and zoom/pan must be retained.


## Research-based dither choices

- Open Color & detail → Dither method. Check the thirteen options on desktop and a narrow phone layout; long labels must not overflow. Select Lab / RGB error and Lab / Lab error, then Jarvis–Judice–Ninke or Sierra. Check that the selected description changes and the preview refreshes without Compare.
- Save a custom preset with a new method, reopen the app, and apply it to a different photo. The method must persist while crop, rotation and output dimensions remain specific to that photo.
- Existing presets using Floyd–Steinberg, Ordered or None must still open. Photo (full-color) preview and Save copy must remain continuous-tone regardless of selected dither method. Frame output must still pack to 960,000 bytes using only six supported codes.
- Research references and differences from the comparison tool are listed in COLOR_RENDERING.md. These software checks do not replace physical color comparison on the frame.


## Manage folders on the frame

Choose Manage folders in the frame storage card. Create initializes the three photo asset directories. Rename checks stored file data and rewrites saved playlist references; an active affected slideshow is paused while verification runs, then resumed only after success. Remove requires typing the exact folder name and permanently deletes the folder and all its contents, including originals and thumbnails. Affected playlist entries are removed and playback remains paused. Back up important device photos first. Photos and Uncategorized are protected; category names are a single level and collisions are refused. Large renames are limited to 100 MB of verified data; use smaller photo moves if that limit is reached. HTTP success alone does not count as verification.

SD card / Photos in the tree is selectable and returns to the same top-level gallery as the Photos breadcrumb. Firmware support for folder mutations requires physical validation on each frame; automated checks use a synthetic device. A partial failure is reported without automatic retries.

Photo deletion regression tests cover individual path requests, stale folder
caches, already-missing files, unchanged files despite HTTP success, omitted
listing entries, partial failures without retries, remembered-copy cleanup, and
selection refresh after a partial deletion. Read-only device checks confirmed
that a cached listing can contain files which exact reads reject. No deletion
was sent to a real frame during this diagnosis.
