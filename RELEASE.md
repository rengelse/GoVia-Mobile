# GoVia Mobile v0.1.168+169 – Media Gallery & Upload History UX

- Shared gallery presentation: compact media-type chips, list/grid on both tabs, date-grouped list, server-provided counts, visible pagination and media-first detail view. Owner-scoped unshare and existing download actions reused.
- Transfer history filters terminal jobs while active and pending jobs remain visible; suppresses zero-count summary labels. Existing queue, cancellation, recovery, APIs, navigation and cloud integration unchanged.
- No new dependencies, backend or SQL changes. GitHub tag `v0.1.168`, Android versionCode 169. Flutter analyze, tests and device verification pending.

# GoVia Mobile v0.1.167+168 – Mobile Media Core CI Repair

- Fixes the reported curly_braces_in_flow_control_structures lint in media_upload_screen.dart. No functional changes or CI relaxation.
- v0.1.166 CI reported 230 passing Flutter tests and successful native JVM tests; Flutter analyze failed on one lint. Fresh CI and physical-device acceptance remain required.
- GitHub tag `v0.1.167`, Android versionCode 168. No backend, SQL or Desktop changes.

# GoVia Mobile v0.1.166+167 – Mobile Media Core Acceptance

- Cancel active or queued individual files, or all unfinished transfers, from Last opp / Overføringer. A persisted cancellation intent prevents recovery from sending more blocks; server discard uses the original reservation, and ready media/originals are preserved. Cleanup can remain pending when the server/network cannot confirm it.
- Exact SHA-256 duplicate checks against the paginated trip gallery and verified local upload fingerprints for assets still present. Queue checks staged bytes before a new reservation; same-pass matches skip without a second upload. Old registry rows without checksums cannot be matched across clients reliably. Missing/unavailable registry checks remain explicitly uncertain; no filename-based dedupe, full-original downloads, or new backend endpoints.
- Destination-first compact upload layout, vertical lazy file list, file count/bytes, duplicate labels, queue progress and cancel controls. Existing shared transfer engine, background recovery, cloud placeholders and navigation are unchanged in scope.
- Backend follow-up: verify/expose a canonical lowercase SHA-256 of the ready original in the existing trip asset list for all clients/providers (see docs/acceptance/media-core-v0.1.166.md). No backend or SQL changes included in this Mobile-only package. Flutter/Android CI and physical-device verification required.
- GitHub tag `v0.1.166`, Android versionCode 167.

# GoVia Mobile v0.1.165+166 – Media Recovery CI Repair Revision

- Repack of v0.1.164 with a new release version; no functional or workflow changes.
- GitHub tag `v0.1.165`, Android versionCode 166. CI and physical-device acceptance remain required.

# GoVia Mobile v0.1.164+165 – Media Recovery CI Repair

- Fixes the curly_braces_in_flow_control_structures lint reported by v0.1.163 CI in media_upload_screen.dart. No functional changes, dependencies, server deployment or SQL migration.
- Previous CI reported 221 passing Flutter tests and successful native JVM tests, but failed Flutter analyze. New CI and physical-device recovery acceptance remain required.
- GitHub tag `v0.1.164`, Android versionCode 165. Mobile Media Core Acceptance is deferred to the next release.

# GoVia Mobile v0.1.163+164 – OS-Managed Transfer Recovery

- Android Activity, dataSync service and a persisted JobScheduler recovery job share a single process-owned Flutter engine. Activity removal no longer destroys that engine or stops the transfer service. The sticky service can recreate the existing engine after process loss; the persisted network-constrained recovery job can wake the engine after process loss or reboot. Actual scheduling remains subject to Android limits, force-stop, battery settings, authentication and network policy.
- The original Dart queue, account/session checks, staged files, resumable API, request IDs and server offsets remain authoritative. Native recovery registers before attempting the foreground service and disarms when the loaded journal is idle or the account is signed out. No second uploader or new dependency. Native context-only bridges now register with the shared engine before Dart starts; activity-specific navigation remains attached to Activity.
- Adds native scheduling instrumentation and source-contract tests. Physical-device acceptance, Flutter analyze/test and Android compilation remain required; no claim of guaranteed uninterrupted upload or measured throughput. No backend, SQL, Desktop or cloud integration changes.
- GitHub tag `v0.1.163`, Android versionCode 164. Do not mark Mobile Media Core Acceptance complete until real background/reboot/account isolation tests pass.

# GoVia Mobile v0.1.162+163 – Background Transfer Completion, Recovery & Performance (partial)

