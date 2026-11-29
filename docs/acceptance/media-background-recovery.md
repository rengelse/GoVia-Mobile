# v0.1.163 – Android media recovery acceptance

Run with a signed-in test account, a real trip, sufficient quota and an actual large video. Confirm the server asset ID and acknowledged offset before and after interruptions. Do not use force-stop as a substitute for ordinary process death: Android deliberately suppresses scheduled work after force-stop until user relaunch.

| Scenario | Required observation |
|---|---|
| Navigate away from Media | Same queue, upload continues |
| Switch app / lock display | System progress and increasing acknowledged bytes |
| Remove Activity from recents | Engine survives while Android permits; no second queue |
| Ordinary process death | Service or scheduled job starts engine without opening UI; existing ID/offset resumed |
| Reboot and unlock | Persisted job resumes accepted work when Android schedules it and network/auth allow |
| Wi-Fi-only with mobile data | No media upload on cellular; reconnect on Wi-Fi resumes |
| Server 503 or disconnect | Existing journal remains; automatic retry; one asset only |
| User pause, then reboot | No automatic transfer after durable pause |
| Cancel and reboot | No resurrected transfer; staged copy removed after confirmation |
| Sign out / switch account | No upload under wrong account; old journal remains private |
| Open app during background recovery | Existing engine/queue reused; UI and navigation functional |
| Completion | One asset visible in trip gallery; staged copy cleaned; foreground notification and recovery job removed |
| Android foreground time limit / battery restrictions | Durable queue retained; subsequent OS execution or explicit relaunch resumes, no promise of immediate restart |
| Android Auto, offline maps and QR/deep links | No regression after engine host changes |

CI: `flutter analyze`, `flutter test`, Android assembly, and `MediaRecoveryJobTest` are required. The instrumentation test verifies registration, persistence, deduplication and removal, not live media throughput. Run the scenario matrix on a physical device before accepting Mobile Media Core. 
