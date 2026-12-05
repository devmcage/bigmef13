# Privacy and local data

This release contains application source, synthetic test fixtures, default app icons and a licensed font. It contains no personal photographs, device QR images, user libraries, owner identities, personal network configuration, diagnostic captures or private Git history.

## Where your data lives

- Browser: imported originals, edited copies, recipes, presets and local playlists are stored in IndexedDB for the browser profile and app origin. The usual origin is [the local app](http://127.0.0.1:8787/). Different profiles, hosts or ports have separate storage.
- Helper: the ignored .runtime directory holds the verified-copy catalog and upload diagnostics. It may contain frame identifiers, hashes or paths at runtime. Never publish or share this directory without review.
- Frame: explicit transfer actions store files and playback settings on the device. Discovery and connection use read-only requests; file deletion and playback changes require user actions.
- Native development targets: the library is kept in app-private support storage rather than browser IndexedDB.

No cloud account, analytics or photo-upload service is part of this app. The helper is loopback-only; do not expose it through port forwarding, a public proxy or a tunnel. Discovery probes directly attached private networks and a protocol-defined direct-transfer fallback. Generic private addresses in tests are synthetic fixtures, not a contributor's network. Loopback addresses and protocol validation ranges are functional constants.

Clearing site data can remove browser photos and presets. Save important originals outside the app, export desired edited images and retain device backups. The app does not currently provide a complete one-click library backup/import feature. Do not copy a live browser profile as a substitute for a tested backup.

## Public release process

The GitHub repository starts with sanitized release history and a public-handle/noreply commit identity. Owner-specific historical notes and diagnostic pages are not included. Do not push the development/NAS history to this repository. For future releases, copy only reviewed source changes into the sanitized release checkout, rerun the privacy audit and tests, then commit there. Ignore rules are a convenience, not a substitute for review: previously tracked files remain tracked even after an ignore rule is added.