- One account-session transfer controller replaces route-owned controllers. Leaving the media workspace no longer disposes or pauses the engine. Existing API, journal, chunk protocol and request IDs are reused.
- New journal autoContinue field records accepted jobs; older records require explicit resume. Explicit pause is persisted; temporary network/server failures and verification delays can retry automatically with bounded backoff. Permanent errors stop automatic recovery. The current account is checked on every request.
- Android dataSync foreground service displays confirmed progress and holds a bounded wake lock while the existing Flutter engine lives. The service is stopped when that engine is detached. No headless worker or boot scheduler: process termination, task removal and reboot still require reopening GoVia, at which point accepted jobs resume automatically. This is NOT full background completion; notification permission, OS limits and physical-device behavior require acceptance tests.
- No server, SQL, cloud, navigation or dependency changes. Existing resumable protocol unchanged; no independently measured throughput improvement. Added journal recovery and pause tests; Flutter/Android build and tests not executed locally.
- GitHub tag `v0.1.162`, Android versionCode 163. Do not mark the background transfer roadmap item complete until process-independent execution and device testing are done.

# GoVia Mobile v0.1.161+162 – Background Transfer & Offline Queue (foundation)

- Stages accepted media in account-scoped application support storage before committing the queue journal; streams source bytes, preserves originals and clears staged copies after confirmed completion/cancellation. Legacy journals remain readable. Android backup rules exclude the queue and staged files.
- Allows the existing Dart transfer controller to keep running during app lifecycle background transitions while the OS schedules the process. Wi-Fi policy, explicit pause, session invalidation and route disposal remain enforced. Reconnect can continue a waiting queue while the controller lives.
- After process termination or route disposal, reopen the media workspace and explicitly resume the persisted queue. No native foreground data-sync service or OS-managed worker is implemented; guaranteed background execution and automatic restart remain unfinished. No new dependency, backend, SQL, cloud or navigation changes.
- Adds regression coverage for offline source eviction, restart, account isolation and lifecycle continuation; updates integrity tests to check the staged source. Flutter/Android CI and device tests not executed in the packaging environment.
- GitHub tag `v0.1.161`, Android versionCode 162. Complete native background execution before marking this roadmap item accepted.

# GoVia Mobile v0.1.160+161 – Complete Trip Download

- Adds explicit download, update, open and removal of account-scoped read-only trip copies. Downloads are listed separately under Mine turer and do not depend on the cloud trip list.
- Uses existing trip, membership and stage APIs and snapshot codecs. Failed fetches do not replace a prior copy; empty stage responses cannot overwrite a known nonempty trip. Confirmed owner deletion invalidates the download. Local removal never calls server deletion.
- Includes existing modeled trip, stage, route geometry, maneuvers, waypoints/POI/stop and participant data. Map areas remain separate. No travel document endpoint or separate accommodation/activity contract exists in the supplied client; those are not included. Downloaded view is read-only, not a separate offline navigation engine.
- Previously downloaded read-only data is retained on list omission; it grants no live access. No new background sync, dependencies, native code or server changes. Uses existing SharedPreferences storage, not a dedicated file-backed media store.
- Added regression tests for omission, failed update, account separation and local removal. Flutter/Android CI and device acceptance not executed in the packaging environment.
- GitHub tag `v0.1.160`, Android versionCode 161.

# GoVia Mobile v0.1.159+160 – UX & Information Architecture Cleanup

- Prioritizes ongoing trips; respects an explicitly selected trip status. Consolidates legacy history into the canonical trip list while preserving dates and all status filters.
- Removes duplicate profile and notification shortcuts. QR handoff remains available as a secondary action, not a prerequisite for mobile planning.
- Replaces the unfinished live group screen with the actual participant list, retains chat access, and removes unverified presence labels and developer-only profile copy.
- Passes explicit trip IDs to participants and offline maps from trip details, route overview and applicable notifications; avoids falling back to an unrelated trip when the requested trip is missing.
- Removes chat loading from the trip-selection critical path. Adds a stale-session check before assigning a chat conversation.
- Preserves existing main navigation, native navigation/Android Auto, media transfer, server API and subscription contracts. No database migration or backend deployment.
- Phase 1 foundational cleanup only: larger layout changes, durable offline travel packages, mobile visibility, travel documents, server trip creation and invitations remain follow-up work. Existing Discover and POI routes retained pending review.
- GitHub tag `v0.1.159`, Android versionCode 160. Flutter/Android CI and device acceptance required.

# GoVia Mobile v0.1.158+159 – Media Overview CI Repair

- Resolves `sort_child_properties_last` in the media workspace by moving the unchanged `children` argument after `body`.
- Resolves `prefer_single_quotes` in the profile/history contract test without changing the asserted string.
- The submitted v0.1.157 CI log confirms all 207 Flutter tests, native JVM unit-test gate and both static gates passed; Flutter analyze failed on the two lint findings. No changes to functionality, tests' assertions, dependencies, backend, native code or CI gates.
- GitHub tag `v0.1.158`, Android versionCode 159. New Flutter/Android CI and physical-device acceptance are still required.
- Next planned release: v0.1.159 Personal Cloud Account Management.

