//
//  RequiredUpdateTests.swift
//  valtaTests
//
//  The "update required" lock must survive offline launches, and lift once the app
//  is updated to (or past) the required build.
//

import Testing
import Foundation
@testable import valta

@MainActor
@Suite(.serialized)
struct RequiredUpdateTests {
    let buildKey = "com.valta.requiredUpdate.build"
    let versionKey = "com.valta.requiredUpdate.displayVersion"

    private func store(build: String, version: String) {
        UserDefaults.standard.set(build, forKey: buildKey)
        UserDefaults.standard.set(version, forKey: versionKey)
    }

    private func cleanUp() {
        UserDefaults.standard.removeObject(forKey: buildKey)
        UserDefaults.standard.removeObject(forKey: versionKey)
        SparkleUpdateManager.shared.restoreRequiredUpdate()
    }

    @Test func storedRequirementAboveCurrentBuildLocksApp() {
        defer { cleanUp() }
        store(build: "999999", version: "99.0")

        SparkleUpdateManager.shared.restoreRequiredUpdate()

        #expect(SparkleUpdateManager.shared.requiredUpdateVersion == "99.0")
    }

    @Test func storedRequirementAlreadySatisfiedIsCleared() {
        defer { cleanUp() }
        store(build: "1", version: "0.1")

        SparkleUpdateManager.shared.restoreRequiredUpdate()

        #expect(SparkleUpdateManager.shared.requiredUpdateVersion == nil)
        #expect(UserDefaults.standard.string(forKey: buildKey) == nil, "Satisfied requirement should be forgotten")
    }

    @Test func noStoredRequirementDoesNotLock() {
        cleanUp()
        #expect(SparkleUpdateManager.shared.requiredUpdateVersion == nil)
    }
}
