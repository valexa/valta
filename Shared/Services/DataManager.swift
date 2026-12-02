//
//  DataManager.swift
//  Shared
//
//  Central manager for data synchronization.
//  Coordinates StorageService and CSVService.
//
//  Write protocol (see .agent/fixes/concurrent_save_race_condition.md):
//  - Every local change is queued as an `ActivityOperation` (persisted to disk).
//  - What the UI shows is always `remote base + pending operations`, so a refresh
//    can never wipe an unsaved change.
//  - A single flush loop per client re-applies the queue onto the latest remote file
//    and uploads with a generation precondition (compare-and-swap enforced by
//    storage.rules). On conflict it re-reads, rebases and retries with backoff.
//  - Operations whose precondition fails are reported in `rejectedOperations`
//    instead of silently overwriting someone else's newer change.
//
//  Created by vlad on 2025-12-04.
//

import Foundation
import Observation

/// Sends the push notification attached to an operation once the operation is saved.
protocol CommitNotifying {
    func send(_ notification: CommitNotification, for activity: Activity, managerName: String)
}

@Observable
class DataManager {
    static let shared = DataManager(
        // Never let a test run read or write the real app's pending-changes file
        // (it would be flushed to production on the next launch), or send real pushes.
        operationStore: isRunningTests ? InMemoryPendingOperationStore() : FilePendingOperationStore(),
        commitNotifier: isRunningTests ? nil : NotificationSender.shared
    )

    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    // MARK: - Published state (derived: remote base + pending operations)

    var teams: [Team] = []
    var activities: [Activity] = []
    var currentUser: TeamMember?
    var isLoading = false
    var errorMessage: String?
    static let dataChangedNotification = Notification.Name("DataManagerDataChanged")

    // MARK: - Sync state

    enum SyncState: Equatable {
        case idle
        case saving
        case failed(String)
    }

    /// Save status for the UI.
    private(set) var syncState: SyncState = .idle

    /// Local changes that were not saved because someone else changed the activity first.
    /// The UI shows these and clears them via `dismissRejectedOperations()`.
    private(set) var rejectedOperations: [RejectedOperation] = []

    /// Local changes not yet confirmed by the server, in the order they were made.
    private(set) var pendingOperations: [ActivityOperation] = []

    /// True while a flush (rebase + upload) is in progress.
    var isSyncing: Bool { isFlushing }

    var hasPendingChanges: Bool { !pendingOperations.isEmpty }

    // MARK: - Confirmed remote state

    /// Activities as last confirmed by the server (parsed from `remoteCSV`).
    private var remoteBase: [Activity] = []
    /// Rows this client could not parse; written back verbatim so they are never deleted.
    private var remotePassthrough: [[String]] = []
    /// Generation of the remote file `remoteBase` was read from (`nil` = file absent).
    private var remoteGeneration: Int64?
    /// Applied-operation log stored with that generation (see `AppliedOperationLog`).
    private var remoteAppliedOperationIds: [UUID] = []
    /// Whether `remoteBase` has been loaded at least once.
    private var hasRemoteBase = false
    /// Last teams.csv parse (needed to map member names when parsing activities).
    private var memberEntries: [TeamMemberEntry] = []
    /// Stable team ids across rebuilds (keyed by team name).
    private var teamIdsByName: [String: UUID] = [:]

    // MARK: - Flush machinery

    private var isFlushing = false
    private var flushRequested = false
    private var flushWaiters: [CheckedContinuation<Void, Never>] = []
    private var isRefreshing = false
    private var refreshRequested = false
    private var commitCallbacks: [UUID: (Activity) -> Void] = [:]

    /// Sends the notification stored on an operation once it is saved (nil = don't send).
    var commitNotifier: CommitNotifying?

    /// Max compare-and-swap attempts per flush before giving up until the next trigger.
    var maxConflictRetries = 8

    /// Delay before conflict retry `attempt` (1-based). Exponential backoff with jitter so
    /// many clients colliding on the same file spread out instead of colliding again.
    var conflictBackoff: (Int) async -> Void = { attempt in
        let base = min(0.1 * pow(2.0, Double(attempt - 1)), 3.0)
        let jitter = Double.random(in: 0...base)
        try? await Task.sleep(nanoseconds: UInt64((base + jitter) * 1_000_000_000))
    }

    /// When false, enqueueing does not start a flush automatically (tests drive `flush()`).
    var autoFlush: Bool

