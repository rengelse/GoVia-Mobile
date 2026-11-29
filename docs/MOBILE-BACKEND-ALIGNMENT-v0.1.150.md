# v0.1.150+151 – Architecture & Backend Alignment

Base: uploaded v0.1.149+150 source; compared with backend source v0.86.650. This is a source release candidate for the existing GitHub Actions pipeline, not a built APK or production approval.

## Changes
- `trip.list` is not present in the backend repository manifest; use `trip.listForUser`, with server-side RLS authoritative. All 27 distinct literal mobile `api.domain` repository/method pairs now match the manifest. This verifies names, not live permissions or every argument/response shape.
- New `MediaBackendContract` checks the authenticated discovery response for protocol 1, mandatory trip/request identity, resumable transfer, SHA-256, server-selected chunk size, MIME types, fixed relative routes and no private server uploads. The exact backend response is included as a test fixture. Discovery is explicitly invoked by future media code, never on map startup. No upload UI, binary uploader, queue, provider authorization or write scopes are enabled.
- Profile cache is keyed by authenticated user ID; the old unscoped cache is not read or removed. Profile fetch/update and trip hydration ignore responses when the active user no longer matches the captured account. These guards are limited to the modified operations, not a comprehensive session-generation scheme.
- No theme, screen, navigation engine, Android/Kotlin, dependency, signing or backend files changed. GitHub workflow adds a tag/pubspec version consistency guard; existing Flutter, native, emulator, signing and release steps are retained.

## Verification performed
- `tool/verify_mobile.py`, `tool/release_preflight.py`, `tool/ci_contract_verifier.py`: pass. Logs under `docs/validation/v0.1.150/`.
- `tool/navigation_acceptance_gate.py`: static prerequisites and runtime source contract pass, then exits 2 because Flutter SDK is unavailable. No Flutter analyze/test, Gradle, emulator, APK or actual API test was performed here.
- Seven new Flutter contract tests are included but not executed. The real backend's capability description is generated into the fixture, not downloaded from production.
- Legacy offline trip snapshots, completion queue, notification storage and native recording persistence still need a dedicated account-isolation review before enabling mobile media uploads; do not interpret profile-cache hardening as full multi-account certification. Existing local offline trip data is deliberately not migrated or deleted in this release.
- Check backend v0.86.650 is deployed with required v0.86.649 SQL migration and verification. Validate login, real trip listing, handoff, active stage and existing navigation on a device, and verify capability discovery in authenticated integration tests. No new SQL or server deploy from this mobile package.

## GitHub Desktop publishing
1. Fetch/pull existing GoVia-Mobile main. Extract source files into the checked-out repository root, including `.github`; preserve `.git`, local untracked signing settings and repository-specific files. Do not commit credentials or build output.
2. Commit `GoVia Mobile v0.1.150 – Architecture & Backend Alignment` and push main. Let the existing branch CI finish successfully before tagging.
3. Check that tag v0.1.150 does not already exist. In GitHub Desktop History select the exact green commit, Create Tag `v0.1.150` and push the tag. The workflow verifies that tag matches pubspec version and runs the release gates.
4. Existing signing secrets must be available. GitHub Actions publishes `GoVia-Mobile-v0.1.150.apk` and `GoVia-Mobile-v0.1.150.apk.sha256` after success. No manual APK creation or release upload is required. Confirm generated release and actual phone installation before accepting it.
