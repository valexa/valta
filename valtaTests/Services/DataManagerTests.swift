//
//  DataManagerTests.swift
//  valtaTests
//
//  Unit tests for DataManager using dependency injection.
//  Tests loading, saving, and error handling with mock dependencies.
//
//  Created by vlad on 2025-12-18.
//

import Testing
import Foundation
@testable import valta

@Suite("DataManager Tests")
@MainActor
struct DataManagerTests {

    // MARK: - Test Setup

    /// Creates a DataManager with mock dependencies
    func makeDataManager() -> (DataManager, MockStorageProvider, MockCSVParsing) {
        let mockStorage = MockStorageProvider()
        let mockCSV = MockCSVParsing()

        // Configure mock storage to return empty CSV on missing data
        mockStorage.returnEmptyCSVOnMissingData = true

        let storageService = StorageService(provider: mockStorage)
        let dataManager = DataManager(storage: storageService, csv: mockCSV, autoFlush: false)
        dataManager.conflictBackoff = { _ in await Task.yield() }
        return (dataManager, mockStorage, mockCSV)
    }

    // MARK: - Load Data Tests

    @Test("loadData calls CSV parsing")
    func testLoadDataCallsCSVParsing() async {
        let (dataManager, mockStorage, mockCSV) = makeDataManager()

        // Setup: Store CSV data
        mockStorage.storedData["teams.csv"] = Data("name,team,email\nAlice,Team A,alice@test.com\n".utf8)
        mockStorage.storedData["activities.csv"] = Data("id,name,description\n".utf8)

        // Exercise
        await dataManager.loadData()

        // Verify: CSV parsing was called
        #expect(mockCSV.parseTeamsCalled)
        #expect(mockCSV.parseActivitiesCalled)
    }

    @Test("loadData populates teams from CSV")
    func testLoadDataPopulatesTeams() async {
        let (dataManager, mockStorage, mockCSV) = makeDataManager()

        // Setup: Configure mock CSV to return team entries
        let member = TestDataFactory.makeMember(name: "Alice")
        let teamEntry = TeamMemberEntry(teamName: "Engineering", member: member, managerEmail: "manager@test.com")
        mockCSV.stubbedTeamMembers = [teamEntry]

        // Need to set storage data to avoid file not found error
        mockStorage.storedData["teams.csv"] = Data("data".utf8)
        mockStorage.storedData["activities.csv"] = Data("data".utf8)

        // Exercise
        await dataManager.loadData()

        // Verify: Teams populated
        #expect(dataManager.teams.count == 1)
        #expect(dataManager.teams.first?.name == "Engineering")
        #expect(dataManager.teams.first?.members.first?.name == "Alice")
    }

    @Test("loadData assigns activities to correct teams")
    func testLoadDataAssignsActivitiesToTeams() async {
        let (dataManager, mockStorage, mockCSV) = makeDataManager()

        // Setup: Member and activity
        let member = TestDataFactory.makeMember(name: "Bob")
        let activity = TestDataFactory.makeActivity(name: "Review PR", assignedMember: member)

        mockCSV.stubbedTeamMembers = [TeamMemberEntry(teamName: "Backend", member: member, managerEmail: nil)]
        mockCSV.stubbedActivities = [activity]

        mockStorage.storedData["teams.csv"] = Data("data".utf8)
        mockStorage.storedData["activities.csv"] = Data("data".utf8)

        // Exercise
        await dataManager.loadData()

        // Verify: Activity assigned to team
        #expect(dataManager.teams.first?.activities.count == 1)
        #expect(dataManager.teams.first?.activities.first?.name == "Review PR")
    }

    @Test("loadData handles storage error gracefully")
    func testLoadDataHandlesStorageError() async {
        let (dataManager, mockStorage, _) = makeDataManager()

        // Setup: Force download failure
        mockStorage.shouldFailDownload = true
        mockStorage.returnEmptyCSVOnMissingData = false

        // Exercise
        await dataManager.loadData()

        // Verify: Error captured, not crashed
        #expect(dataManager.errorMessage != nil)
        #expect(dataManager.teams.isEmpty)
    }

