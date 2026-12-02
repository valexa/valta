---
description: Data mutation pattern using updateInBackend / createActivity
---

# Data Sync Pattern

All writes to activities go through DataManager's conflict-safe operation queue
(see `.agent/fixes/concurrent_save_race_condition.md`).

## Updating an activity: `updateInBackend`

```swift
// ✅ Correct: the notification is stored with the change and sent once it is saved,
//    even if that only happens after a relaunch; never sent if the change is rejected
activity.updateInBackend(notifying: .activityStarted) { $0.status = .running }

// ✅ No notification needed
activity.updateInBackend { $0.status = .canceled }

// ❌ Incorrect: mutating DataManager state directly is overwritten by the next recompute
DataManager.shared.teams[i].activities[j].status = .completed

// ❌ Incorrect: notification sent even if the save is rejected or fails
activity.updateInBackend { $0.status = .completed }
sendNotification(for: activity)

// ⚠️ onCommit closures are in-memory only: lost if the app quits before the save.
//    Use `notifying:` for anything that must happen once saved.
```

To add a new kind of notification, add a case to `CommitNotification` (Shared/Services/ActivityOperation.swift) and handle it in `NotificationSender.send(_:for:managerName:)`.

## Creating an activity: `createActivity`

```swift
dataManager.createActivity(newActivity, notification: .activityAssigned)
```

## What happens

1. The change is queued as an `ActivityOperation`, persisted to disk, and shown in the UI immediately.
2. A single background flush re-applies queued operations onto the latest remote file and uploads with a generation precondition, retrying on conflict.
3. Once the server has the change, its stored notification is sent and any `onCommit` closure runs.
4. If someone else changed the activity's status first, the change is **rejected**. It appears in `DataManager.rejectedOperations` (alerted by `SyncStatusBanner`), and nothing is sent.

> The activity passed to `updateInBackend` must be the one the user acted on: its `status` is the precondition.
> There is no `syncActivities()` / `saveActivity()` any more. Never upload `activities.csv` any other way.
