# F13 local protocol

Studio implements the F13 HTTP protocol directly in its Node.js helper. The
browser connects only to the loopback helper; the helper connects to the frame
on port 80. Protocol encryption and decoding are built in.

## Identification and encryption

`GET /getDeviceInfo` returns plain JSON or base64-encoded AES-256-CBC data
with PKCS#7 padding. The fixed wire parameters are implemented in
`tool/frame_cipher.mjs`; they are independent of frame identity and accounts.
The decoded identity must contain an F13-prefixed `deviceSn` and a string
`fwVersion`. Only a sanitized device record is returned to the browser.

The same encoding handles encrypted configuration reads and slideshow setting
writes. The implementation uses Node's crypto library and requires no external
protocol files, environment variables, Android installation or cloud account.
Synthetic known-response fixtures verify decoding and exact encoding, and
discovery tests cover encrypted identification with the default client.

## Wi-Fi upload sequence

1. Prepare an edited JPEG and matching thumbnail with a unique copy identity.
2. Upload the JPEG into `photos/<category>/original`.
3. Upload the thumbnail into `photos/<category>/thumb`.
4. Upload the packed display payload into `photos/<category>/bin`.
5. Verify the saved bytes, then request display when the user chose Show now.

An empty category resolves to `uncategorized`. JPEG names end in `.jpg`;
panel payload names end in `_f13`. A literal `.bin` extension is not appended.
The panel payload is binary, regardless of its filename extension.

## Per-file HTTP exchange

| Stage | Wire behavior |
|---|---|
| Prepare | `PUT /preCheckUpload` with `dir`, `md5` and `refreshNow` headers |
| Existing file | Successful response containing `file exist` |
| Refused file | HTTP 400 / `stop send` |
| New file | Wait 100 ms before sending the payload |
| Transfer | `PUT /upload` with a raw body and exact `Content-Length` |
| Headers | `md5`, `checkSum`, `refreshNow`, `isDefaultFile`, `Connection: close`, optional `dir` |
| Checksum | Sum of unsigned byte values modulo 256, formatted as a decimal string |
| Body writes | Sequential 6,144-byte blocks; no multipart envelope or chunked transfer encoding |
| Content type | No upload content type |
| Timeouts | 15 seconds to connect, 60 seconds sending inactivity, 30 seconds response inactivity |

Directory encoding preserves ASCII letters/digits and `-_.~/` and percent-encodes
other UTF-8 bytes. Application write sizes do not guarantee TCP packet boundaries.

## Display format

F13 packing uses 1200×1600 portrait scan order. Landscape is rotated
counterclockwise. Two ink codes occupy each byte, high nibble first, with even
300-byte blocks followed by odd blocks. Codes are black 0, white 1, yellow 2,
red 3, blue 5 and green 6. The complete payload is 960,000 bytes.

JPEG companions preserve the adjusted continuous-tone image; the panel payload
is independently quantized. No native image-conversion library is used.
Color appearance remains an estimate pending physical calibration.

## Storage verification and limits

Firmware 2.2.8 can omit newly uploaded files from directory listings even when
exact reads return the complete files. Studio verifies all uploaded bytes,
checks that a nonexistent control path is rejected, and remembers verified
frame-specific copies. Their data is checked again on refresh.

Storage read-back and physical display verification are separate checks.
Configuration read-back verifies saved settings, not physical refresh timing or
color fidelity. Studio does not change ownership, networking or firmware.


Folder creation uses the protocol NUL-marker upload in bin, original and thumb directories; rename uses moveFile and deletion uses deleteFile. The known directory-list cache is invalidated before root read-back. Root and Uncategorized are protected. Rename verifies file data and updates playlists. Destructive folder removal requires a confirmed current-content snapshot.

Photo deletion sends one literal UTF-8 path per `DELETE /deleteFile` request.
It does not use the newline-separated playlist format. For physical storage,
Studio invalidates each affected `bin/filelist.bat` cache, refreshes the folder,
and checks the exact selected files with `GET /getFile`. HTTP success alone does
not count as removal. A failed batch stops without retrying writes, reports how
many removals were verified, and refreshes the gallery and selection. Only the
selected display files and their listing caches are deleted by this operation.