    // MARK: - Save Tests

    @Test("flush serializes and uploads queued activities")
    func testFlushSerializesActivities() async {
        let (dataManager, mockStorage, mockCSV) = makeDataManager()

        let member = TestDataFactory.makeMember(name: "Charlie")
        let team = TestDataFactory.makeTeam(name: "DevOps", members: [member])
        dataManager.seed(teams: [team])

        dataManager.createActivity(TestDataFactory.makeActivity(name: "Deploy", assignedMember: member))
        await dataManager.flush()

        // Verify: Serialization was called with the new activity
        #expect(mockCSV.serializeActivitiesCalled)
        #expect(mockCSV.lastSerializedActivities?.count == 1)
        #expect(mockCSV.lastSerializedActivities?.first?.name == "Deploy")

        // Verify: Upload was called once, and the queue is drained
        #expect(mockStorage.uploadCalls.count == 1)
        #expect(mockStorage.uploadCalls.first?.path == "activities.csv")
        #expect(!dataManager.hasPendingChanges)
        #expect(dataManager.syncState == .idle)
    }

    @Test("upload failure keeps the change queued and reports it")
    func testFlushHandlesUploadError() async {
        let (dataManager, mockStorage, _) = makeDataManager()
        mockStorage.shouldFailUpload = true

        let member = TestDataFactory.makeMember(name: "Dave")
        dataManager.seed(teams: [TestDataFactory.makeTeam(members: [member])])
        dataManager.createActivity(TestDataFactory.makeActivity(name: "Offline", assignedMember: member))

        await dataManager.flush()

        // Verify: failure is visible and nothing was dropped
        if case .failed = dataManager.syncState {} else {
            Issue.record("Expected failed sync state, got \(dataManager.syncState)")
        }
        #expect(dataManager.errorMessage != nil)
        #expect(dataManager.pendingOperations.count == 1)
        #expect(dataManager.activities.contains { $0.name == "Offline" }, "Unsaved change must stay visible")

        // Recovers once the network is back
        mockStorage.shouldFailUpload = false
        await dataManager.flush()
        #expect(!dataManager.hasPendingChanges)
        #expect(dataManager.syncState == .idle)
        #expect(mockStorage.uploadCalls.count == 1)
    }

    // MARK: - State Management Tests

    @Test("loadData sets isLoading correctly")
    func testLoadDataSetsIsLoading() async {
        let (dataManager, mockStorage, _) = makeDataManager()
        mockStorage.storedData["teams.csv"] = Data("".utf8)
        mockStorage.storedData["activities.csv"] = Data("".utf8)

        #expect(!dataManager.isLoading)

        await dataManager.loadData()

        #expect(!dataManager.isLoading) // Should be false after completion
    }

    @Test("flush sets isSyncing correctly")
    func testFlushSetsSyncing() async {
        let (dataManager, _, _) = makeDataManager()

        #expect(!dataManager.isSyncing)

        await dataManager.flush()

        #expect(!dataManager.isSyncing) // Should be false after completion
    }
}

// MARK: - Concurrency / Conflict Tests

/// Simulates several clients (manager + team members) sharing one activities.csv on a
/// mock server that enforces the same generation compare-and-swap as storage.rules.
@Suite("DataManager Concurrent Writes")
@MainActor
struct DataManagerConcurrencyTests {

    let server = MockStorageProvider()
    let csv = CSVService()

    static let teamsCSV = """
    name,team,email,manager
    Alice,Eng,alice@example.com,boss@example.com
    Bob,Eng,bob@example.com,boss@example.com
    """

    init() {
        server.storedData["teams.csv"] = Data(Self.teamsCSV.utf8)
    }

    // MARK: Helpers

    var members: [TeamMember] {
        csv.parseTeams(csvString: Self.teamsCSV).map(\.member)
    }

    func member(_ name: String) -> TeamMember {
        members.first { $0.name == name }!
    }

    func client(store: PendingOperationStore = InMemoryPendingOperationStore()) -> DataManager {
        let manager = DataManager(
            storage: StorageService(provider: server),
            csv: csv,
            operationStore: store,
            autoFlush: false
        )
        manager.conflictBackoff = { _ in await Task.yield() }
        return manager
    }

