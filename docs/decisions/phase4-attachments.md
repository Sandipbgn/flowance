# Phase 4 — Bill / image attachments (expenses and incomes)

User request: "from the note we need an option to attach images (bills or other info); locally maybe SQLite or something better — just a suggestion". Transfers are excluded. Everything is offline-first (D1–D16 of `docs/OFFLINE_FIRST.md` still hold). Format: options / chosen / why / revisit when.

## A1. Local storage of the bytes
- A. SQLite BLOB column. One backup file, atomic with the row. But a 300–800 KB blob per row bloats the DB that every list query and every sync transaction touches; sqflite reads whole rows into memory (CursorWindow 2 MB limit on Android: a single >2 MB row fails to read); VACUUM/migrations get slow; the DB is copied on every schema migration.
- B. **Chosen: files on disk + a metadata table.** Files live in `<application support dir>/attachments/<uuid>.jpg|png` (`getApplicationSupportDirectory()`): app-private, invisible to other apps and to the gallery, never in shared storage. Android: `android:allowBackup="false"` already keeps them out of backups. iOS: Application Support is part of the encrypted device backup (a Dart-only way to set the exclude-from-backup flag does not exist without a plugin; accepted, the DB lives in the same place). Table `attachments` holds id, owner, file name, mime, size, sha256, upload state, downloaded flag.
- C. A third-party blob store (isar, hive). New dependency and a second source of truth for no gain.
- Why B: lists stay fast, images stream to `Image.file` with `cacheWidth` decoding, deletion = `File.delete`. Cost: row and file can diverge (crash between the two) → handled by an orphan sweep (A7). The DB stores only the file **name** (not an absolute path) because iOS changes the app container path between updates; `localPath` in the brief is resolved at runtime as `<dir>/<name>`.
- Revisit when: attachments larger than a few MB or encryption at rest of the images themselves is required (then encrypt files with a key from `flutter_secure_storage`).

## A2. Server storage of the bytes
- A. Postgres `bytea`. Transactional with the row, backed up with the DB. But 5 MB × 5 per transaction inflates the DB and every `pg_dump`, TOAST bloat, memory pressure through the pool, and the compose DB container is read-only with a 512 MB limit.
- B. **Chosen: local disk volume under `UPLOAD_DIR`**, server-generated file name `<UPLOAD_DIR>/<userId>/<uuid>.bin`, metadata in Postgres. Simplest thing that works in the existing single-host `docker-compose.prod.yml`; backup = `tar` of one named volume next to `pg_dump`.
- C. S3-compatible object store. Right answer once there are several server instances or a CDN; needs credentials, SDK, a bucket and presigned-URL flow, none of which exist in this deployment.
- Deployment: env `UPLOAD_DIR` (default `./uploads` in dev/test; **required in production**, must be an absolute path and writable, validated at boot), compose gets named volume `flowance_uploads` mounted at `/data/uploads`, `UPLOAD_DIR=/data/uploads`. The server container's root fs is read-only, the volume is the only writable place; the Dockerfile creates `/data/uploads` owned by `node` so a fresh named volume inherits the owner.
- Revisit when: >1 server instance or >~50 GB (swap the `FileStore` functions in the service for S3; metadata is unchanged).

## A3. How binaries sync (push is JSON)
- A. Base64 inside `/sync/push`. 33% bigger, blows the 512 KB body limit, one big image stalls the whole batch.
- B. Multipart upload. Needs `multer` config, temp files; the client library work is larger.
- C. **Chosen: metadata is a normal sync entity `attachment` (so it gets rev, tombstones, pull on every device, cascade); the bytes use a separate authenticated endpoint** `POST /attachments/:id` with the raw bytes as body (`Content-Type: application/octet-stream`, `X-Content-SHA256` optional but checked when sent). Order on the client: push (metadata reaches the server) → upload pending blobs. The server refuses an upload whose metadata does not exist yet (`404`, client retries later) and answers `uploaded:true` in the metadata after storing the bytes (rev bump → other devices see `uploaded=true` on their next pull).
- Download: `GET /attachments/:id/file`, lazily when a viewer opens an image that is not on the device (placeholder + retry button), never in bulk during sync (keeps first sync fast and data-light).
- Upload queue = the `attachments` table itself (`uploadState pending|uploaded|failed`) so it survives app kill; no extra table. Retries use exponential backoff (1 min doubling to 1 h, in-memory per run, state in `sync_state`-style keys is not needed because the engine re-scans pending rows on every sync); a permanent 4xx (415/413/422/409) sets `failed` and shows a badge with Retry.
- Why: reuses everything that already works (auth, throttling, rev, tombstones, per-user access) and keeps big payloads out of the JSON path.