    // MARK: - Dependencies (injectable for testing)

    private let storage: StorageService
    private let csv: CSVParsing
    private let operationStore: PendingOperationStore

    // MARK: - Initialization

    init(
        storage: StorageService = .shared,
        csv: CSVParsing = CSVService.shared,
        operationStore: PendingOperationStore = InMemoryPendingOperationStore(),
        commitNotifier: CommitNotifying? = nil,
        autoFlush: Bool = true
    ) {
        self.storage = storage
        self.csv = csv
        self.operationStore = operationStore
        self.commitNotifier = commitNotifier
        self.autoFlush = autoFlush
        // Restore changes that were not saved before the app last quit.
        self.pendingOperations = operationStore.load()
    }

    // MARK: - Loading

    /// Downloads teams and activities and refreshes the derived state.
    /// Pending local changes are re-applied on top, so they are never lost by a refresh.
    @MainActor
    func loadData() async {
        // Coalesce overlapping refreshes (periodic timer, push notification, manual refresh).
        // A refresh requested mid-flight runs once more afterwards: the in-flight download
        // may have read the file before the change that triggered the request.
        guard !isRefreshing else {
            refreshRequested = true
            return
        }
        isRefreshing = true
        isLoading = true

        repeat {
            refreshRequested = false
            errorMessage = nil

            do {
                // 1. Teams (needed to map members to activities)
                let teamsCSV = try await storage.downloadTeams()
                memberEntries = csv.parseTeams(csvString: teamsCSV)

                // 2. Activities, with the exact generation the content belongs to
                let snapshot = try await storage.downloadActivitiesSnapshot()
                applyRemoteSnapshot(snapshot)

                print("Successfully loaded \(teams.count) teams and \(activities.count) activities")
            } catch {
                print("Error loading data: \(error.localizedDescription)")
                errorMessage = "Failed to load data: \(error.localizedDescription)"
            }
        } while refreshRequested

        isLoading = false
        isRefreshing = false

        // Retry anything that failed to save earlier (e.g. while offline).
        if !pendingOperations.isEmpty && !isFlushing {
            scheduleFlush()
        }
    }

    func refresh() async {
        await loadData()
    }

    // MARK: - Mutations

    /// Queues a new activity for saving. It appears in the UI immediately.
    /// - Parameters:
    ///   - notification: push to send once saved (persisted, so it survives a relaunch).
    ///   - onCommit: called once the activity is confirmed saved on the server, if that
    ///     happens before the app quits.
    @MainActor
    func createActivity(
        _ activity: Activity,
        notification: CommitNotification? = nil,
        onCommit: ((Activity) -> Void)? = nil
    ) {
        enqueue(.create(activity, notification: notification), onCommit: onCommit)
    }

    /// Queues a change to an existing activity.
    ///
    /// - Parameters:
    ///   - activity: the activity as the user saw it. Its `status` is the precondition: if the
    ///     server holds a different status by the time we save, the change is rejected and
    ///     reported in `rejectedOperations` rather than overwriting the newer change.
    ///   - mutation: applied to the current local state of the activity.
    ///   - notification: push to send once saved (persisted, so it survives a relaunch).
    ///   - onCommit: called with the saved activity once the server confirms the change, if
    ///     that happens before the app quits.
    @MainActor
    func updateActivity(
        _ activity: Activity,
        notification: CommitNotification? = nil,
        mutation: (inout Activity) -> Void,
        onCommit: ((Activity) -> Void)? = nil
    ) {
        guard var current = activities.findActivity(byId: activity.id) else {
            print("Error: Could not find activity \(activity.name)")
            return
        }
        mutation(&current)
        enqueue(.update(current, expectedStatus: activity.status, notification: notification), onCommit: onCommit)
    }

    @MainActor
    private func enqueue(_ operation: ActivityOperation, onCommit: ((Activity) -> Void)?) {
        pendingOperations.append(operation)
        operationStore.save(pendingOperations)
        if let onCommit {
            commitCallbacks[operation.id] = onCommit
        }
        recomputeDerivedState()
        if syncState == .idle || isFailed {
            syncState = .saving
        }
        if autoFlush {
            scheduleFlush()
        }
    }

    @MainActor
    func dismissRejectedOperations() {
        rejectedOperations.removeAll()
    }

    // MARK: - Flush

    @MainActor
    private func scheduleFlush() {
        Task { @MainActor in
            await self.flush()
        }
    }