    func seedRemote(_ activities: [Activity], passthrough: [[String]] = []) {
        server.storedData["activities.csv"] = Data(csv.serializeActivities(activities, passthroughRows: passthrough).utf8)
    }

    var remote: [Activity] {
        csv.parseActivities(csvString: server.string(at: "activities.csv") ?? "", teamMembers: members)
    }

    func remoteActivity(_ id: UUID) -> Activity? {
        remote.first { $0.id == id }
    }

    func activity(_ name: String, for member: TeamMember, status: ActivityStatus = .teamMemberPending) -> Activity {
        Activity(
            name: name,
            description: "desc",
            assignedMember: member,
            priority: .p2,
            status: status,
            createdAt: TestDataFactory.baseDate,
            deadline: TestDataFactory.baseDate.addingTimeInterval(3600),
            startedAt: status == .running ? TestDataFactory.baseDate : nil,
            managerEmail: "boss@example.com"
        )
    }

    // MARK: A / B — create while someone else saves

    @Test("Manager creating while a member completes: both changes persist")
    func testCreateWhileOtherClientSaves() async {
        let existing = activity("Existing", for: member("Bob"), status: .running)
        seedRemote([existing])

        let manager = client()
        let bob = client()
        await manager.loadData()
        await bob.loadData()

        let newActivity = activity("New from manager", for: member("Alice"))
        manager.createActivity(newActivity)
        bob.updateActivity(existing, mutation: {
            $0.status = .managerPending
            $0.completedAt = TestDataFactory.baseDate.addingTimeInterval(600)
        })

        async let managerSave: Void = manager.flush()
        async let bobSave: Void = bob.flush()
        _ = await (managerSave, bobSave)

        #expect(remoteActivity(newActivity.id) != nil, "Created activity was lost")
        #expect(remoteActivity(existing.id)?.status == .managerPending, "Concurrent completion was lost")
        #expect(manager.rejectedOperations.isEmpty && bob.rejectedOperations.isEmpty)
        #expect(!manager.hasPendingChanges && !bob.hasPendingChanges)

        // Both clients converge after a refresh
        await manager.loadData()
        await bob.loadData()
        #expect(manager.activities.count == 2)
        #expect(bob.activities.count == 2)
    }

    @Test("A remote change made after our last read is never blindly overwritten")
    func testNoBlindOverwriteOfNewerRemote() async {
        let first = activity("First", for: member("Alice"))
        seedRemote([first])

        let client = client()
        await client.loadData()

        // Someone else writes after our read (we have no pending changes at that moment)
        let external = activity("External", for: member("Bob"))
        seedRemote([first, external])

        let mine = activity("Mine", for: member("Alice"))
        client.createActivity(mine)
        await client.flush()

        #expect(remoteActivity(external.id) != nil, "Newer remote change was overwritten")
        #expect(remoteActivity(mine.id) != nil)
        #expect(server.conflictCount == 1, "Stale write should have been rejected once, then rebased")
    }

    // MARK: C — own rapid changes

    @Test("Rapid successive changes by the same user are all saved in order")
    func testRapidSelfChanges() async {
        let target = activity("Task", for: member("Alice"))
        seedRemote([target])
        server.latency = 1_000_000...3_000_000 // 1-3 ms per call

        let alice = client()
        await alice.loadData()

        // Start…
        alice.updateActivity(target) {
            $0.status = .running
            $0.startedAt = TestDataFactory.baseDate.addingTimeInterval(60)
        }
        let firstSave = Task { @MainActor in await alice.flush() }
        await Task.yield() // first save is now in flight (suspended on network latency)
        #expect(alice.isSyncing)

        // …then request review straight away, while the first save is still uploading
        let started = alice.activities.first { $0.id == target.id }!
        #expect(started.status == .running, "Optimistic local state")
        alice.updateActivity(started) {
            $0.status = .managerPending
            $0.completedAt = TestDataFactory.baseDate.addingTimeInterval(120)
        }

        await alice.flush() // waits for the in-flight save and the follow-up pass
        await firstSave.value

        #expect(!alice.hasPendingChanges)
        #expect(alice.rejectedOperations.isEmpty)
        #expect(remoteActivity(target.id)?.status == .managerPending)
        #expect(remoteActivity(target.id)?.startedAt != nil, "First change was overwritten by the second")
        #expect(server.conflictCount == 0, "A client must never conflict with itself")
    }

