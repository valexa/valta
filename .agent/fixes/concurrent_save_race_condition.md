---
description: How concurrent writes to activities.csv are kept from losing or overwriting data
---

# Concurrent Save Race Condition Fix

## Problem

`activities.csv` is a single shared file in Firebase Storage. Every client used to download it, change it, and upload the whole file. Whoever wrote last won, and anyone else's changes since their last read were lost. The bigger the team, the more often this happened.

The earlier timestamp guard (v1.4) did not close the hole:

- **New activities were never tracked.** A manager's create was not added to `pendingMutations`, so after a merge it was dropped. When nothing else was pending, the upload went out blind.
- **A conflict with no pending mutations was ignored.** The client uploaded stale local state over newer remote data.
- **Syncs were not serialized.** Every mutation spawned its own `Task { syncActivities() }`, so syncs overlapped. Clearing `pendingMutations` after an upload also dropped changes made while that upload was in flight. This is how a user could overwrite their own rapid changes.
- **The periodic `loadData()` could replace local state** while a change was waiting to be saved, wiping the unsaved change.
- **The timestamp baseline was non-atomic.** The client downloaded before reading metadata, and after an upload it re-read the timestamp, which could adopt *someone else's* newer write as already known.
- **A check-then-upload window remained.**
- **The parser silently dropped rows**, and the next save by any client deleted them: rows with a multi-line description (the CSV was split on newlines), an unknown member, unparseable dates (for example `2026-01-17 08:46:13 +0000`), or an unknown status.
- **Failures were silent.** Notifications went out even for writes that never landed.

## Solution: Operation Queue + Generation Compare-and-Swap

### 1. Writes are intents, not file uploads

Every local change is queued as an `ActivityOperation` (`Shared/Services/ActivityOperation.swift`):

- `create(Activity)`
- `update(snapshot:, expectedStatus:)`: apply only if the activity's status is still the one the user saw when acting.

The queue is persisted (JSON in Application Support), so unsaved changes survive quit and crash.

### 2. UI state is derived

`DataManager.activities` and `DataManager.teams` are always computed as *last confirmed remote state + pending operations*. A refresh updates only the remote base, so it can never wipe an unsaved change. A refresh that read an older generation than we already hold is ignored, because generations only increase.

### 3. One writer per client, compare-and-swap on the server

`DataManager.flush()` runs one flush at a time; calls made during a flush wait for it and trigger another pass. Each pass:

1. Re-applies ("rebases") the queued operations, in order, onto the latest remote file.
2. Uploads with custom metadata `baseGeneration` set to the generation that file was read at. `storage.rules` allows the write only if that is still the live generation (`"0"` means the file must not exist yet).
3. On permission-denied (`StorageWriteError.conflict`), re-downloads, rebases and retries with exponential backoff plus jitter (up to 8 attempts per flush). After that it reports failure and retries on the next periodic refresh.
4. On success, removes only the operations it uploaded and fires their `onCommit` callbacks (notifications).

Rebasing is idempotent, through an **applied-operation log**: every upload stores the ids of the last 64 operations written to the file in its custom metadata (`appliedOps`), carrying earlier entries forward. When an upload lands but its response is lost, the retry finds its own operation in the log and counts it as applied, without re-applying it, even if someone changed the activity in between. This matters in two cases:
- If the activity is back in the expected status (e.g. a review request the manager has since rejected), re-applying would silently undo the newer change.
- If someone changed it otherwise, the change would wrongly be reported as "not saved" and its notification dropped.

A batch with nothing left to write (everything already saved, or only rejections) is not uploaded. It is confirmed against the live generation instead. If the log is missing (the file was last written by build 15, which doesn't keep it), the fallback is the old rule: an operation whose result is already present counts as applied.

A permission-denied upload counts as a conflict only if the file's generation actually moved. Otherwise it is a real permission problem (rules, App Check, an expired or revoked sign-in). It is reported at once as "the server refused the change" instead of looping through 8 conflict retries.

Notifications are stored on the operation (`ActivityOperation.notification`), not as closures, so a change queued before a quit still notifies the other side when it is saved after relaunch. `DataManager.commitNotifier` (`NotificationSender`) sends them.

Downloads are consistent: `StorageService.downloadActivitiesSnapshot()` reads metadata → content → metadata and retries if the generation changed, so the returned generation always describes the returned bytes.

### 4. Conflicts are surfaced

If an update's `expectedStatus` no longer matches (someone else changed the activity first), the operation is rejected and goes to `DataManager.rejectedOperations`. `SyncStatusBanner` shows an alert listing them. The banner also shows "Saving…" while changes are pending, and an error while saving keeps failing.

### 5. CSV never loses rows

`CSVService` tokenizes the whole document (RFC 4180: quoted commas, quotes and newlines; LF, CRLF and CR all accepted). It also accepts the legacy `yyyy-MM-dd HH:mm:ss Z` date format. Any row it still cannot turn into an `Activity` is kept in `ParsedActivities.passthroughRows` and written back unchanged.

## Rollout (done 2026-12-02)

1. Released app 1.5 (15) to everyone. The manager build was distributed directly; the team member build via Sparkle, marked critical for builds below 15 (no "Skip" on 1.4).
2. Merged the previous console rules into `storage.rules`. They allowed any signed-in user to read and write every path. Reads were kept, and writes were narrowed to `activities.csv`, because Storage rules are OR-ed and a broad `allow write` would bypass the check.
3. Ran `firebase deploy --only storage --project valta-a397c`, and verified with a live save from 1.5.

Older builds upload without `baseGeneration`, so their saves are now refused. That is intentional, because those builds are the ones that overwrite data. 1.4 does not show the error: the change disappears at the next refresh.

### Gotcha: `create` vs `update` in Storage rules

In Storage rules, `create` applies to **every** write of file contents, including overwriting an existing file. `update` only applies to metadata-only changes. The first deploy put the generation check under `update` and limited `create` to "file must not exist", so every save from 1.5 was refused ("Couldn't save — the file is busy"). The fix checks both cases under `create`, using `resource == null` to tell them apart.

### Rollback

Republish the previous console rules (Firebase console → Storage → Rules, or a scratch folder with only these rules and `firebase deploy --only storage`):

```
rules_version = '2';
service firebase.storage {
  match /b/{bucket}/o {
    match /{allPaths=**} {
      allow read: if request.auth != null;
      allow write: if request.auth != null;
    }
  }
}
```

This brings back blind overwrites from old builds; 1.5 still works under it.

## Residual risk

Rule evaluation and the object write are not one atomic transaction on Firebase's side, so a window of milliseconds remains on the server. Before this change, the window was the client's full read-modify-upload round trip. Eliminating it entirely would need a Cloud Function that writes with GCS `ifGenerationMatch`.

## Tests

- `valtaTests/Services/DataManagerTests.swift` (`DataManager Concurrent Writes`): several clients against `MockStorageProvider`, which enforces the same compare-and-swap as `storage.rules` and keeps the applied-operation log. Covers each scenario above, a 15-client stress test, lost responses followed by someone else's change, permission refusals, refreshes requested mid-refresh, and notifications for changes saved after a relaunch.
- `valtaTests/Services/StorageServiceTests.swift`: compare-and-swap and consistent-snapshot behaviour.
- `valtaTests/Services/CSVServiceTests.swift`: multi-line, CRLF, legacy-date and pass-through rows.