    /// Saves all pending operations. Only one flush runs at a time per client; calling this
    /// while one is running requests another pass and waits for it, so on return every
    /// operation queued before the call has been attempted.
    @MainActor
    func flush() async {
        if isFlushing {
            flushRequested = true
            await withCheckedContinuation { continuation in
                flushWaiters.append(continuation)
            }
            return
        }

        isFlushing = true
        var failure: String?

        repeat {
            flushRequested = false
            guard !pendingOperations.isEmpty else { break }

            if let error = await flushPendingBatch() {
                failure = error
                break
            }
        } while flushRequested || !pendingOperations.isEmpty

        if let failure {
            syncState = .failed(failure)
            errorMessage = failure
        } else {
            syncState = pendingOperations.isEmpty ? .idle : .saving
        }

        isFlushing = false
        let waiters = flushWaiters
        flushWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// One compare-and-swap write of the current pending batch.
    /// - Returns: `nil` on success, otherwise a user-facing failure description.
    @MainActor
    private func flushPendingBatch() async -> String? {
        let batch = pendingOperations
        var attempt = 0
        var mustReload = !hasRemoteBase

        syncState = .saving

        while true {
            do {
                if mustReload {
                    try await reloadRemoteBase()
                }

                // Rebase the queued intents onto the latest known server state.
                let baseGeneration = remoteGeneration
                let passthrough = remotePassthrough
                let baseLog = remoteAppliedOperationIds
                let result = ActivityRebaser.rebase(batch, onto: remoteBase, alreadyApplied: Set(baseLog))

                if !result.changed {
                    // Nothing to write: every operation is already saved (e.g. an earlier
                    // upload landed but its response was lost) or was rejected. Only trust
                    // that verdict if our copy of the file is still the live one.
                    let live = try await storage.fetchActivitiesVersion()
                    if live?.generation == baseGeneration {
                        finishBatch(batch, result: result)
                        print("✅ Nothing to upload; \(result.applied.count) change(s) already saved")
                        return nil
                    }
                    attempt += 1
                    if attempt >= maxConflictRetries {
                        return "Couldn't save — the file is busy. Retrying shortly."
                    }
                    mustReload = true
                    continue
                }

                let csvString = csv.serializeActivities(result.activities, passthroughRows: passthrough)
                let newLog = AppliedOperationLog.appending(result.applied.map(\.id), to: baseLog)

                // Compare-and-swap: rejected if anyone wrote since `baseGeneration`.
                let newVersion = try await storage.uploadActivities(
                    csvString,
                    baseGeneration: baseGeneration,
                    appliedOperationIds: newLog
                )

                // Success — the server now holds exactly `result.activities`.
                if newVersion.generation >= (remoteGeneration ?? 0) {
                    remoteBase = result.activities
                    remotePassthrough = passthrough
                    remoteGeneration = newVersion.generation
                    remoteAppliedOperationIds = newLog
                    hasRemoteBase = true
                }

                finishBatch(batch, result: result)
                print("✅ Saved \(result.applied.count) change(s) (generation \(newVersion.generation))")
                return nil

            } catch StorageWriteError.conflict {
                attempt += 1
                print("🔁 Write conflict on activities.csv (attempt \(attempt)) — rebasing on latest")
                if attempt >= maxConflictRetries {
                    return "Couldn't save — the file is busy. Retrying shortly."
                }
                mustReload = true
                await conflictBackoff(attempt)

            } catch StorageWriteError.permissionDenied {
                // Not a race: retrying now would only repeat the refusal.
                print("⛔️ Server refused the write to activities.csv (permission denied)")
                return "Couldn't save — the server refused the change (permission denied). Retrying shortly."

            } catch {
                print("❌ Error saving activities: \(error.localizedDescription)")
                return "Couldn't save changes — will retry. (\(error.localizedDescription))"
            }
        }
    }

    /// Removes a saved batch from the queue, reports rejections and runs commit side effects.
    @MainActor
    private func finishBatch(_ batch: [ActivityOperation], result: RebaseResult) {
        let batchIds = Set(batch.map(\.id))
        pendingOperations.removeAll { batchIds.contains($0.id) }
        operationStore.save(pendingOperations)

        if !result.rejected.isEmpty {
            rejectedOperations.append(contentsOf: result.rejected)
            result.rejected.forEach { print("⚠️ Change rejected: \($0.message)") }
        }

        recomputeDerivedState()

        for operation in result.applied {
            let saved = result.activities.findActivity(byId: operation.activityId) ?? operation.resultingActivity
            if let callback = commitCallbacks.removeValue(forKey: operation.id) {
                callback(saved)
            }
            if let notification = operation.notification {
                commitNotifier?.send(notification, for: saved, managerName: managerName(for: saved))
            }
        }
        for rejected in result.rejected {
            commitCallbacks.removeValue(forKey: rejected.id)
        }
    }

    /// Manager shown as the sender of a notification about `activity`.
    private func managerName(for activity: Activity) -> String {
        let team = teams.first { $0.members.contains { $0.id == activity.assignedMember.id } }
        return team?.managerEmail ?? activity.managerEmail ?? "Manager"
    }

    /// Downloads the latest remote state (and teams, if not yet known).
    @MainActor
    private func reloadRemoteBase() async throws {
        if memberEntries.isEmpty {
            let teamsCSV = try await storage.downloadTeams()
            memberEntries = csv.parseTeams(csvString: teamsCSV)
        }
        let snapshot = try await storage.downloadActivitiesSnapshot()
        applyRemoteSnapshot(snapshot, force: true)
    }

    // MARK: - State

    /// Adopts a downloaded remote state, unless it is older than what we already have
    /// (generations only increase, so a slow refresh can never roll back newer data).
    @MainActor
    private func applyRemoteSnapshot(_ snapshot: ActivitiesSnapshot, force: Bool = false) {
        let generation = snapshot.generation
        if !force, hasRemoteBase, (generation ?? 0) < (remoteGeneration ?? 0) {
            print("⏭️ Ignoring stale snapshot (generation \(generation ?? 0) < \(remoteGeneration ?? 0))")
            recomputeDerivedState() // members may still have changed
            return
        }

        let allMembers = memberEntries.map { $0.member }
        let parsed = csv.parseActivitiesPreservingRows(csvString: snapshot.csv, teamMembers: allMembers)
        remoteBase = parsed.activities
        remotePassthrough = parsed.passthroughRows
        remoteGeneration = generation
        remoteAppliedOperationIds = snapshot.version?.appliedOperationIds ?? []
        hasRemoteBase = true

        if !parsed.passthroughRows.isEmpty {
            print("ℹ️ Preserving \(parsed.passthroughRows.count) activity row(s) this client cannot display")
        }

        recomputeDerivedState()
    }

    /// Rebuilds `activities` / `teams` = remote base + pending operations.
    @MainActor
    private func recomputeDerivedState() {
        let merged = ActivityRebaser.rebase(
            pendingOperations,
            onto: remoteBase,
            alreadyApplied: Set(remoteAppliedOperationIds)
        ).activities

        let grouped = Dictionary(grouping: memberEntries) { $0.teamName }
        teams = grouped.map { name, memberData in
            let teamMembers = memberData.map { $0.member }
            let memberIds = Set(teamMembers.map(\.id))
            let managerEmail = memberData.first?.managerEmail // All members in same team share a manager
            let teamActivities = merged.filter { memberIds.contains($0.assignedMember.id) }
            let id = teamIdsByName[name] ?? UUID()
            teamIdsByName[name] = id
            return Team(id: id, name: name, members: teamMembers, activities: teamActivities, managerEmail: managerEmail)
        }.sorted { $0.name < $1.name }

        activities = merged

        NotificationCenter.default.post(name: Self.dataChangedNotification, object: nil)
    }

    // MARK: - Seeding (tests & previews)

    /// Replaces all state with `teams` as if it had just been loaded from the server,
    /// discarding pending operations. For tests and previews only.
    @MainActor
    func seed(teams seededTeams: [Team], generation: Int64? = nil) {
        memberEntries = seededTeams.flatMap { team in
            team.members.map { TeamMemberEntry(teamName: team.name, member: $0, managerEmail: team.managerEmail) }
        }
        teamIdsByName = Dictionary(seededTeams.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        remoteBase = seededTeams.flatMap { $0.activities }
        remotePassthrough = []
        remoteGeneration = generation
        remoteAppliedOperationIds = []
        hasRemoteBase = generation != nil
        pendingOperations = []
        operationStore.save([])
        commitCallbacks = [:]
        rejectedOperations = []
        syncState = .idle
        recomputeDerivedState()
    }

    private var isFailed: Bool {
        if case .failed = syncState { return true }
        return false
    }
}
