//
//  ActivityTimeLabelTests.swift
//  valtaTests
//
//  Boundary tests for time-remaining / overdue labels and duration formatting.
//

import Testing
import Foundation
@testable import valta

struct ActivityTimeLabelTests {
    let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Time Remaining Boundary Tests

    private func label(remaining: TimeInterval) -> (text: String, overdue: Bool) {
        let calculator = ActivityTimeCalculator(
            createdAt: fixedNow.addingTimeInterval(-86400 * 3),
            deadline: fixedNow.addingTimeInterval(remaining),
            status: .running
        )
        return (calculator.timeRemaining(at: fixedNow), calculator.isOverdue(at: fixedNow))
    }

    @Test(arguments: [
        // Under a minute left: live seconds countdown, rounded up (never under-reports time left)
        (0.4, "1s left"),
        (1, "1s left"),
        (1.2, "2s left"),
        (30, "30s left"),
        (59, "59s left"),
        (59.5, "1m left"),
        (60, "1m left"),
        // Compound units
        (61, "1m left"),
        (119, "1m left"),
        (120, "2m left"),
        (3599, "59m left"),
        (3600, "1h left"),
        (3660, "1h 1m left"),
        (7140, "1h 59m left"),
        (86399, "23h 59m left"),
        (86400, "1d left"),
        (90061, "1d 1h left"),
        (171_000, "1d 23h left"),
        (3 * 86400, "3d left")
    ] as [(TimeInterval, String)])
    func testTimeRemaining_Future(remaining: TimeInterval, expected: String) {
        let result = label(remaining: remaining)
        #expect(result.text == expected)
        #expect(result.overdue == false, "\(expected) must not be styled as overdue")
    }

    @Test(arguments: [
        // The deadline second itself
        (0, "Due now"),
        (0.5, "Due now"),
        // Under a minute overdue: seconds, rounded down (never over-reports lateness)
        (1, "Overdue by 1s"),
        (1.9, "Overdue by 1s"),
        (59, "Overdue by 59s"),
        (59.9, "Overdue by 59s"),
        (60, "Overdue by 1m"),
        (61, "Overdue by 1m"),
        (3599, "Overdue by 59m"),
        (3600, "Overdue by 1h"),
        (3661, "Overdue by 1h 1m"),
        (86400, "Overdue by 1d"),
        (90061, "Overdue by 1d 1h")
    ] as [(TimeInterval, String)])
    func testTimeRemaining_Overdue(overdueBy: TimeInterval, expected: String) {
        let result = label(remaining: -overdueBy)
        #expect(result.text == expected)
        #expect(result.overdue == (overdueBy > 0), "Overdue styling must agree with the label")
    }

    @Test func testTimeRemaining_CountdownAcrossDeadline() {
        let deadline = fixedNow
        let calculator = ActivityTimeCalculator(
            createdAt: fixedNow.addingTimeInterval(-3600),
            deadline: deadline,
            status: .running
        )
        let labels = [-61.0, -60, -59, -1, 0, 1, 59, 60].map {
            calculator.timeRemaining(at: deadline.addingTimeInterval($0))
        }
        #expect(labels == [
            "1m left", "1m left", "59s left", "1s left", "Due now",
            "Overdue by 1s", "Overdue by 59s", "Overdue by 1m"
        ])
    }

    @Test func testIsOverdue_FalseAtExactDeadline() {
        let calculator = ActivityTimeCalculator(
            createdAt: fixedNow.addingTimeInterval(-3600),
            deadline: fixedNow,
            status: .running
        )
        #expect(calculator.isOverdue(at: fixedNow) == false)
        #expect(calculator.isOverdue(at: fixedNow.addingTimeInterval(0.001)) == true)
    }

    @Test func testCountdownFormatter() {
        #expect(ActivityTimeCalculator.formatCountdown(0) == "0s")
        #expect(ActivityTimeCalculator.formatCountdown(-5) == "0s")
        #expect(ActivityTimeCalculator.formatCountdown(45) == "45s")
        #expect(ActivityTimeCalculator.formatCountdown(60) == "1m")
        #expect(ActivityTimeCalculator.formatCountdown(3600) == "1h")
        #expect(ActivityTimeCalculator.formatCountdown(3720) == "1h 2m")
        #expect(ActivityTimeCalculator.formatCountdown(172_800) == "2d")
        #expect(ActivityTimeCalculator.formatCountdown(183_600) == "2d 3h")
    }

    // MARK: - Completion Delta Formatting

    private func delta(completedRelativeToDeadline offset: TimeInterval) -> String? {
        let deadline = fixedNow
        return ActivityTimeCalculator(
            createdAt: fixedNow.addingTimeInterval(-86400),
            deadline: deadline,
            startedAt: fixedNow.addingTimeInterval(-3600),
            completedAt: deadline.addingTimeInterval(offset),
            status: .completed
        ).completionDeltaFormatted
    }

    @Test func testCompletionDeltaFormatted() {
        #expect(delta(completedRelativeToDeadline: 0) == "0s")
        #expect(delta(completedRelativeToDeadline: -0.5) == "0s")
        #expect(delta(completedRelativeToDeadline: -45) == "-45s")
        #expect(delta(completedRelativeToDeadline: 12) == "+12s")
        #expect(delta(completedRelativeToDeadline: -3600) == "-0d 1h 0m")
        #expect(delta(completedRelativeToDeadline: 90061) == "+1d 1h 1m")
    }

    @Test func testCurrentStatusDurationFormatted_Seconds() {
        var calculator = ActivityTimeCalculator(
            createdAt: fixedNow.addingTimeInterval(-59.9),
            deadline: fixedNow.addingTimeInterval(3600),
            status: .teamMemberPending
        )
        calculator.now = { self.fixedNow }
        #expect(calculator.currentStatusDurationFormatted == "59s")
    }
}
