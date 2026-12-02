//
//  StorageServiceTests.swift
//  valtaTests
//
//  Unit tests for StorageService
//
//  Created by vlad on 2025-12-05.
//

import Testing
import Foundation
@testable import valta

// MARK: - Tests

@MainActor
struct StorageServiceTests {
    var service: StorageService
    var mockProvider: MockStorageProvider

    init() {
        mockProvider = MockStorageProvider()
        service = StorageService(provider: mockProvider)
    }

    // MARK: - Download Tests

    @Test func testDownloadTeams_Success() async throws {
        // Given
        let csvString = "name,team,email\nVlad,Dev,vlad@example.com"
        mockProvider.storedData["teams.csv"] = csvString.data(using: .utf8)

        // When
        let result = try await service.downloadTeams()

        // Then
        #expect(result == csvString)
    }

    @Test func testDownloadTeams_Failure() async {
        // Given
        mockProvider.shouldFailDownload = true

        // When/Then
        await #expect(throws: URLError.self) {
            _ = try await service.downloadTeams()
        }
    }

    @Test func testDownloadActivities_Success() async throws {
        // Given
        let csvString = "id,name,status\n1,Test,Running"
        mockProvider.storedData["activities.csv"] = csvString.data(using: .utf8)

        // When
        let result = try await service.downloadActivities()

        // Then
        #expect(result == csvString)
    }

    // MARK: - Upload Tests

    @Test func testUploadActivities_Success() async throws {
        // Given
        let csvString = "id,name,status\n1,Test,Running"

        // When
        let version = try await service.uploadActivities(csvString, baseGeneration: nil)

        // Then
        #expect(mockProvider.uploadCalls.count == 1)
        #expect(version.generation == mockProvider.generation(of: "activities.csv"))

        if let call = mockProvider.uploadCalls.first {
            #expect(call.path == "activities.csv")
            #expect(call.metadata?["contentType"] == "text/csv; charset=utf-8")
            #expect(call.baseGeneration == nil)

            let uploadedString = String(data: call.data, encoding: .utf8)
            #expect(uploadedString == csvString)
        }
    }

    @Test func testUploadActivities_Failure() async {
        // Given
        mockProvider.shouldFailUpload = true
        let csvString = "data"

        // When/Then
        await #expect(throws: URLError.self) {
            try await service.uploadActivities(csvString, baseGeneration: nil)
        }
    }

    // MARK: - Compare-and-swap

    @Test func testUploadActivities_StaleGenerationIsRejected() async throws {
        let first = try await service.uploadActivities("v1", baseGeneration: nil)
        _ = try await service.uploadActivities("v2", baseGeneration: first.generation)

        // Writing on top of v1 again must fail: v2 would be lost
        await #expect(throws: StorageWriteError.conflict) {
            try await service.uploadActivities("v3", baseGeneration: first.generation)
        }
        #expect(mockProvider.string(at: "activities.csv") == "v2")
    }

    @Test func testUploadActivities_CreateWhenFileExistsIsRejected() async throws {
        mockProvider.storedData["activities.csv"] = Data("existing".utf8)

        await #expect(throws: StorageWriteError.conflict) {
            try await service.uploadActivities("new", baseGeneration: nil)
        }
        #expect(mockProvider.string(at: "activities.csv") == "existing")
    }

    @Test func testUploadActivities_ReturnsNewGeneration() async throws {
        let first = try await service.uploadActivities("v1", baseGeneration: nil)
        let second = try await service.uploadActivities("v1", baseGeneration: first.generation)
        #expect(second.generation > first.generation, "Every write must produce a new generation")
    }

    // MARK: - Consistent snapshot

    @Test func testSnapshot_ReturnsGenerationOfContent() async throws {
        mockProvider.storedData["activities.csv"] = Data("content".utf8)

        let snapshot = try await service.downloadActivitiesSnapshot()

        #expect(snapshot.csv == "content")
        #expect(snapshot.generation == mockProvider.generation(of: "activities.csv"))
    }

    @Test func testSnapshot_MissingFile() async throws {
        let snapshot = try await service.downloadActivitiesSnapshot()
        #expect(snapshot.csv.isEmpty)
        #expect(snapshot.version == nil)
    }

    @Test func testSnapshot_RetriesWhenFileChangesDuringRead() async throws {
        mockProvider.storedData["activities.csv"] = Data("old".utf8)

        var reads = 0
        mockProvider.afterMetadataRead = { [mockProvider] _ in
            reads += 1
            if reads == 1 {
                // Someone writes between our metadata read and our download
                mockProvider.storedData["activities.csv"] = Data("new".utf8)
            }
        }

        let snapshot = try await service.downloadActivitiesSnapshot()

        // Must never pair "new" content with the old generation (or vice versa)
        #expect(snapshot.csv == "new")
        #expect(snapshot.generation == mockProvider.generation(of: "activities.csv"))
    }
}