# GoVia Mobile v0.1.157+158 – Mobile Media Overview & Trip Gallery

- Adds the Medier workspace with Last opp, Mine opplastinger and Delte medier tabs and direct trip/stage gallery access.
- Reads real ready media records from the existing paginated GoVia v0.86.650 registry, including own uploads from other devices and shared trip media from members. Supports trip, stage and media-type filtering, grid/list view, optional signed thumbnails and original preview.
- Adds explicit Android gallery download using streamed temporary files and size verification, and owner-only unsharing through the existing unlink endpoint. No original deletion.
- Keeps transfer queue separate from the registry and preserves foreground upload behavior. Private cloud history remains unavailable until cloud integration is implemented.
- Adds nine Dart contract tests. No dependency, native navigation, backend, SQL or workflow changes. Tag `v0.1.157`, Android build 158; Flutter CI/device acceptance pending.

# GoVia Mobile v0.1.156+157 – Media Upload Queue Reliability

- Executes a selected batch automatically after one confirmation, preserving each request UUID and the existing backend v0.86.650 transfer protocol.
- Isolates explicitly file-specific failures; unknown server errors, access denial, quota rejection and journal failures stop the queue safely. Failed files remain visible for follow-up; originals are never deleted.
- Adds queue-wide pause and resume, foreground-only reconnect on connectivity restoration, and a shared progress summary showing confirmed bytes and server-confirmed completed files. Explicit manual pause and lifecycle/session invalidation prevent automatic restart.
- Persists batch identifiers in the backward-compatible per-account journal; legacy records without a batch identifier remain readable. Cancelled transfers are separated from completed transfers. Allows the existing transfer overview to open during an active upload.
- Adds 15 queue regression tests. No backend, SQL, dependency, native Android, Android Auto, navigation or cloud OAuth changes. GitHub tag `v0.1.156`, Android versionCode 157. Flutter/Android CI and device acceptance still required.
- Next planned release: v0.1.157 Mobile Media Overview & Trip Gallery. Native background execution and durable source staging remain later work.

# GoVia Mobile v0.1.155+156 – Trip Ownership, Membership & Synchronization Reliability

- Loads owned trips and confirmed active memberships from the existing GoVia backend v0.86.650, including real participants and available profile names; administrative read access alone is not membership.
- Counts the owner once, deduplicates active membership records and excludes unaccepted or banned memberships. Missing profile details do not remove participants.
- Separates local trips from cloud snapshots, scopes trip storage and pending status updates per account, and prevents local rows from overriding authoritative server ownership. Legacy unscoped records are retained; only locally identified records with explicit matching owner IDs are migrated. Ownerless legacy drafts are not automatically claimed.
- Checks the current owner before deletion and requires server-confirmed deletion for cloud trips. Protects refresh and session boundaries against delayed results. The media trip selector applies the same membership policy; the upload engine is unchanged.
- No navigation-engine, native Android Auto, media-transfer, dependency or server changes. No SQL migration. GitHub tag `v0.1.155`, Android versionCode 156. Flutter/Android CI and real-device acceptance required.
- Next planned release: v0.1.156 Media Upload Queue Reliability.

# GoVia Mobile v0.1.154+155 – Shared Media Upload CI Repair

- Fixes the analyzer's `curly_braces_in_flow_control_structures` finding in `media_transfers_screen.dart` without changing the empty-state behavior.
- Corrects the camera-photo widget test to scroll the vertical workspace until the lazily built upload button is visible, then still asserts that it is disabled. The horizontal thumbnail list is not used for scrolling.
- The submitted v0.1.153 CI log reported 169 passing Dart tests and one failing camera widget test; all 13 shared-transfer tests passed, and native JVM and both static gates passed. No changes to the upload engine, UI design, dependencies, backend, native navigation or CI gates.
- GitHub tag `v0.1.154`, Android versionCode 155. Uses a new release tag rather than overwriting v0.1.153. Flutter analyze/test and device/release verification must pass in CI. Personal Cloud Account Management moves to v0.1.155.

# GoVia Mobile v0.1.153+154 – Shared Media Upload

- Enables foreground, account-bound uploads to the existing GoVia shared trip/stage API (backend v0.86.650, protocol v1).
- Uses the quota ledger, persistent request UUID and asset ID, negotiated binary chunks, streaming SHA-256 and server-confirmed completion. Lost chunk acknowledgements are reconciled with the server offset.
- Adds a private per-user transfer journal and manual resume/pause/discard controls; Wi-Fi-only is checked before requests and on connectivity changes. No automatic background worker or durable media staging; picker-cache files can disappear, so preserve originals.
- Personal cloud upload remains disabled. Existing navigation, Android Auto, native camera integration and signing workflow unchanged. GitHub tag `v0.1.153`, Android versionCode 154. Flutter/Android CI and live server/device acceptance pending.

