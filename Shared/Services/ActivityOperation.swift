//
//  ActivityOperation.swift
//  Shared
//
//  Pending local write to activities.csv, expressed as an intent that can be
//  re-applied ("rebased") onto whatever the server holds when we get to write.
//
//  Why: activities.csv is a single shared file. Uploading a whole local copy
//  overwrites everyone else's concurrent changes. Instead every local change is
//  queued as an operation, and each write re-applies the queued operations on
//  top of the latest remote file, then uploads with a generation precondition
//  (see StorageService / storage.rules). Operations carry a precondition
//  (`expectedStatus`) so a change made against an outdated view is rejected
//  visibly instead of silently clobbering someone else's newer change.
//

import Foundation

// MARK: - Commit Notification

/// Push notification to send once an operation is confirmed saved.
///
/// Stored on the operation (not as a closure) so it survives a relaunch: a change made
/// offline and saved on the next launch still notifies the other side.
enum CommitNotification: String, Codable {
    case activityAssigned
    case activityStarted
    case completionRequested
    case activityApproved
    case activityRejected
}

// MARK: - Activity Operation

struct ActivityOperation: Codable, Identifiable {
    enum Kind: Codable {
        /// Add a new activity (no-op if an activity with this id already exists).
        case create(Activity)
        /// Replace the activity with `snapshot`, but only if its status is still `expectedStatus`.
        case update(snapshot: Activity, expectedStatus: ActivityStatus)
    }

    let id: UUID
    let kind: Kind
    let createdAt: Date
    /// Sent once this operation is saved. Optional, so queues persisted by 1.5 (15) still decode.
    let notification: CommitNotification?

    init(id: UUID = UUID(), kind: Kind, createdAt: Date = Date(), notification: CommitNotification? = nil) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.notification = notification
    }

    var activityId: UUID {
        switch kind {
        case .create(let activity): return activity.id
        case .update(let snapshot, _): return snapshot.id
        }
    }

    /// The activity state this operation produces.
    var resultingActivity: Activity {
        switch kind {
        case .create(let activity): return activity
        case .update(let snapshot, _): return snapshot
        }
    }

    static func create(_ activity: Activity, notification: CommitNotification? = nil) -> ActivityOperation {
        ActivityOperation(kind: .create(activity.normalizedForStorage()), notification: notification)
    }

    static func update(
        _ snapshot: Activity,
        expectedStatus: ActivityStatus,
        notification: CommitNotification? = nil
    ) -> ActivityOperation {
        ActivityOperation(
            kind: .update(snapshot: snapshot.normalizedForStorage(), expectedStatus: expectedStatus),
            notification: notification
        )
    }
}

// MARK: - Applied Operation Log

/// Ids of the most recent operations written to activities.csv, kept in the file's custom
/// metadata and carried forward by every write.
///
/// It lets a client recognise its own earlier write when the upload landed but the
/// response was lost, even if someone changed the activity again afterwards. Without it,
/// the retry would either re-apply the change on top of the newer one (when the status
/// happens to be back where it was) or report a change that was in fact saved as
/// "not saved".
enum AppliedOperationLog {
    /// Custom metadata key on activities.csv.
    static let metadataKey = "appliedOps"
    /// Entries kept: ~37 bytes each, well inside Cloud Storage's 8 KiB metadata limit, and
    /// far more writes than happen between a lost response and the client's retry.
    static let capacity = 64

    static func decode(_ value: String?) -> [UUID] {
        guard let value, !value.isEmpty else { return [] }
        return value.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
    }

    static func encode(_ ids: [UUID]) -> String {
        ids.map(\.uuidString).joined(separator: ",")
    }

    /// `log` followed by `newIds` not already in it, trimmed to the newest `capacity` entries.
    static func appending(_ newIds: [UUID], to log: [UUID]) -> [UUID] {
        var seen = Set(log)
        var result = log
        for id in newIds where seen.insert(id).inserted {
            result.append(id)
        }
        return Array(result.suffix(capacity))
    }
}

// MARK: - Rejected Operation

/// A local change that could not be applied because someone else changed the activity first.
struct RejectedOperation: Identifiable, Equatable {
    enum Reason: Equatable {
        /// The activity's status changed remotely before our change was saved.
        case statusChanged(expected: ActivityStatus, actual: ActivityStatus)
        /// The activity no longer exists remotely.
        case activityMissing
    }

    let id: UUID            // operation id
    let activityId: UUID
    let activityName: String
    let reason: Reason

    var message: String {
        switch reason {
        case .statusChanged(let expected, let actual):
            return "“\(activityName)” was changed by someone else (now \(actual.rawValue), was \(expected.rawValue)). Your change was not saved."
        case .activityMissing:
            return "“\(activityName)” no longer exists. Your change was not saved."
        }
    }
}

// MARK: - Rebase

struct RebaseResult {
    /// Remote activities with all applicable operations applied, in remote order (creates appended).
    var activities: [Activity]
    /// Operations that are reflected in `activities` (applied now, or already present remotely).
    var applied: [ActivityOperation]
    /// Operations whose precondition failed.
    var rejected: [RejectedOperation]
    /// Whether `activities` differs from the base (false = nothing needs uploading).
    var changed: Bool
}

enum ActivityRebaser {

