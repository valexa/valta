//
//  ActivityTimeCalculator.swift
//  Shared
//
//  Extracted time calculation logic for activities.
//  Follows Single Responsibility Principle - handles only time-related calculations.
//
//  Created by vlad on 2025-12-04.
//

import Foundation

// MARK: - Activity Time Calculator

/// Handles all time-related calculations for an activity.
/// Extracted from Activity struct following Single Responsibility Principle.
struct ActivityTimeCalculator {

    // MARK: - Properties

    let createdAt: Date
    let deadline: Date
    let startedAt: Date?
    let completedAt: Date?
    let status: ActivityStatus

    /// Current date provider for testability
    var now: () -> Date = { Date() }

    // MARK: - Initialization

    init(activity: Activity) {
        self.createdAt = activity.createdAt
        self.deadline = activity.deadline
        self.startedAt = activity.startedAt
        self.completedAt = activity.completedAt
        self.status = activity.status
    }

    init(
        createdAt: Date,
        deadline: Date,
        startedAt: Date? = nil,
        completedAt: Date? = nil,
        status: ActivityStatus
    ) {
        self.createdAt = createdAt
        self.deadline = deadline
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.status = status
    }

    // MARK: - Time Remaining

    /// Returns the time remaining until deadline as a human-readable string
    var timeRemaining: String {
        timeRemaining(at: now())
    }

    /// Time remaining label evaluated at a specific instant.
    ///
    /// - Under one minute either side of the deadline a live seconds countdown is shown
    ///   ("45s left", "Overdue by 12s"); the deadline second itself reads "Due now".
    /// - Otherwise compound units are used ("1h 59m left", "Overdue by 2d 3h").
    /// - Remaining time is rounded *up* to the second (never claims less time than is left);
    ///   overdue time is rounded *down* (never claims more overdue than it is).
    func timeRemaining(at date: Date) -> String {
        let remaining = deadline.timeIntervalSince(date)

        if remaining > 0 {
            let seconds = Int(remaining.rounded(.up))
            return "\(Self.formatCountdown(seconds)) left"
        }

        let overdueSeconds = Int((-remaining).rounded(.down))
        if overdueSeconds == 0 {
            return "Due now"
        }
        return "Overdue by \(Self.formatCountdown(overdueSeconds))"
    }

    /// Raw time interval remaining (negative if overdue)
    var timeRemainingInterval: TimeInterval {
        deadline.timeIntervalSince(now())
    }

    // MARK: - Overdue Status

    /// Whether the activity is past its deadline and not completed/canceled
    var isOverdue: Bool {
        isOverdue(at: now())
    }

    /// Overdue state evaluated at a specific instant (use the same instant as `timeRemaining(at:)`).
    func isOverdue(at date: Date) -> Bool {
        deadline < date && status != .completed && status != .canceled
    }

    // MARK: - Progress Calculations

    /// The reference start date for progress calculation.
    /// Uses `startedAt` if available, otherwise falls back to `createdAt`.
    private var progressStartDate: Date {
        startedAt ?? createdAt
    }

    /// Progress percentage (0.0 to 1.0) based on time elapsed from start to deadline.
    /// - Uses `startedAt` as reference if activity has been started
    /// - Falls back to `createdAt` for pending activities
    var timeProgress: Double {
        timeProgress(at: now())
    }

    func timeProgress(at date: Date) -> Double {
        let totalDuration = deadline.timeIntervalSince(progressStartDate)
        let elapsed = date.timeIntervalSince(progressStartDate)

        guard totalDuration > 0 else { return 1.0 }

        let progress = elapsed / totalDuration
        return min(max(progress, 0.0), 1.0)
    }

    /// Time remaining as a percentage (1.0 = full time left, 0.0 = deadline reached)
    var timeRemainingProgress: Double {
        timeRemainingProgress(at: now())
    }

    func timeRemainingProgress(at date: Date) -> Double {
        max(1.0 - timeProgress(at: date), 0.0)
    }

    // MARK: - Completion Time Delta

    /// Time difference between completion and deadline.
    /// Positive means completed before deadline (ahead), negative means after (overrun).
    var completionDelta: TimeInterval? {
        guard let completedAt = completedAt else { return nil }
        return deadline.timeIntervalSince(completedAt)
    }

