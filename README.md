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

- Removes the decorative map from the trip entry screen and turns the screen into a focused Turer hub.
- Adds Mine turer to the hub alongside Desktop handoff, planning, round-trip generation and ride recording.
- Reduces bottom navigation to Kart / Varsler / Profil and keeps Kart as the default shell destination.
- Remaps shell shortcuts so profile, notifications and update navigation still target the correct destination.
- Changes the Map Home primary CTA to Turer because it opens the broader trip hub.
- Preserves navigation/Ferrostar, Android Auto, offline maps, themes, notifications and API/server contracts.

Validation: static preflight, verify_mobile and CI-contract checks. Flutter/JVM/emulator/GitHub CI require external verification.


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

## v0.1.134

- Aligns the notification badge source contract test with the v0.1.132 shell navigation redesign.
- Verifies unread count is wired to the Varsler bottom-navigation destination and keeps the 99+ cap.
- No production runtime or UI behavior changes.

## v0.1.133
- Retains the v0.1.132 map-first home UI unchanged.
- Makes the navigation acceptance gate print each command, full merged output and explicit exit code in deterministic order.
- This release exists to expose the exact Flutter gate failure instead of ending with an ambiguous aggregate exit code.

## v0.1.132
- Replaces the old dashboard-style home with a map-first GoVia home inspired by the approved UI baseline.
- Locks the shell navigation to Turer / Kart / Varsler / Profil and opens on Kart.
- Uses OpenFreeMap/MapLibre as a full-screen map surface with dark/light map toggle and active-trip route overlay.
- Replaces the promotional banner with a horizontal, image-led carousel backed by existing published GoVia routes.
- Discovery cards use real published-route photos when available and show title, category/transport, distance and duration.
- Adds compact weather/profile header, search entry, discovery shortcuts and the floating Planlegg tur action.
- Keeps existing trip planning, Discover, notifications, weather and profile flows as the source of truth behind the new home UI.


## v0.1.131

This release connects the mobile notification center to GoVia's existing shared trip event stream and makes route weather operational for planned trips.

- Reads recipient-targeted events from the existing Supabase `trip_notifications` table and listens for INSERT/UPDATE events while the app session is active.
- Suppresses self-actions when `actor_id` matches the signed-in mobile user, while system-generated events without an actor remain eligible.
- Preserves local read/archive state and maps cloud targets to trip, stage, group, chat and weather destinations.
- Reuses the existing authenticated `POST /api/v1/weather/route` API with official route geometry, trip date and the server's nine-day forecast contract.
- Automatically refreshes trip weather when a trip becomes active/selected or is created locally.
- Adds material weather alerts for strong wind, significant precipitation, winter conditions and thunder without creating notifications for normal forecast refreshes.
- Keeps weather provider access behind GoVia API/capability enforcement; Mobile never calls MET Norway directly.
- This release provides durable inbox sync plus realtime delivery while the app is connected. OS-level background push (FCM/APNs) remains a separate future transport layer.


## v0.1.130

This release replaces the hard-coded notification demo with a persistent GoVia notification inbox.

- Adds a typed `GoViaNotification` model with category, priority, read state, metadata and action target.
- Adds a local `NotificationRepository` backed by the existing `LocalStore`.
- Adds unread count, mark-one-read, mark-all-read, archive and clear operations to `AppState`.
- Rebuilds the notification screen around live application state with Today/Earlier grouping, unread markers, empty state and deep links.
- Adds unread badges on Home and unread status in Profile.
- Emits real local notifications for Desktop handoff, route changes, stage/trip completion, Android Auto ride imports and offline download results.
- Keeps remote push/backend delivery out of this foundation so it can later feed the same repository instead of creating a parallel inbox.

## v0.1.129

This maintenance release removes the unused `_pointAtDistance` helper left behind by the v0.1.128 simulator refactor. No production navigation, voice, localization, completion-flow, Ferrostar runtime, or simulator behavior is changed.

## v0.1.128

This release fixes three runtime regressions found after v0.1.127:

- Navigation cards now render semantic instructions in the selected navigation language instead of raw provider instruction text. The same policy is used by phone and Android Auto.
- Android declares the TTS service query required for reliable speech-engine discovery on current Android versions. Navigation TTS continues to use semantic GoVia localization.
- The navigation simulator no longer depends on a successful live routing request. Built-in scenarios are densified and carry explicit Ferrostar shape indexes; live provider maneuvers are normalized to simulator geometry before entering the strict production adapter.

The Ferrostar production runtime and strict production maneuver anchoring remain unchanged.