## A4. Server rules (security)
- Auth: JWT guard, per-user throttle (120/min, separate bucket), every query scoped by `userId`; another user's id is **404** (never 403).
- Never trust the client mime: magic bytes decide (JPEG `FF D8 FF`, PNG signature, WEBP `RIFF....WEBP`, HEIC/HEIF `ftyp` + known brand). Anything else → 415. The metadata `mime` the client declared must equal the detected one → else 422. Stored/served mime comes from the validation, not from a header.
- Size: metadata `size` ≤ 5 MB (DTO); the upload streams with a hard cap of the declared size (and 5 MB) → 413, and the byte count and sha256 must equal the metadata → else 422.
- Name: server-generated `uuid.bin` inside a per-user directory; the client's id/name never reaches the file system (id is a validated UUID and only a DB key). No path traversal possible.
- Cap: max 5 attachments per owner (checked when the metadata is created: `LIMIT_REACHED`), and the owner must exist and belong to the user (`UNKNOWN_OWNER`).
- Serve: `Content-Type` = validated mime, `X-Content-Type-Options: nosniff`, `Cache-Control: private, no-store`, `Content-Disposition: attachment`-style `inline; filename="attachment"`.
- Idempotent by id: a repeated upload of the same bytes → 200 with the same metadata and no second write; different bytes for an uploaded id → 409.
- Logs: the request logger never reads bodies/headers; file contents/hashes are never logged.
- Metadata `data` returned by sync excludes the internal storage name (`@Exclude`).

## A5. Metadata immutable, delete cascades
- Attachment metadata is immutable (like categories): an upsert of an existing id is `applied` with no change; changing a picture = delete + new attachment. This removes every edit/merge conflict case.
- Deleting an expense/income removes its attachments (rows + tombstones in the **same transaction**, via a TypeORM subscriber, so other devices learn it through pull) and the files are removed by the sweep (A7) and, for the explicit `DELETE`, immediately after commit. Account deletion cascades by FK; its files are removed by the sweep and the per-user directory is removed.
- Rejected: deleting files inside the transaction (a rollback would leave a row without a file); FK from `ownerId` to two tables (polymorphic, impossible).

## A6. Client limits and privacy
- Max 5 per transaction (UI + local repository + server). ≤ 5 MB each **after** compression; resize so the longest side ≤ 1600 px, JPEG quality 80.
- EXIF/GPS: A. rely only on `image_picker` re-encoding (`maxWidth/maxHeight 1600`, `imageQuality 80`): the plugin re-encodes through Bitmap/UIImage, which drops EXIF, but whether a given image is passed through untouched is a plugin implementation detail. B. decode + re-encode in Dart with the `image` package: slow on 12 MP photos, large dependency. C. **Chosen: A plus an explicit byte-level cleaner** (`sanitizeImage` in `lib/core/repositories/attachment_files.dart`, ~40 lines, unit-tested): JPEG keeps APP0 (JFIF), APP2 (ICC colour) and APP14 (Adobe) and drops APP1 (EXIF/XMP), APP3–13/15 and COM; PNG drops tEXt/zTXt/iTXt/eXIf/tIME. Anything that is not JPEG/PNG (GIF, HEIC passed through) is refused with "Only JPEG or PNG photos can be attached." Privacy must not depend on a plugin corner case; the cleaner is the guarantee, the picker resize is the size control.
- Permissions: Android uses the system photo picker (no permission; camera via the camera intent, `ACTION_IMAGE_CAPTURE`, which does not need the CAMERA permission unless the app itself declares it — we do not). iOS needs `NSCameraUsageDescription` and `NSPhotoLibraryUsageDescription` only. Camera is optional: a failure/absence (simulator, tablets, denied) is caught and shows "Camera isn't available — pick from gallery instead".

## A7. Cleanup (all paths)
- Row deleted (user removes thumbnail, owner transaction deleted, server tombstone pulled) → file deleted in the same repository call.
- Unsaved drafts (`AttachmentField` controller): files are copied to the attachments dir with `ownerId = 'draft'`; `discard()` removes them; `commit(ownerType, ownerId)` re-points the rows in one SQLite transaction and enqueues the sync op. A crash leaves draft rows → the sweep removes drafts older than 24 h.
- Orphan sweep (run at app start and after each sync): files in the directory with no row are deleted; rows whose owner transaction no longer exists are deleted; draft rows > 24 h are deleted. Server: hourly job deletes files with no row (grace 10 min) and empty user directories.
- Logout / account switch: `LocalWipe` already wipes the DB; it now also deletes the `attachments/` directory. (Outbox of the old user can never upload with the new token.)
- Server: tombstones for attachments follow the common 90-day purge.