# GoVia Mobile v0.1.152+153 – Media Selection & Camera Integration

- Activates mixed image/video gallery selection and the photo/video camera actions in the approved media workspace.
- Keeps local references and file lengths; does not request resizing, compression or video transcoding. Shows count, sizes, lazy thumbnails and inline preview.
- Adds Android gallery preservation of camera captures via streamed copy (MediaStore on API 29+, legacy storage permission only on API 25–28). Deselecting does not delete files.
- Guards asynchronous selection against account/session changes and uses a single native worker for bounded video thumbnail extraction; unsupported previews fall back to an icon or error message.
- Adds local video playback via video_player. No upload, OAuth, persistent draft, lost-picker recovery or automatic transfer yet. Android is the current release target.
- Existing navigation, Android Auto, backend and signing workflow preserved. GitHub tag `v0.1.152`, Android versionCode 153. Flutter/Android CI and physical-device acceptance pending.

# GoVia Mobile v0.1.151+152 – Mobile Media Upload – Design & Workspace

- Adds the approved media upload entry in Turer and shortcuts on trip/stage details, plus Skykontoer under Profil → Innstillinger.
- Adds themed media upload, personal cloud accounts and transfer overview workspaces with real empty states and disabled unimplemented actions.
- Loads trip/stage options through existing read-only authenticated API methods, without merging local caches or modifying active navigation. Selection is only a local draft.
- No file selection, permissions, media transfer, OAuth or queue execution yet. No fake transfers or connected accounts.
- Existing three-tab navigation, Android Auto, GPS, dependencies, backend and signing workflow unchanged.
- GitHub tag `v0.1.151`, Android versionCode 152. Flutter and Android CI/device verification pending.

# GoVia Mobile v0.1.150+151 – Architecture & Backend Alignment

- Aligns the mobile trip repository call with the backend v0.86.650 manifest (`trip.listForUser`).
- Adds explicit read-only discovery of media transfer protocol v1, validates fixed routes, required trip, resumability, SHA-256 and private-server exclusion; no startup call or media UI.
- Scopes profile cache by GoVia user and discards delayed profile/trip hydration responses after an observed account change. Legacy unscoped profile cache is no longer read.
- Retains existing themes, screens, native navigation and Android Auto, dependencies and signing setup.
- GitHub tag `v0.1.150`, Android versionCode 151. Flutter/Android build and device verification remain pending CI.

# GoVia Mobile v0.1.149+150 – Weather Test Auth Mock Fix

## v0.1.149 – CI Flutter test repair

- Retter de tre feilende værtestene i `test/map_home_weather_test.dart`: `_Auth` implementerer nå `authChanges` som `null`, likt en ikke-konfigurert/utlogget `AuthService`.
- Endrer kun testdobbel, versjonsmetadata og release-tekst. Ingen endringer i produksjonslogikk, navigasjon, driftsmeldinger, Supabase, API eller Raspberry Pi.
- GitHub-tag `v0.1.148` eksisterer allerede; neste utgivelse er derfor `v0.1.149` med Android buildnummer 150.
- CI-loggen for v0.1.148 viste `flutter analyze` og native JVM PASS, men tre `flutter test`-feil (`UnimplementedError: authChanges`). Ny full Flutter CI/Android-emulator må kjøres for v0.1.149 før publisering som fungerende.

# GoVia Mobile v0.1.148+149 – Platform Notifications CI Fix

## v0.1.148 – Flutter analyze lint fix

- Retter `curly_braces_in_flow_control_structures` i `lib/app/app_state.dart` ved å legge til blokkparenteser rundt `return` i `markAllNotificationsRead()`.
- Funksjonell oppførsel og GoVia-v0.86.425-kontrakten for systemmeldinger er uendret fra v0.1.147.
- Setter appversjon til `0.1.148` og Android buildnummer til `149` fordi GitHub-tag/release `v0.1.147` allerede eksisterer.
- Statisk release-preflight og `verify_mobile.py` er kontrollert lokalt. `flutter analyze`, `flutter test` og emulator-/enhetstester må bestås i GitHub Actions; Flutter SDK finnes ikke i dette redigeringsmiljøet.

# GoVia Mobile v0.1.147+148 – Platform Notifications

## v0.1.147 – Sentraliserte systemmeldinger

- Viser aktive driftsmeldinger for Mobile/Alle i appen og i eksisterende Varsler, uten å blande dem med turvarsler.
- Henter meldinger etter innlogging fra Supabase; lest/skjult-status synkroniseres per bruker med RLS.
- Viser kritiske driftsmeldinger før innlogging fra offentlig GoVia-statusfil.
- Oppdateres mens appen kjører, ved retur til appen og ved kontobytte; respekterer tidsvinduer og deaktivert melding.
- Matcher GoVia API/Supabase-kontrakten fra server v0.86.425. FCM/APNs-push er ikke del av denne versjonen.
- Øker Flutter-versjon til 0.1.147 og Android buildnummer til 148 for ny GitHub-tag v0.1.147 og oppgraderbar Android-pakke.