    /// Re-applies `operations`, in order, on top of `base`.
    ///
    /// Operations are checked against the progressively rebased state, so a user's own
    /// rapid chain (start → request review) applies cleanly, and if an earlier step is
    /// rejected the dependent later steps are rejected too.
    ///
    /// Idempotent:
    /// - An operation listed in `alreadyApplied` (the remote file's applied-operation log)
    ///   was written by an earlier upload whose response we never got. It counts as applied
    ///   and is **not** re-applied, even if the activity has changed since: re-applying would
    ///   undo that newer change.
    /// - Otherwise, an operation whose result is already present remotely counts as applied
    ///   (fallback for files last written by a build that does not keep the log).
    static func rebase(
        _ operations: [ActivityOperation],
        onto base: [Activity],
        alreadyApplied: Set<UUID> = []
    ) -> RebaseResult {
        var activities = base
        var indexById: [UUID: Int] = [:]
        for (index, activity) in activities.enumerated() where indexById[activity.id] == nil {
            indexById[activity.id] = index
        }

        var applied: [ActivityOperation] = []
        var rejected: [RejectedOperation] = []
        var changed = false

        for operation in operations {
            if alreadyApplied.contains(operation.id) {
                applied.append(operation)
                continue
            }

            switch operation.kind {
            case .create(let activity):
                if indexById[activity.id] == nil {
                    indexById[activity.id] = activities.count
                    activities.append(activity)
                    changed = true
                }
                // Already present → our earlier create landed; nothing to do.
                applied.append(operation)

            case .update(let snapshot, let expectedStatus):
                guard let index = indexById[snapshot.id] else {
                    rejected.append(RejectedOperation(
                        id: operation.id,
                        activityId: snapshot.id,
                        activityName: snapshot.name,
                        reason: .activityMissing
                    ))
                    continue
                }

                let current = activities[index]
                if current.status == expectedStatus {
                    if !current.isEquivalentForSync(to: snapshot) {
                        activities[index] = snapshot
                        changed = true
                    }
                    applied.append(operation)
                } else if current.isEquivalentForSync(to: snapshot) {
                    // Our change is already there (e.g. retried after a lost response).
                    applied.append(operation)
                } else {
                    rejected.append(RejectedOperation(
                        id: operation.id,
                        activityId: snapshot.id,
                        activityName: snapshot.name,
                        reason: .statusChanged(expected: expectedStatus, actual: current.status)
                    ))
                }
            }
        }

        return RebaseResult(activities: activities, applied: applied, rejected: rejected, changed: changed)
    }
}

// MARK: - Activity storage normalization

extension Activity {

    /// The activity as it will look after a CSV round-trip (dates have whole-second
    /// precision, text fields are trimmed). Normalizing up front means the optimistic
    /// local state is identical to what other clients will read back.
    func normalizedForStorage() -> Activity {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.createdAt = createdAt.truncatedToSecond
        copy.deadline = deadline.truncatedToSecond
        copy.startedAt = startedAt?.truncatedToSecond
        copy.completedAt = completedAt?.truncatedToSecond
        if let email = managerEmail?.trimmingCharacters(in: .whitespacesAndNewlines) {
            copy.managerEmail = email.isEmpty ? nil : email
        }
        return copy
    }

    /// Field-wise equality on everything that is persisted, at storage precision.
    func isEquivalentForSync(to other: Activity) -> Bool {
        let lhs = normalizedForStorage()
        let rhs = other.normalizedForStorage()
        return lhs.id == rhs.id
            && lhs.name == rhs.name
            && lhs.description == rhs.description
            && lhs.assignedMember.name == rhs.assignedMember.name
            && lhs.priority == rhs.priority
            && lhs.status == rhs.status
            && lhs.outcome == rhs.outcome
            && lhs.createdAt == rhs.createdAt
            && lhs.deadline == rhs.deadline
            && lhs.startedAt == rhs.startedAt
            && lhs.completedAt == rhs.completedAt
            && lhs.managerEmail == rhs.managerEmail
    }
}

extension Date {
    /// Whole-second precision (what the CSV stores).
    fileprivate var truncatedToSecond: Date {
        Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down))
    }
}

// MARK: - Pending Operation Store

/// Persists the pending-operation queue so unsaved changes survive quit / crash.
protocol PendingOperationStore {
    func load() -> [ActivityOperation]
    func save(_ operations: [ActivityOperation])
}

/// Volatile store (tests, previews).
final class InMemoryPendingOperationStore: PendingOperationStore {
    private var operations: [ActivityOperation] = []

    init(_ operations: [ActivityOperation] = []) {
        self.operations = operations
    }

    func load() -> [ActivityOperation] { operations }
    func save(_ operations: [ActivityOperation]) { self.operations = operations }
}

/// JSON file in the app's Application Support directory.
final class FilePendingOperationStore: PendingOperationStore {
    private let url: URL

    init(fileName: String = "pending-activity-operations.json") {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "valta", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.url = directory.appendingPathComponent(fileName)
    }

    init(url: URL) {
        self.url = url
    }

    func load() -> [ActivityOperation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        do {
            return try JSONDecoder().decode([ActivityOperation].self, from: data)
        } catch {
            print("⚠️ Could not decode pending operations: \(error.localizedDescription)")
            return []
        }
    }

    func save(_ operations: [ActivityOperation]) {
        do {
            if operations.isEmpty {
                try? FileManager.default.removeItem(at: url)
                return
            }
            let data = try JSONEncoder().encode(operations)
            try data.write(to: url, options: .atomic)
        } catch {
            print("⚠️ Could not persist pending operations: \(error.localizedDescription)")
        }
    }
}