## A8. `image_picker` version
- A. latest 1.2.x / platform packages 0.8.13+: need a newer Flutter/AGP than this project has (the earlier 7.x line already broke Gradle).
- B. **Chosen: `image_picker: 1.1.2`, pinned exactly** (last release whose Dart/Flutter constraints and Android plugin build on Flutter 3.24). Proof: `fvm flutter pub get` then `fvm flutter build apk --debug --dart-define=API_BASE_URL=http://192.168.100.47:3201` → `✓ Built build/app/outputs/flutter-apk/app-debug.apk` (run twice, after the last code change too). `crypto: ^3.0.3` is added as a direct dependency (it was already transitive) for sha256.
- Android needs no permission entry (system photo picker; the camera goes through the capture intent). iOS got the two usage-description strings only.
- Revisit when: Flutter is upgraded; then bump the pin and re-run the same build.

## A9b. Where things are (mobile)
- Sync entity `attachment` (`specAttachment`); local table `attachments` (DB v7; `localPath` holds the file NAME relative to the attachments dir; '' = not on this phone). The engine never overwrites an existing local attachment row on pull (`_put`), so local file/upload state survives; it keeps never-uploaded rows on `resetRequired`.
- Engine order per run: push → pull → sweep orphans → upload pending photos whose metadata is already pushed (no queued outbox op). Network/5xx/429/401 on upload rethrows into the existing backoff; 404/409/413/415/422 parks the photo as `failed` (badge + Retry). The queue is the table, so it survives an app kill.
- Download is lazy: `LocalAttachmentRepository.open(att, engine.blobs)` (viewer page), verifies size + sha256, keeps the file.
- Extra shared-file edits (all additive): `secure_http.dart` (`bodyBytes`), `transport.dart` (`ApiSyncTransport` also implements `AttachmentTransport`), `local_wipe.dart` (deletes the attachments dir), `sync_screen.dart` (pending-photo line + "photo" op title), `Info.plist`, `pubspec.yaml`.

## A9. Wire contract
Sync entity `attachment` (full snapshot, immutable): `{ownerType:'expense'|'income', ownerId:uuid, mime:'image/jpeg'|'image/png'|'image/webp'|'image/heic', size:int 1..5242880, sha256:hex64}`. Pull `data` adds `id, userId, rev, uploaded:boolean, createdAt`. Error codes added to push: `UNKNOWN_OWNER`, `LIMIT_REACHED`.
REST: `POST /attachments/:id` (raw body; 201 first time, 200 duplicate), `GET /attachments/:id/file`, `DELETE /attachments/:id` (204).

## A10. Known limits / not verified on a device
- Camera and gallery were never exercised on a real device or simulator (no device available): the picker call is a thin wrapper, everything after it is tested with injected bytes.
- Android "activity destroyed while the camera is open" (`retrieveLostData`) is not handled; the photo is simply not added.
- One image per picker tap (no multi-select).
- Local files are not encrypted beyond the OS sandbox/disk encryption (see A1 revisit).
- Server: files of a deleted account are removed by the hourly sweep, not instantly.

## A11. Integration for the lead (3 lines + wiring notes)
In the add/edit form state of expense and income (transfers have none):
```dart
final _att = AttachmentController();                                   // 1. field: dispose() -> _att.dispose()
AttachmentField(controller: _att)                                      // 2. in build(), e.g. under the note field
// edit mode, initState: _att.load('expense', widget.expense!.id);     //    ('income' for income)
// after the transaction is saved and you have its id:  await _att.commit('expense', id);   // 3. 'income' for income
// when the form is closed without saving (discard confirm / back): await _att.discard();
```
Notes: `commit` must run AFTER the expense/income row is created (its outbox create precedes the attachment's, so the server sees the owner first). `_att.dirty` is true when the user added/removed photos: include it in the "unsaved changes" check. On the detail screen show `AttachmentStrip(ownerType: 'expense', ownerId: id)` (read-only, opens `AttachmentViewer`); to allow deleting there pass `onDelete` to `AttachmentViewer.open(..., onDelete: (a) => repo.commit(type, id, removeIds: [a.id]).then((_) => true))`.
