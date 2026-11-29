# Mobile Media Core Acceptance — v0.1.166

## Changes and scope
- One account-bound engine and journal, one existing resumable protocol, no additional background scheduler.
- A cancel request is stored in the journal. Active transfers stop sending blocks; for a known pending server asset, read status and call the existing discard route. When reserve acknowledgement was lost, reconcile with the original requestId before discard. Never finalize a cancelled job or delete ready media. Offline/server failure shows pending cleanup until confirmed. Logout/manual pause and Wi-Fi policy remain respected.
- Duplicate matching is trip-scoped, all stages, exact SHA-256 plus byte count. The app uses existing paginated trip registry; locally recorded hashes only count for still-present ready assets with matching owner/id/size. The staged-byte check runs before a new reservation; within a queue pass verified completions are added to the index. Renamed files match by content; same file in another trip is allowed. The preflight is best-effort, and registry failures/unknown hashes cannot establish that a file is new. No downloading other media to compute hashes.

## Backend contract follow-up (not included in this Mobile release)
The current Mobile fixture and GalleryAsset tests document the registry without a checksum. Verify the live API and backend source. For complete cross-device matching, every ready asset returned from `GET /api/v1/media/trips/{tripId}/assets` should expose `sha256` (64-character hexadecimal digest of verified original bytes), for Desktop and Mobile and all supported storage providers. Never return an unverified client claim as a verified digest. Older rows may require a controlled backend checksum migration/backfill if not already available. Authorization/pagination must remain unchanged. Server-side atomic deduplication would be needed for simultaneous cross-device uploads; the Mobile preflight alone cannot guarantee it. No migration is supplied because the backend source was not part of the input.

## Physical and CI acceptance
1. Run Flutter analyze, full Flutter tests, Android unit/instrumentation tests and release workflow. Confirm tag and manifest version 0.1.166+167.
2. Upload three files with a large video. Cancel only active video; other files continue. Inspect server discard confirmation, quota and original phone file.
3. Cancel all while second file is transferring; first completed media remains, pending files are not reserved. Confirm background notification stops when queue is resolved.
4. Disconnect network while cancelling a reserved upload. Reboot/reopen, reconnect and verify cleanup only (no new chunks or finalize). Verify cancel during finalization preserves a ready original. Confirm account separation and explicit pause.
5. Upload image, select it again under new name for same trip; ready registry record/local fingerprint must be matched. Same-size different bytes must not be skipped. Same content in another trip can be uploaded. Delete/unshare prior asset and verify local history alone cannot block a new upload.
6. Verify ready Desktop asset duplicate using actual backend checksum field when supported; where absent, app must report uncertainty. Verify offline queue and registry failure don't falsely mark duplicates.
7. Check compact layout on narrow light/dark displays, thumbnails, video preview, optional stage, Wi-Fi switch, count/size, all-duplicates disabled action, cancel confirm, scroll and background continuation. No unrelated screen redesign.