    // MARK: D — refresh vs pending/in-flight changes

    @Test("A refresh never wipes an unsaved local change")
    func testRefreshKeepsPendingChanges() async {
        let target = activity("Task", for: member("Alice"))
        seedRemote([target])

        let alice = client()
        await alice.loadData()
        alice.updateActivity(target) { $0.status = .running; $0.startedAt = TestDataFactory.baseDate }

        await alice.loadData() // periodic refresh before the save happened

        #expect(alice.activities.first { $0.id == target.id }?.status == .running)
        await alice.flush()
        #expect(remoteActivity(target.id)?.status == .running)
    }

    @Test("A slow refresh that read older data cannot roll back a newer save")
    func testStaleRefreshDoesNotRegress() async {
        let target = activity("Task", for: member("Alice"))
        seedRemote([target])

        let alice = client()
        await alice.loadData()

        // During the next refresh, after it captured the (old) generation, our save lands.
        var metadataReads = 0
        server.afterMetadataRead = { path in
            guard path == "activities.csv" else { return }
            metadataReads += 1
            if metadataReads == 2 { // the refresh's confirming read
                server.afterMetadataRead = nil
                alice.updateActivity(target) { $0.status = .running; $0.startedAt = TestDataFactory.baseDate }
                await alice.flush()
            }
        }

        await alice.loadData()

        #expect(remoteActivity(target.id)?.status == .running)
        #expect(alice.activities.first { $0.id == target.id }?.status == .running, "Stale refresh rolled back local state")
    }

    // MARK: E / F — write between read and upload

    @Test("A write landing between our read and our upload is rebased, not overwritten")
    func testWriteBetweenReadAndUpload() async {
        let target = activity("Task", for: member("Alice"))
        seedRemote([target])

        let alice = client()
        let bob = client()
        await alice.loadData()
        await bob.loadData()

        let bobsActivity = activity("Bob's", for: member("Bob"))
        server.beforeUpload = { _ in
            server.beforeUpload = nil
            // Bob saves right as Alice is uploading
            bob.createActivity(bobsActivity)
            await bob.flush()
        }

        alice.updateActivity(target) { $0.status = .running; $0.startedAt = TestDataFactory.baseDate }
        await alice.flush()

        #expect(remoteActivity(bobsActivity.id) != nil, "Bob's write was overwritten")
        #expect(remoteActivity(target.id)?.status == .running, "Alice's write was lost")
        #expect(server.conflictCount == 1)
    }

    // MARK: Preconditions

    @Test("A change based on an outdated status is rejected and reported, not applied")
    func testConflictingStatusChangeRejected() async {
        let target = activity("Task", for: member("Bob"), status: .running)
        seedRemote([target])

        let manager = client()
        let bob = client()
        await manager.loadData()
        await bob.loadData()

        var managerCommitted = false
        var bobCommitted = false

        manager.updateActivity(target, mutation: {
            $0.status = .canceled
            $0.startedAt = nil
        }, onCommit: { _ in managerCommitted = true })

        bob.updateActivity(target, mutation: {
            $0.status = .managerPending
            $0.completedAt = TestDataFactory.baseDate.addingTimeInterval(300)
        }, onCommit: { _ in bobCommitted = true })

        await manager.flush()
        await bob.flush()

        #expect(remoteActivity(target.id)?.status == .canceled)
        #expect(managerCommitted)
        #expect(!bobCommitted, "No notification may be sent for a rejected change")
        #expect(bob.rejectedOperations.count == 1)
        #expect(bob.rejectedOperations.first?.reason == .statusChanged(expected: .running, actual: .canceled))
        #expect(bob.activities.first { $0.id == target.id }?.status == .canceled, "Local state converges to the server")
        #expect(!bob.hasPendingChanges)
    }

