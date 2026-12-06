# Release validation

Version 0.3.1 of the sanitized source passed Flutter static analysis, all 58 Flutter tests and all 56 Node protocol/helper tests, image-worker compilation and the browser release build. Tests use synthetic image data, simulated device identities and generic private-network fixtures.

Folder tests cover three-directory initialization, protected names, collisions, stale contents, rename byte verification, playlist/catalog maintenance, paused playback on failed verification, deletion confirmation and Photos-root navigation on phone and desktop layouts. No real frame folder mutation was performed during release preparation. Firmware support and physical playback behavior require testing on the user's own frame.

Photo deletion tests cover one path per request, stale cache invalidation,
already-missing files, exact-file checks, unchanged files despite HTTP success,
partial failures without retries, remembered-copy cleanup and selection refresh.
No real frame photos were deleted during release validation.

The public tree excludes personal media and QR files, runtime catalogs, diagnostic pages, owner-specific hardware notes, workstation paths, private author email and development Git history. PNG metadata was removed from default icons. Loopback addresses, generic test networks and the documented protocol fallback are implementation constants, not owner network information.

On the validation host, dependency resolution succeeded but desktop plugin-link creation required Windows symlink support. Browser checks used the resolved dependencies with --no-pub; the setup documentation calls out the Windows Developer Mode requirement. No machine security settings were changed.
