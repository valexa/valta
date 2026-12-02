import Foundation
@testable import valta

// MARK: - Upload Call Record

struct UploadCall {
    let path: String
    let data: Data
    let metadata: [String: String]?
    let baseGeneration: Int64?
    let appliedOperationIds: [UUID]
}

// MARK: - Mock Storage Provider

/// In-memory stand-in for Firebase Storage that behaves like the real backend + storage.rules:
/// every write bumps a monotonic per-file generation, and uploads are compare-and-swap —
/// rejected with `StorageWriteError.conflict` unless `baseGeneration` matches the live
/// generation (`nil` / 0 = "file must not exist").
///
/// One instance can be shared by several `StorageService`/`DataManager` instances to
/// simulate a team of clients writing the same file concurrently. Every call yields (or
/// sleeps for `latency`), so concurrent clients genuinely interleave.
@MainActor
final class MockStorageProvider: StorageProvider {

    /// File contents. Assigning directly (test setup, or simulating an external writer)
    /// bumps that file's generation just like a real overwrite.
    var storedData: [String: Data] = [:] {
        didSet {
            for (path, data) in storedData where oldValue[path] != data || generations[path] == nil {
                nextGeneration += 1
                generations[path] = nextGeneration
                // An overwrite replaces the object's metadata: an external writer (or a
                // build without the log) wipes the applied-operation log.
                appliedLogs[path] = nil
            }
            for path in oldValue.keys where storedData[path] == nil {
                generations[path] = nil
                appliedLogs[path] = nil
            }
        }
    }

    private(set) var generations: [String: Int64] = [:]
    /// Applied-operation log stored with each file's current generation.
    private(set) var appliedLogs: [String: [UUID]] = [:]
    private var nextGeneration: Int64 = 1_000

    var uploadCalls: [UploadCall] = []
    /// Uploads rejected by the generation check.
    private(set) var conflictCount = 0

    // Track call counts
    var downloadCallCount = 0
    var metadataCallCount = 0

    var shouldFailDownload = false
    var shouldFailUpload = false

    /// Refuse uploads as the rules do for a genuine permission problem (file unchanged).
    var denyWrites = false

    /// Enforce compare-and-swap like storage.rules (disable to simulate the old blind PUT).
    var enforceGenerationMatch = true

    /// Per-call latency range in nanoseconds; `nil` = just yield.
    var latency: ClosedRange<UInt64>?

    /// Runs right before an upload is checked/applied — lets a test inject a concurrent
    /// write by "someone else" between our read and our write.
    var beforeUpload: ((String) async -> Void)?

    /// Runs after a metadata read has captured the generation, before returning it —
    /// lets a test make the reader's snapshot stale by the time it is applied.
    var afterMetadataRead: ((String) async -> Void)?

    /// Apply the next upload on the "server" but throw a network error to the client,
    /// as if the response was lost. Exercises idempotent retry.
    var loseNextUploadResponse = false

    /// When true, returns empty CSV headers if data not found (useful for tests needing valid initial state).
    /// When false (default), throws URLError.fileDoesNotExist if data not found (stricter test behavior).
    var returnEmptyCSVOnMissingData = false

    func generation(of path: String) -> Int64? {
        generations[path]
    }

    func string(at path: String) -> String? {
        storedData[path].flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: StorageProvider

    func downloadData(path: String, maxSize: Int64) async throws -> Data {
        await simulateLatency()
        downloadCallCount += 1

        if shouldFailDownload {
            throw URLError(.fileDoesNotExist)
        }

        guard let data = storedData[path] else {
            if returnEmptyCSVOnMissingData {
                if path.contains("teams") {
                    return Data("id,name,members,managerEmail\n".utf8)
                } else {
                    return Data((CSVService.activitiesHeader + "\n").utf8)
                }
            }
            throw URLError(.fileDoesNotExist)
        }
        return data
    }

    func uploadData(
        path: String,
        data: Data,
        metadata: [String: String]?,
        baseGeneration: Int64?,
        appliedOperationIds: [UUID]
    ) async throws -> RemoteVersion {
        await simulateLatency()
        if let beforeUpload {
            await beforeUpload(path)
        }

        if shouldFailUpload {
            throw URLError(.cannotWriteToFile)
        }

        // Check-and-write with no suspension point in between: atomic on the main actor,
        // like the server-side rule evaluation.
        if denyWrites {
            throw StorageWriteError.permissionDenied
        }
        if enforceGenerationMatch {
            let live = generations[path] ?? 0
            if (baseGeneration ?? 0) != live {
                conflictCount += 1
                throw StorageWriteError.conflict
            }
        }

        uploadCalls.append(UploadCall(
            path: path, data: data, metadata: metadata,
            baseGeneration: baseGeneration, appliedOperationIds: appliedOperationIds
        ))
        storedData[path] = data
        // A real upload always creates a new generation, even for identical bytes
        // (didSet only bumps on changed content).
        nextGeneration += 1
        generations[path] = nextGeneration
        appliedLogs[path] = appliedOperationIds.isEmpty ? nil : appliedOperationIds

        if loseNextUploadResponse {
            loseNextUploadResponse = false
            throw URLError(.networkConnectionLost)
        }
        return RemoteVersion(generation: nextGeneration, updated: Date(), appliedOperationIds: appliedOperationIds)
    }

    func fetchMetadata(path: String) async throws -> RemoteVersion? {
        await simulateLatency()
        metadataCallCount += 1
        if shouldFailDownload {
            throw URLError(.fileDoesNotExist)
        }
        let generation = generations[path]
        if let afterMetadataRead {
            await afterMetadataRead(path)
        }
        let log = appliedLogs[path] ?? []
        return generation.map { RemoteVersion(generation: $0, updated: Date(), appliedOperationIds: log) }
    }

    private func simulateLatency() async {
        if let latency {
            try? await Task.sleep(nanoseconds: UInt64.random(in: latency))
        } else {
            await Task.yield()
        }
    }
}