Verifisering: ZIP-integritet og statiske release-/CI-kontroller. Flutter analyze/test, GitHub Actions og fysisk telefoninstallasjon er ikke kjørt i dette arbeidsmiljøet og må bestås før publisering.


# GoVia Mobile v0.1.146+147 – Functional Trip Maps

## v0.1.146 – Functional Trip Maps

- Makes Planlegg tur use a compact map before any start/via/destination has been selected, then expands to the existing full route preview when trip data exists.
- Moves the round-trip start selector ahead of the map and hides the map until a start point exists; a selected origin gets a compact map and generated alternatives retain the full preview.
- Removes the passive pre-recording map from Ta opp tur and replaces it with a clear ready state.
- Adds a live GPS track preview while phone recording is active. The preview is sampled for UI efficiency and is intentionally separate from the authoritative Android foreground-service recording.
- Keeps background recording, saved ride data, routing, Ferrostar/Navigation Core, Android Auto and server/API contracts unchanged.

Validation: static preflight, verify_mobile and CI-contract checks run locally where supported. Flutter/JVM/emulator/GitHub CI require external verification.


# GoVia Mobile v0.1.145+146 – Trip Hub & Three-Tab Shell

## v0.1.145 – Trip Hub & Three-Tab Shell

- Removes the decorative map from the trip entry screen; the map remains where it has an actual planning/navigation function.
- Renames the entry screen to Turer and adds Mine turer as the first action, linking to the existing planned/active/completed/archive overview.
- Keeps Hent fra GoVia Desktop, Planlegg tur, Opprett rundtur and Ta opp tur together in the same trip hub.
- Reduces the bottom shell to Kart, Varsler and Profil and remaps every shell index, including profile shortcuts and update-dialog navigation.
- Changes the Map Home primary CTA from Planlegg tur to Turer because it now opens the broader trip hub.
- Preserves routing, Navigation Core/Ferrostar, Android Auto, offline maps, themes, notifications and server/API contracts.

Validation: static preflight, verify_mobile and CI-contract checks run locally where supported. Flutter/JVM/emulator/GitHub CI require external verification.


# GoVia Mobile v0.1.144+145 – Offline Regions & Settings Organization

## v0.1.144 – Offline Regions & Settings Organization

- Adds searchable continent/country/region selection using bundled Natural Earth bounds and existing real MapLibre download status. Keeps custom-area/trip shortcuts.
- Lowers default detail for large bounds to fit existing tile budgets; regions may include water/neighbors. Dataset subdivisions may differ from current administration. No offline routing/search or polygon-clipped country packages.
- Moves Skjerm og kart under Navigasjon og transport. Groups independent Mobiltema and Bilskjermtema under Utseende; saved keys/defaults unchanged.
- Removes only Map Home logo backing in light mode; logo/text/colors unchanged.
- Preserves v143 fixes, navigation/Ferrostar, Android Auto runtime and badge.

Validation: static checks, grammar and ZIP verified. Flutter/tests/JVM/emulator/GitHub CI require external verification.


## v0.1.143 – Screen Settings Test Interaction Fix

- Fixes both settings widget tests to scroll through lazy ListView children, settle layout and assert hit-test visibility before tapping.
- Preserves real UI interactions and all persistence/independence assertions; no production changes.
- Uses the expanded Flutter test reporter in the acceptance gate so failures retain exception details and stack traces alongside COMMAND/RESULT diagnostics.
- Based on v0.1.142. Reported CI baseline: Flutter analyze PASS, 123 tests PASS and two settings widget tests FAIL. The supplied excerpt has no exception details; scrolling is the identified test fragility, and rerun confirmation is required.

Validation: static checks, Dart grammar and release packaging pass. Flutter tests and Android gates cannot be run here without SDKs. CI status remains unverified.


## v0.1.142 – Screen Settings & Visual Speed Warning

- Refines Skjerm og kart into screen, navigation map and speed/warning sections.
- Adds a locally persisted, opt-in visual speed warning. Phone GPS speed and icon use the theme error color with an Over fartsgrensen label when actual unrounded speed exceeds a known native speed limit.
- Requires active navigation, GOOD native GPS quality, valid accurate GPS speed and a sample no older than ten seconds. Unknown limits/speeds never warn. Comparison is unit-independent; km/h and mph display remain supported.
- The warning switch is disabled while own-speed display is hidden; the saved preference is retained. No audible alerts or notification-inbox events.
- Android Auto, Ferrostar guidance/rerouting, map-layer preferences and offline management remain unchanged. Hazard data and custom navigation arrows are not included.
- Adds boundary/invalid-data policy tests and extends persistence/migration tests.