    @Test("A retried save whose earlier upload actually landed is applied exactly once")
    func testIdempotentRetryAfterLostResponse() async {
        let target = activity("Task", for: member("Alice"))
        seedRemote([target])

        let alice = client()
        await alice.loadData()

        let created = activity("Created", for: member("Alice"))
        alice.createActivity(created)
        alice.updateActivity(target) { $0.status = .running; $0.startedAt = TestDataFactory.baseDate }

        server.loseNextUploadResponse = true
        await alice.flush()
        #expect(alice.hasPendingChanges, "Client cannot know the save landed")

        await alice.flush()

        #expect(!alice.hasPendingChanges)
        #expect(alice.rejectedOperations.isEmpty, "Own already-applied change must not be reported as conflict")
        #expect(remote.filter { $0.id == created.id }.count == 1, "Create duplicated")
        #expect(remoteActivity(target.id)?.status == .running)
    }

    // MARK: G / H — data the client must not destroy

    @Test("Rows this client cannot parse survive its writes")
    func testUnparseableRowsArePreserved() async {
        let known = activity("Known", for: member("Alice"))
        let unknownMemberRow = ["8C1B0D5E-0000-4000-8000-000000000001", "Ghost", "d", "Zed Unknown", "p1",
                                "Running", "", "2025-12-04T20:00:00Z", "2025-12-04T22:00:00Z", "", "", ""]
        let badDateRow = ["8C1B0D5E-0000-4000-8000-000000000002", "Bad date", "d", "Alice", "p1",
                          "Running", "", "not a date", "2025-12-04T22:00:00Z", "", "", ""]
        seedRemote([known], passthrough: [unknownMemberRow, badDateRow])

        let alice = client()
        await alice.loadData()
        alice.createActivity(activity("New", for: member("Alice")))
        await alice.flush()

        let parsed = csv.parseActivitiesPreservingRows(csvString: server.string(at: "activities.csv") ?? "", teamMembers: members)
        #expect(parsed.passthroughRows.contains(unknownMemberRow), "Row for unknown member was deleted")
        #expect(parsed.passthroughRows.contains(badDateRow), "Row with unparseable date was deleted")
        #expect(parsed.activities.count == 2)
    }

    @Test("An activity with a multi-line description survives save and reload")
    func testMultilineDescriptionRoundTrip() async {
        seedRemote([])
        let manager = client()
        await manager.loadData()

        var multiline = activity("Multi", for: member("Bob"))
        multiline.description = "Line one\nLine two, with comma\n\n\"quoted\" line"
        manager.createActivity(multiline)
        await manager.flush()

        let other = client()
        await other.loadData()
        #expect(other.activities.first { $0.id == multiline.id }?.description == multiline.description)

        // And a further write by another client keeps it
        other.createActivity(activity("Another", for: member("Alice")))
        await other.flush()
        #expect(remoteActivity(multiline.id)?.description == multiline.description)
    }

    // MARK: Persistence

    @Test("Unsaved changes survive an app restart")
    func testPendingOperationsPersist() async throws {
        seedRemote([])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pending-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let firstLaunch = client(store: FilePendingOperationStore(url: url))
        await firstLaunch.loadData()
        let created = activity("Unsaved", for: member("Alice"))
        firstLaunch.createActivity(created)
        // App quits before saving

        let secondLaunch = client(store: FilePendingOperationStore(url: url))
        #expect(secondLaunch.pendingOperations.count == 1)
        await secondLaunch.loadData()
        #expect(secondLaunch.activities.contains { $0.id == created.id })
        await secondLaunch.flush()
        #expect(remoteActivity(created.id) != nil)
        #expect(FilePendingOperationStore(url: url).load().isEmpty)
    }

    // MARK: Stress