    /// Formatted completion delta string (e.g., "-2d 3h 15m" for ahead, "+1d 0h 30m" for late)
    var completionDeltaFormatted: String? {
        guard let delta = completionDelta else { return nil }
        return formatDelta(delta)
    }

    // MARK: - Duration Calculations

    /// Total duration from creation to deadline (for reference)
    var totalDurationFromCreation: TimeInterval {
        deadline.timeIntervalSince(createdAt)
    }

    /// Total duration from start to deadline (used for progress calculation)
    var totalDurationFromStart: TimeInterval {
        deadline.timeIntervalSince(progressStartDate)
    }

    /// Duration from start to completion (if both exist)
    var activeDuration: TimeInterval? {
        guard let startedAt = startedAt else { return nil }
        let endDate = completedAt ?? now()
        return endDate.timeIntervalSince(startedAt)
    }

    // MARK: - Current Status Duration

    /// Duration in current status (live for running activities)
    var currentStatusDuration: TimeInterval {
        currentStatusDuration(at: now())
    }

    func currentStatusDuration(at currentDate: Date) -> TimeInterval {
        switch status {
        case .teamMemberPending:
            // Time waiting since created
            return currentDate.timeIntervalSince(createdAt)
        case .running:
            // Time since started
            guard let startedAt = startedAt else {
                return currentDate.timeIntervalSince(createdAt)
            }
            return currentDate.timeIntervalSince(startedAt)
        case .managerPending:
            // Time since started (approximates time waiting for approval)
            guard let startedAt = startedAt else {
                return currentDate.timeIntervalSince(createdAt)
            }
            return currentDate.timeIntervalSince(startedAt)
        case .completed, .canceled:
            // Final duration from start to completion
            guard let startedAt = startedAt else { return 0 }
            guard let completedAt = completedAt else {
                return currentDate.timeIntervalSince(startedAt)
            }
            return completedAt.timeIntervalSince(startedAt)
        }
    }

    /// Formatted current status duration (e.g., "2h 15m", "3d 4h")
    var currentStatusDurationFormatted: String {
        currentStatusDurationFormatted(at: now())
    }

    func currentStatusDurationFormatted(at date: Date) -> String {
        formatDuration(currentStatusDuration(at: date))
    }

    // MARK: - Formatting Helpers

    /// Formats a whole number of seconds for countdown labels.
    /// - < 60s: "45s"
    /// - < 1h: "12m"
    /// - < 1d: "1h 59m" ("1h" when minutes are zero)
    /// - ≥ 1d: "2d 3h" ("2d" when hours are zero)
    static func formatCountdown(_ totalSeconds: Int) -> String {
        let seconds = max(totalSeconds, 0)
        if seconds < 60 {
            return "\(seconds)s"
        }

        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        let minutes = (seconds % 3600) / 60

        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    private func formatDuration(_ interval: TimeInterval) -> String {
        let totalSeconds = Int(abs(interval).rounded(.down))

        if totalSeconds < 60 {
            return "\(totalSeconds)s"
        }

        let days = totalSeconds / 86400
        let hours = (totalSeconds % 86400) / 3600
        let minutes = (totalSeconds % 3600) / 60

        if days > 0 {
            return "\(days)d \(hours)h"
        } else if hours > 0 {
            return "\(hours)h \(minutes)m"
        } else {
            return "\(minutes)m"
        }
    }

    /// Formats a completion delta. Positive delta = completed before deadline ("-"),
    /// negative = after deadline ("+"). Exactly on the deadline (to the second) is "0s".
    private func formatDelta(_ delta: TimeInterval) -> String {
        let totalSeconds = Int(abs(delta).rounded(.down))

        if totalSeconds == 0 {
            return "0s"
        }

        let sign = delta > 0 ? "-" : "+"

        if totalSeconds < 60 {
            return "\(sign)\(totalSeconds)s"
        }

        let days = totalSeconds / 86400
        let hours = (totalSeconds % 86400) / 3600
        let minutes = (totalSeconds % 3600) / 60

        return "\(sign)\(days)d \(hours)h \(minutes)m"
    }
}

// MARK: - Activity Extension

extension Activity {
    /// Creates a time calculator for this activity
    var timeCalculator: ActivityTimeCalculator {
        ActivityTimeCalculator(activity: self)
    }
}