Validation: static checks and Dart grammar pass. Flutter analyze/tests, JVM tests, emulator gates and GitHub CI require SDK/CI verification; not claimed green.


## v0.1.141 – Offline Map Management

- Replaces the trip-only download page with persistent native-region listing, actual completion/progress/resource bytes, area selection, trip-based download, detail levels, pause/continue/stop, deletion and Android update revalidation.
- Fixes the legacy early-success bug: MapLibre returns a region when creation starts; readiness and completion notifications now wait for native status.isComplete, not creation return.
- Downloads both Liberty/light and Dark standard styles sequentially and reuses exact existing definitions. Does not invoke plugin duplicate re-download paths that delete the previous region.
- Pins maplibre_gl to the inspected 0.27.1 API contract.
- Uses native offline storage as the authority across launches. Pauses incomplete regions on launch and active work on background/Wi-Fi loss; continue is explicit. Wi-Fi-only preference is locally persisted.
- Validates bounds, excludes dateline-spanning selections and limits estimated tile count/detail for oversized areas. Does not invent download sizes.
- Lists per-style resource sizes with an explicit shared-cache caveat; does not claim their sum equals disk consumption.
- Adds a narrow Android MapLibre maintenance bridge to resume persisted regions after restart and invalidate resources for server revalidation without deleting the old map.
- Adds tests for actual completion vs creation, interruption preservation, duplicate reuse, Wi-Fi gating, lifecycle pause, native maintenance delegation and bounds/detail budgets.
- Removes MainActivity's legacy forced KEEP_SCREEN_ON flag so v0.1.140's foreground/visible-activity screen-awake policy is authoritative. Picture-in-picture and navigation engine behavior are unchanged.
- Cached standard maps work within downloaded bounds/detail; terrain/satellite, country packages, offline address search and offline route calculation are not included. No server or database migration.
- Update/after-restart maintenance bridge targets Android. iOS basic MapLibre regions remain subject to plugin support; iOS maintenance is not implemented or verified.

Validation: static preflight, verify_mobile, CI contracts and Dart grammar PASS. MapLibre Flutter 0.27.1 source and native 13.6.1 maintenance signatures inspected. Flutter analyze/tests, pub solve, JVM/native build, emulator/flight-mode device checks and GitHub CI remain unverified without SDK/toolchains.


## v0.1.140 – Phone Screen & Map Preferences

- Adds Profil > Innstillinger > Skjerm og kart with locally persisted screen orientation, screen-awake, default navigation map mode, automatic zoom, speed-limit visibility and phone speed visibility.
- Applies system orientation preferences on launch and changes. OS large-screen/multitasking restrictions may override the requested orientation.
- Holds the display awake only for visible active navigation/recording pages while foregrounded. Releases on covered route, stop/arrival, disposal or background; restores on resume/back when appropriate.
- Uses wakelock_plus pinned to 1.3.3, whose declared package_info_plus range supports the existing 8.x dependency. No native navigation modifications.
- Default map mode initializes new phone navigation maps; temporary in-navigation mode cycling remains available. Disabling auto zoom retains camera zoom while position/bearing continue following.
- Screen settings and map mode-control colors follow the existing app theme. The existing phone navigation basemap style is retained. Speed display honors metric/imperial profile units and rejects nonfinite/negative values.
- Visibility choices affect UI only; Ferrostar guidance, speed-limit state, rerouting, Android Auto, map-home layers, weather and notifications retain their existing contracts.
- Adds behavioral tests for preference persistence, malformed values, awake activity policy, route/lifecycle release, zoom and speed formatting, and independent UI choices.
- Offline management and hazard/overspeed alerts are separate future work, not part of this release.

Validation: static preflight, verify_mobile, CI contract verifier and Dart grammar PASS. Flutter analyze/tests, dependency resolution, JVM and Android emulator/GitHub CI are unverified locally because Flutter SDK is unavailable.


## v0.1.139 – Profile Overview & Settings Organization

- Replaces the full settings list on profile entry with avatar, name, email and five compact menu destinations.
- Moves existing controls into account, settings, privacy/sharing, saved/published routes and app/offline pages with native back navigation.
- Shows preferred transport in the settings summary; hides bio, edit controls, developer tools and update details from the overview.
- Retains existing profile API persistence, avatar upload, theme/voice/transport choices, privacy settings, route links, notifications, offline management, updater and sign-out.
- Uses app ColorScheme for profile icons, secondary text and avatar surfaces in light/dark mode.
- Adds overview widget tests for menu actions/back navigation, hidden detail controls, narrow screen and larger text in both themes.
- No backend/migration changes; navigation, map home, notifications and weather are unchanged.