    @Test("Many clients writing concurrently lose nothing")
    func testManyConcurrentClients() async {
        let shared = activity("Shared", for: member("Alice"))
        seedRemote([shared])
        server.latency = 0...2_000_000

        let clientCount = 15
        let clients = (0..<clientCount).map { _ in client() }
        for client in clients {
            await client.loadData()
        }

        var expectedIds: [UUID] = []
        for (index, client) in clients.enumerated() {
            for number in 0..<5 {
                let new = activity("C\(index)-\(number)", for: member(number.isMultiple(of: 2) ? "Alice" : "Bob"))
                expectedIds.append(new.id)
                client.createActivity(new)
                let local = client.activities.first { $0.id == new.id }!
                client.updateActivity(local) { $0.status = .running; $0.startedAt = TestDataFactory.baseDate }
            }
            // Everyone also races to start the same shared activity: exactly one may win.
            // (Distinct start times so a losing change is not mistaken for the winner's.)
            let startTime = TestDataFactory.baseDate.addingTimeInterval(TimeInterval(index + 1))
            client.updateActivity(shared) { $0.status = .running; $0.startedAt = startTime }
        }

        let tasks = clients.map { client in
            Task { @MainActor in await client.flush() }
        }
        for task in tasks { await task.value }

        // Clients that ran out of conflict retries try again (as the periodic tick would)
        for client in clients {
            var rounds = 0
            while client.hasPendingChanges && rounds < 50 {
                await client.flush()
                rounds += 1
            }
            #expect(!client.hasPendingChanges)
        }

        let final = remote
        for id in expectedIds {
            #expect(final.first { $0.id == id }?.status == .running, "Activity \(id) lost or not started")
        }
        #expect(final.count == expectedIds.count + 1)
        #expect(final.first { $0.id == shared.id }?.status == .running)

        let rejected = clients.flatMap(\.rejectedOperations)
        #expect(rejected.count == clientCount - 1, "Exactly one client should win the shared start")
        #expect(rejected.allSatisfy { $0.activityId == shared.id })
    }
}

// MARK: - Review fixes: lost responses, permission errors, refresh coalescing, notifications

/// Records the notifications DataManager asks to send.
@MainActor
final class RecordingCommitNotifier: CommitNotifying {
    private(set) var sent: [(notification: CommitNotification, activity: Activity)] = []

    func send(_ notification: CommitNotification, for activity: Activity, managerName: String) {
        sent.append((notification, activity))
    }
}

extension DataManagerConcurrencyTests {

    @Test("A retry after a lost response never undoes a newer change that restored the old status")
    func testLostResponseRetryDoesNotUndoNewerChange() async {
        let target = activity("Review me", for: member("Bob"), status: .running)
        seedRemote([target])

        let bob = client()
        let notifier = RecordingCommitNotifier()
        bob.commitNotifier = notifier
        let manager = client()
        await bob.loadData()

        // Bob requests review; the upload lands but the response is lost.
        bob.updateActivity(target, notification: .completionRequested) {
            $0.status = .managerPending
            $0.completedAt = TestDataFactory.baseDate.addingTimeInterval(600)
        }
        server.loseNextUploadResponse = true
        await bob.flush()
        #expect(bob.hasPendingChanges)
        #expect(remoteActivity(target.id)?.status == .managerPending)

        // The manager sends it back: status returns to `running`, which is exactly what
        // Bob's queued change expects to find.
        await manager.loadData()
        let pending = manager.activities.findActivity(byId: target.id)!
        manager.updateActivity(pending) {
            $0.status = .running
            $0.completedAt = nil
            $0.outcome = nil
        }
        await manager.flush()
        #expect(remoteActivity(target.id)?.status == .running)

        await bob.flush()

        #expect(remoteActivity(target.id)?.status == .running, "Bob's retry re-applied his old change over the manager's rejection")
        #expect(!bob.hasPendingChanges)
        #expect(bob.rejectedOperations.isEmpty, "Bob's change was saved; it must not be reported as rejected")
        #expect(notifier.sent.map { $0.notification } == [.completionRequested], "The saved request must notify the manager exactly once")
    }

