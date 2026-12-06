# Changes

## 0.3.1

- Send one frame photo path per deletion request.
- Invalidate affected folder-list caches and verify selected files directly.
- Skip another deletion for files already absent from a stale listing.
- Stop after a failed request without retrying writes, and report verified
  partial progress.
- Refresh gallery contents and selection after partial deletion failures.
- Remove numeric address examples from documentation. Connection fields remain
  blank; generic network constants and synthetic test addresses are retained.

To update, rebuild the image worker and web app, restart the local helper and
hard-refresh the browser. Keep the same browser profile and local URL to retain
the browser library and saved presets. See [README.md](README.md) for commands.

## 0.3.0

Initial sanitized public source release, including reusable color presets,
alternative dither methods, frame folder management and slideshow controls.

The personal-use-only license applies to both versions. Commercial use is
prohibited; separately licensed dependencies retain their own terms.