Validation: static preflight, verify_mobile, CI contracts and Dart grammar PASS. Flutter analyze/tests, JVM, emulator and GitHub CI are not verified locally; Flutter SDK is unavailable.


## v0.1.138 – Discovery Filter Compile Fix

- Makes the five Overpass regex filter strings raw Dart strings so literal dollar end anchors do not become interpolation syntax.
- Resolves all nine reported lint messages with widget keys and flow-control braces.
- Preserves regex payloads, category behavior, map settings and all runtime features.
- Addresses all 24 messages in the supplied v0.1.137 Flutter analyze log. Test loading was blocked by the same five compile errors.

Validation: static checks and Dart grammar PASS. Flutter analyze/tests, JVM and GitHub emulator CI remain unverified locally because the SDK is unavailable.


## v0.1.137 – Map Settings & Transport-Aware Discovery

- Replaces the simple map-style panel with persistent Kartinnstillinger: Standard, Terreng and Satellitt, plus independent active-trip, published-route, favorite, completed-trip and place layers.
- Uses OpenFreeMap for the theme-aware standard map, OpenTopoMap raster terrain, and Esri World Imagery raster tiles. Keeps data-source attribution accessible above the bottom navigation. Natural raster imagery/topography is not recolored by app theme; UI overlays follow it.
- Transport chips follow Profile preference and support a temporary MC/car/walking/cycling/train override with a return-to-profile action. Ferry remains an embedded segment, not a primary discovery mode.
- Category chips filter real public PublishedRoute records by transport and explicit category tags. Discovery cards remain independent of map-layer switches.
- Selected place categories request nearby coordinates through existing GoVia POI/around and server Overpass contracts. Food includes restaurant/cafe; accommodation includes hotel/camping.
- MC/bicycle-friendly hotels require explicit source metadata, never generic hotel classification. Sparse specialty metadata can legitimately produce no results.
- Adds coordinate-bearing marker details and destination planning with the selected transport; universal destination search and ordinary planner initialization also honor the selected/profile transport.
- Active routes are orange, public routes blue, favorites green, completed routes purple. Route-start markers open trip details; place markers open destination actions.
- Limits map previews to 50 public routes, 29 completed stage routes and one active route. Samples preview geometry to 250 points without mutating canonical route geometry.
- Serializes overlay refreshes and uses controller epochs to avoid stale annotations after style changes. Preserves camera and cached/debounced weather behavior.
- Splits preferences, category rules, POI repository, overlay renderer, settings UI and home widgets into separate modules.
- Updates the relocated map-style/carousel source contracts; preserves acceptance diagnostics, navigation/Ferrostar, notification badge and trip-weather implementation.

Validation: static preflight, verify_mobile, CI contract and Dart grammar parse PASS. Live sample terrain and satellite tiles returned HTTP 200 and image/png / image/jpeg. Flutter analyze/test, JVM and emulator gates remain unverified because this workspace has no Flutter SDK. GitHub CI is not claimed green.


## v0.1.136 – Map Home Controls, Logo & Local Weather

- Declares assets/brand/ explicitly, fixing the missing logo in the actual Flutter bundle. Constrains its size and aligns the header at the top-left safe area.
- Positions Planlegg tur 16 logical pixels above the shell-provided bottom inset. Avoids counting the bottom navigation inset twice.
- Replaces the information-only map-layer panel with selectable Standardkart and Fargekart. Uses existing OpenFreeMap light/dark variants and persists selection.
- Preserves the camera when changing map style/theme; active route is redrawn without refitting the camera.
- Map Home requests today's daily forecast for the map centre, independent of selected trip/date. Camera tracking and debounced refresh are enabled.
- Reuses the existing authenticated GoVia weather API and TripWeatherParser in AppState. The route contract accepts two coincident endpoints; the first point's daily forecast is used, avoiding doubled route-summary precipitation.
- Displays daily temperature range, wind and precipitation; labels this I dag / Dagsprognose instead of implying a live observation.
- Adds a weather details sheet with actionable entitlement/provider/network errors, retry and link to existing trip weather.
- When no active route is present, recenter requests device location and refreshes weather there. Denied/disabled location is explained; no fabricated location is used.
- Caches nearby forecasts for 30 minutes and rejects stale responses; no separate weather provider, server or database changes.
- Adds behavioral weather tests and an actual Flutter asset-bundle logo test.

Validation: local static preflight, verify_mobile, CI-contract verifier and Dart grammar parse PASS. Flutter SDK is unavailable here; Flutter analyze/test, JVM and emulator gates are NOT verified. Existing GitHub acceptance workflow is unchanged and must pass before publication.


## v0.1.135 – Map Home Theme & Layout Refinement