    @Test("A change that was saved is not reported as 'not saved' when someone changed it afterwards")
    func testLostResponseThenOtherChangeIsNotReportedAsRejected() async {
        let target = activity("Task", for: member("Alice"))
        seedRemote([target])

        let alice = client()
        let notifier = RecordingCommitNotifier()
        alice.commitNotifier = notifier
        let manager = client()
        await alice.loadData()

        alice.updateActivity(target, notification: .activityStarted) {
            $0.status = .running
            $0.startedAt = TestDataFactory.baseDate
        }
        server.loseNextUploadResponse = true
        await alice.flush()

        // The manager pauses it before Alice retries.
        await manager.loadData()
        let running = manager.activities.findActivity(byId: target.id)!
        manager.updateActivity(running) {
            $0.status = .teamMemberPending
            $0.startedAt = nil
        }
        await manager.flush()

        await alice.flush()

        #expect(alice.rejectedOperations.isEmpty)
        #expect(!alice.hasPendingChanges)
        #expect(remoteActivity(target.id)?.status == .teamMemberPending, "The manager's later pause must stand")
        #expect(notifier.sent.map { $0.notification } == [.activityStarted])
    }

    @Test("A real permission refusal is reported at once, not retried as a conflict")
    func testPermissionDeniedIsNotRetriedAsConflict() async {
        seedRemote([activity("Existing", for: member("Alice"))])

        let alice = client()
        await alice.loadData()

        var uploadAttempts = 0
        server.beforeUpload = { _ in uploadAttempts += 1 }
        server.denyWrites = true

        alice.createActivity(activity("New", for: member("Alice")))
        await alice.flush()

        #expect(uploadAttempts == 1, "Permission errors must not loop through conflict retries")
        #expect(server.conflictCount == 0)
        #expect(alice.hasPendingChanges, "The change must stay queued for a later retry")
        guard case .failed(let message) = alice.syncState else {
            Issue.record("Expected a failed sync state, got \(alice.syncState)")
            return
        }
        #expect(message.contains("permission denied"))
    }

    @Test("A refresh requested while one is running is not dropped")
    func testRefreshRequestedMidRefreshRunsAgain() async {
        let original = activity("Original", for: member("Alice"))
        seedRemote([original])

        let alice = client()
        let other = activity("Added by someone else", for: member("Bob"))

        var activitiesMetadataReads = 0
        server.afterMetadataRead = { path in
            guard path == "activities.csv" else { return }
            activitiesMetadataReads += 1
            // After the in-flight refresh has confirmed its (old) snapshot, someone writes
            // and a push asks for a refresh.
            if activitiesMetadataReads == 2 {
                seedRemote([original, other])
                await alice.loadData()
            }
        }

        await alice.loadData()

        #expect(alice.activities.findActivity(byId: other.id) != nil, "The requested refresh was dropped; the UI stays stale")
    }

    @Test("A change queued before a relaunch still sends its notification when saved")
    func testNotificationSurvivesRelaunch() async {
        let target = activity("Task", for: member("Alice"))
        seedRemote([target])
        let store = InMemoryPendingOperationStore()

        // Queued but not saved before the app quits.
        let beforeQuit = client(store: store)
        await beforeQuit.loadData()
        beforeQuit.updateActivity(target, notification: .activityStarted) {
            $0.status = .running
            $0.startedAt = TestDataFactory.baseDate
        }
        #expect(beforeQuit.hasPendingChanges)

        // Relaunch: the queue is restored from disk; there are no in-memory callbacks.
        let afterRelaunch = client(store: store)
        let notifier = RecordingCommitNotifier()
        afterRelaunch.commitNotifier = notifier
        await afterRelaunch.loadData()
        await afterRelaunch.flush()

        #expect(remoteActivity(target.id)?.status == .running)
        #expect(notifier.sent.map { $0.notification } == [.activityStarted])
        #expect(notifier.sent.first?.activity.status == .running)
    }

    @Test("Each save stores the ids of the changes it contains with the file")
    func testUploadsCarryAppliedOperationLog() async {
        seedRemote([activity("Existing", for: member("Alice"))])
        let alice = client()
        await alice.loadData()

        alice.createActivity(activity("One", for: member("Alice")))
        await alice.flush()
        alice.createActivity(activity("Two", for: member("Alice")))
        await alice.flush()

        let log = server.appliedLogs["activities.csv"] ?? []
        #expect(log.count == 2, "The log must carry earlier entries forward")
        #expect(server.uploadCalls.last?.appliedOperationIds == log)
    }
}
