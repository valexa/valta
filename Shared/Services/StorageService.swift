//
//  StorageService.swift
//  Shared
//
//  Handles Firebase Storage operations for CSV files.
//  Exposes provider for testing.
//  activities.csv writes are compare-and-swap on the object generation.
//
//  Created by vlad on 2025-12-04.
//

import Foundation
import Firebase
import FirebaseStorage
import Observation

// MARK: - Remote Version

/// Identifies one exact version of a remote file.
/// `generation` is the Cloud Storage object generation: it changes on every overwrite and
/// only ever increases, so it is a reliable compare-and-swap token (unlike `updated`
/// timestamps, which have one-second resolution and can collide).
struct RemoteVersion: Equatable {
    let generation: Int64
    let updated: Date
    /// Ids of the most recent operations written to the file (see `AppliedOperationLog`).
    var appliedOperationIds: [UUID] = []
}

/// Errors with meaning for the write protocol.
enum StorageWriteError: Error, Equatable {
    /// The remote file changed since the generation we based our write on
    /// (rejected by the `baseGeneration` storage rule). Re-read, rebase and retry.
    case conflict
    /// The server refused the write although the file had not changed: a real permission
    /// problem (rules, App Check, expired or revoked sign-in), not a race. Retrying
    /// immediately will not help.
    case permissionDenied
}

// MARK: - Storage Provider Protocol

protocol StorageProvider {
    func downloadData(path: String, maxSize: Int64) async throws -> Data

    /// Uploads `data`, declaring which generation the content was derived from.
    /// - Parameters:
    ///   - baseGeneration: the generation that was read before computing `data`, or `nil`
    ///     when the file did not exist. Storage rules reject the write with
    ///     `StorageWriteError.conflict` when this does not match the live generation.
    ///   - appliedOperationIds: the applied-operation log to store with the file.
    /// - Throws: `StorageWriteError.conflict` when the file changed since `baseGeneration`;
    ///   `StorageWriteError.permissionDenied` when the server refused the write otherwise.
    /// - Returns: the version created by this upload.
    func uploadData(
        path: String,
        data: Data,
        metadata: [String: String]?,
        baseGeneration: Int64?,
        appliedOperationIds: [UUID]
    ) async throws -> RemoteVersion

    /// Returns the live version of the file, or `nil` if it does not exist.
    func fetchMetadata(path: String) async throws -> RemoteVersion?
}

extension StorageProvider {
    /// Upload without an applied-operation log (files other than activities.csv).
    func uploadData(path: String, data: Data, metadata: [String: String]?, baseGeneration: Int64?) async throws -> RemoteVersion {
        try await uploadData(path: path, data: data, metadata: metadata, baseGeneration: baseGeneration, appliedOperationIds: [])
    }
}

// MARK: - Firebase Implementation

struct FirebaseStorageProvider: StorageProvider {
    /// Custom metadata key checked by `storage.rules` for compare-and-swap writes.
    static let baseGenerationKey = "baseGeneration"

    private var storage: Storage? {
        guard FirebaseApp.app() != nil else { return nil }
        return Storage.storage()
    }

    func downloadData(path: String, maxSize: Int64) async throws -> Data {
        guard let storage = storage else {
            throw URLError(.cancelled)
        }
        let ref = storage.reference().child(path)
        return try await ref.data(maxSize: maxSize)
    }

    func uploadData(
        path: String,
        data: Data,
        metadata: [String: String]?,
        baseGeneration: Int64?,
        appliedOperationIds: [UUID]
    ) async throws -> RemoteVersion {
        guard let storage = storage else {
            throw URLError(.cancelled)
        }
        let ref = storage.reference().child(path)
        let storageMetadata = StorageMetadata()
        if let contentType = metadata?["contentType"] {
            storageMetadata.contentType = contentType
        }
        if let cacheControl = metadata?["cacheControl"] {
            storageMetadata.cacheControl = cacheControl
        }
        // "0" = "I expect the file not to exist yet" (never a real generation).
        var customMetadata = [Self.baseGenerationKey: String(baseGeneration ?? 0)]
        if !appliedOperationIds.isEmpty {
            customMetadata[AppliedOperationLog.metadataKey] = AppliedOperationLog.encode(appliedOperationIds)
        }
        storageMetadata.customMetadata = customMetadata

        do {
            let result = try await ref.putDataAsync(data, metadata: storageMetadata)
            return Self.version(from: result)
        } catch {
            guard Self.isPermissionDenied(error) else { throw error }

            // The rules refuse a stale `baseGeneration` and a genuine permission problem
            // with the same error. Only call it a conflict if the file really moved on;
            // otherwise retrying in a loop would hide the actual cause.
            let live: RemoteVersion?
            do {
                live = try await fetchMetadata(path: path)
            } catch {
                throw StorageWriteError.permissionDenied
            }
            if (live?.generation ?? 0) != (baseGeneration ?? 0) {
                throw StorageWriteError.conflict
            }
            throw StorageWriteError.permissionDenied
        }
    }