- Adds persisted App theme (Light/Dark/System) in Profile; existing Android Auto theme remains independent. Existing installs default to Dark.
- Map Home and bottom navigation use Material ColorScheme; home map follows app brightness with OpenFreeMap dark/liberty styles.
- Destination search combines Photon addresses/places (including indexed POI), own trips, published routes and cached trip POI. Selected place coordinates prefill the existing planner destination.
- Extracts the existing Photon request/parser into one shared service, retaining language negotiation and timeout. Rejects stale search responses and invalid coordinates.
- Cached trip POI has no coordinates in the existing model: tapping searches its name for an explicit geocoded selection.
- Compacts search, chips, weather/avatar, carousel and bottom navigation; raises Planlegg tur with safe-area spacing.
- Hides empty discovery carousel. Keeps real PublishedRoute data and photo contrast.
- Preserves notification badge, weather state, navigation/Ferrostar and acceptance diagnostics.

Validation: static preflight and verify_mobile PASS. Acceptance gate reaches BLOCKED because this workspace has no Flutter SDK. Flutter analyze/tests, JVM tests and emulator gate are NOT verified here. GitHub CI must pass before publishing the release.

## v0.1.134 – Notification Badge Test Alignment

- Updates `notification_center_test.dart` to assert the unread badge in `lib/app/shell_screen.dart`, which became authoritative in v0.1.132.
- Verifies the unread count is passed to the `Varsler` destination and that `99+` capping remains intact.
- No production code changes.

## v0.1.133 – Acceptance Gate Diagnostics Hardening

- Keeps the v0.1.132 map-home redesign and trip-discovery carousel unchanged.
- Reworks `tool/navigation_acceptance_gate.py` so every subprocess is logged in execution order.
- Prints the exact command, merged stdout/stderr and explicit PASS/FAIL exit code for static preflight, runtime verifier, Flutter analyze, Flutter tests and native JVM tests.
- Prevents buffered Python labels from appearing after Gradle output and hiding which earlier gate actually failed.
- No production navigation, UI, notification, weather or Ferrostar runtime behavior is changed in this release.

## v0.1.132 – Map Home Redesign & Trip Discovery Carousel

### Map-first home
- The main shell now opens directly on Kart.
- The approved dark premium map composition is implemented with GoVia branding, weather/profile header, search, quick discovery chips, map controls and the floating Planlegg tur CTA.
- Active trip route geometry is highlighted on the home map when available.

### Trip discovery carousel
- The old promotional/banner slot is removed.
- The same space now hosts a horizontally scrollable carousel of actual `PublishedRoute` records from the existing GoVia community route source.
- Routes with photos are prioritized, followed by rating/count.
- Cards show route image, title, category/transport, distance and duration and open the existing published-route detail flow.
- No hardcoded Lofoten/Atlanterhavsveien/Trollstigen demo data is introduced; those names appear only when corresponding published routes actually exist.

### Shell navigation
- Bottom navigation is reduced to the approved four destinations: Turer, Kart, Varsler and Profil.
- Varsler keeps the unread badge and is now a first-class shell destination.
- New trip and Discover remain available through the map home CTA/search/chips and existing routes.

### Scope
- No Ferrostar/navigation-runtime changes.
- No database migration.
- No API/server contract change.


## v0.1.131
- Connects Mobile Varsler to existing shared `trip_notifications` persistence/realtime.
- Enforces self-action suppression using `actor_id == current user`.
- Retains system-generated events and notifications from other trip members.
- Synchronizes cloud read state and keeps archived cloud notifications from reappearing locally.
- Makes Vær operational for selected/created trips through `/api/v1/weather/route`.
- Uses route geometry and trip date, with explicit nine-day forecast-window handling.
- Adds deduplicated material weather alerts to the same notification inbox.
- No direct MET Norway calls and no parallel notification store.
- Background OS push is not claimed by this release; realtime operates while the authenticated app session is connected.


## v0.1.130
- Removes the four hard-coded notification demo cards.
- Adds persistent typed notification storage and read/unread state.
- Adds Home unread badge, Today/Earlier grouping, mark-all-read, archive/clear and empty state.
- Adds action targets for trip, stage, group, weather, offline and chat destinations.
- Connects existing application events to the inbox: Desktop handoff, route update, stage/trip completion, ride recording import and offline package result.
- Adds notification-center tests and release-preflight contracts.

## v0.1.129

- Removes the unused simulator helper that caused `flutter analyze` to fail.
- No production runtime behavior changes from v0.1.128.

## v0.1.128

- Localizes current/next navigation-card instructions from semantic maneuver data on phone.
- Localizes Android Auto Step text through the same navigation-language policy.
- Adds Android TTS service discovery query for reliable speech output.
- Makes simulator scenarios deterministic when the live routing API is unavailable.
- Densifies built-in simulator geometry and assigns explicit Ferrostar shape indexes.
- Anchors live simulator-only provider maneuvers to simulator geometry before strict runtime conversion.