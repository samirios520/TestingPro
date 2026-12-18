# TestingPro
# Field Visits — an offline-first visit logger (SwiftUI)

A field agent logs shop visits on their phone. Visits are saved on the device first, then
synced to a (fake) endpoint in the background with retry. Losing signal never loses data.

## Run it
Requires Xcode 15+ and iOS 16+.

```bash
brew install xcodegen
xcodegen            # generates FieldVisits.xcodeproj from project.yml
open FieldVisits.xcodeproj
```
Prefer no XcodeGen? In Xcode: File > New > Project > iOS App (SwiftUI, name `FieldVisits`), delete the template files,
drag the `FieldVisits/` folder in (Create groups, target: FieldVisits), drag `FieldVisitsTests/` into a new Unit Testing Bundle target,
and add `NSCameraUsageDescription` to the target's Info tab.
Run on a simulator or device. In debug builds, the antenna menu (top left) switches the fake server between
**Working / Down / 503 / Flaky / Rejects**, so you can watch the retry behaviour without leaving
Wi-Fi. Toggle Airplane Mode to see the offline banner and the automatic sync when signal returns.

## Tests
Press **Cmd-U** in Xcode (scheme `FieldVisits`), or:
```bash
xcodebuild test -scheme FieldVisits -destination 'platform=iOS Simulator,name=iPhone 15'
```
They cover: success, failure + backoff schedule, backoff window respected, forced retry, backoff cap and jitter,
permanent rejection, recovery after a flaky period, overlapping syncs not double-submitting,
server idempotency, persistence across restart, and corrupt-file quarantine.

## How it works
```
SwiftUI views ── AppModel (@MainActor) ──┬── JSONVisitStore (actor, atomic file writes)
                                         ├── SyncEngine (actor) ── VisitAPI (FakeVisitAPI)
                                         ├── ConnectivityMonitor (NWPathMonitor)
                                         └── PhotoStore (downscaled JPEGs on disk)
```
It's a single app target. `Models/`, `Storage/` and `Sync/` have no UIKit dependency, which keeps them unit-testable.

### Decisions worth knowing about
- **Write first, sync second.** `addVisit` only returns after the visit is durably on disk. The UI never waits on the network.
- **Atomic JSON file store.** The dataset is a day of visits; an atomic whole-file write can't leave a half-written store if the app is killed. 
  The file has a schema `version`. An unreadable file is *moved aside* (`visits.corrupt-<ts>.json`), never overwritten.
- **Idempotent sync.** Each visit has a client-generated UUID sent as the idempotency key. If the server accepts a visit but the app dies before
  recording that, the visit is resent on relaunch and the server dedupes. We prefer "maybe sent twice" over "maybe never sent".
  "In flight" is deliberately never persisted.
- **Single-flight engine.** Overlapping triggers (save, foreground, connectivity, timer, manual) collapse into one drain, oldest visit first.
- **Backoff persisted per visit** (`attemptCount`, `nextAttemptAt`): 2s, 4s, 8s … capped at 5 min, ±20% jitter. It survives restarts.
- **Transient vs permanent errors.** Network/5xx errors retry forever. A 4xx-style rejection marks the visit `Needs attention` and stops auto-retry
  (retrying a payload the server will never accept just burns battery). Swipe → Retry resets it.
- **Triggers:** right after save, app foreground, connectivity regained (this skips the backoff wait), a single timer aimed at the next due retry, and manual retry.
- **Honest UI.** Every row shows Synced / Waiting / Retrying (attempt N + last error) / Needs attention. The banner counts unsynced visits across *all*
  days, so yesterday's stuck visit isn't hidden by the "Today" filter.
- **Photos** are downscaled (1600px, JPEG 0.7) and stored as files; visits reference them by name. Thumbnails are decoded with ImageIO at row size.
- **Data protection:** store is `completeUntilFirstUserAuthentication`, so syncing works with a locked phone after first unlock.

## Known limits / what I'd do next
- The endpoint is fake (`FakeVisitAPI`). A real `URLSession`-based `VisitAPI` is a drop-in: send `visit.id` as an `Idempotency-Key`
  header, map 5xx/timeouts to `.transient` and 4xx (except 408/429) to `.rejected`.
- Photos are stored locally but not uploaded by the fake sync. Real implementation: upload the photo first (resumable, same idempotency idea), then the visit.
- Sync only runs while the app is alive. Next step: `BGAppRefreshTask` / a background `URLSession` so queued visits go out without reopening the app.
- Visits can't be edited or deleted after saving (kept out of scope; it would need a version/tombstone for server reconciliation).
- No screen recording is included. I had no Xcode or simulator in the environment where this was written.
- **This code was not compiled or run where it was written (no Swift toolchain was available). Please expect to fix a stray compile error or two on first build.**