    func fetchMetadata(path: String) async throws -> RemoteVersion? {
        guard let storage = storage else {
            throw URLError(.cancelled)
        }
        let ref = storage.reference().child(path)
        do {
            let metadata = try await ref.getMetadata()
            return Self.version(from: metadata)
        } catch {
            if Self.isNotFound(error) {
                return nil
            }
            throw error
        }
    }

    private static func version(from metadata: StorageMetadata) -> RemoteVersion {
        RemoteVersion(
            generation: metadata.generation,
            updated: metadata.updated ?? metadata.timeCreated ?? Date(),
            appliedOperationIds: AppliedOperationLog.decode(metadata.customMetadata?[AppliedOperationLog.metadataKey])
        )
    }

    private static func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == StorageErrorDomain && nsError.code == StorageErrorCode.unauthorized.rawValue
    }

    private static func isNotFound(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == StorageErrorDomain && nsError.code == StorageErrorCode.objectNotFound.rawValue
    }
}

// MARK: - Activities Snapshot

/// Activities CSV content together with the exact version it was read at.
struct ActivitiesSnapshot {
    let csv: String
    /// `nil` when the remote file does not exist yet.
    let version: RemoteVersion?

    var generation: Int64? { version?.generation }
}

// MARK: - Storage Service

@Observable
class StorageService {
    static let shared = StorageService()

    var provider: StorageProvider
    private let activitiesPath = "activities.csv"
    private let teamsPath = "teams.csv"

    /// Max CSV download size. Generous headroom so a growing activities log never
    /// starts failing reads (and therefore writes).
    private let maxDownloadSize: Int64 = 20 * 1024 * 1024

    /// Attempts at reading a consistent snapshot before giving up (only retried when
    /// the file changes *during* the read, which is rare).
    private let consistentReadAttempts = 5

    init(provider: StorageProvider = FirebaseStorageProvider()) {
        self.provider = provider
    }

    // MARK: - Download

    func downloadTeams() async throws -> String {
        let data = try await provider.downloadData(path: teamsPath, maxSize: maxDownloadSize)
        guard let string = String(data: data, encoding: .utf8) else {
            throw URLError(.cannotDecodeContentData)
        }
        return string
    }

    func downloadActivities() async throws -> String {
        let data = try await provider.downloadData(path: activitiesPath, maxSize: maxDownloadSize)
        guard let string = String(data: data, encoding: .utf8) else {
            throw URLError(.cannotDecodeContentData)
        }
        return string
    }

    /// Downloads activities and returns them with the generation the bytes belong to.
    ///
    /// Reads metadata → content → metadata and only accepts the result when the generation
    /// did not change in between, so the returned `version` provably describes `csv`.
    /// (Downloading first and reading metadata afterwards could pair old content with a
    /// newer generation and hide someone else's write.)
    func downloadActivitiesSnapshot() async throws -> ActivitiesSnapshot {
        var lastError: Error = URLError(.cannotLoadFromNetwork)

        for _ in 0..<consistentReadAttempts {
            guard let before = try await provider.fetchMetadata(path: activitiesPath) else {
                return ActivitiesSnapshot(csv: "", version: nil)
            }

            let csv: String
            do {
                csv = try await downloadActivities()
            } catch {
                // File may have been replaced/removed mid-read; re-check and retry.
                lastError = error
                continue
            }

            let after = try await provider.fetchMetadata(path: activitiesPath)
            if after?.generation == before.generation {
                return ActivitiesSnapshot(csv: csv, version: before)
            }
            lastError = StorageWriteError.conflict
        }

        throw lastError
    }

    // MARK: - Metadata

    /// Live version of activities.csv (`nil` if it does not exist).
    func fetchActivitiesVersion() async throws -> RemoteVersion? {
        try await provider.fetchMetadata(path: activitiesPath)
    }

    // MARK: - Upload

    /// Compare-and-swap upload of activities.csv.
    /// - Parameters:
    ///   - baseGeneration: generation the content was derived from (`nil` = file absent).
    ///   - appliedOperationIds: applied-operation log to store with the file.
    /// - Throws: `StorageWriteError.conflict` if someone else wrote in the meantime,
    ///   `StorageWriteError.permissionDenied` if the server refused the write otherwise.
    /// - Returns: the version created by this upload.
    @discardableResult
    func uploadActivities(
        _ csvString: String,
        baseGeneration: Int64?,
        appliedOperationIds: [UUID] = []
    ) async throws -> RemoteVersion {
        guard let data = csvString.data(using: .utf8) else {
            throw URLError(.cannotDecodeContentData)
        }
        return try await provider.uploadData(
            path: activitiesPath,
            data: data,
            metadata: [
                "contentType": "text/csv; charset=utf-8",
                "cacheControl": "no-cache"
            ],
            baseGeneration: baseGeneration,
            appliedOperationIds: appliedOperationIds
        )
    }
}
