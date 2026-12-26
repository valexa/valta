//
//  ActivityDetailPopover.swift
//  Shared
//
//  Context menu content showing activity details, dates, and running time.
//
//  Created by vlad on 2025-12-15.
//

import SwiftUI

// MARK: - Activity Detail Popover View

/// Click-to-inspect popover showing full selectable description, timeline, and durations
struct ActivityDetailPopoverView: View {
    @Environment(\.theme) private var theme
    let activity: Activity

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.base) {
            HStack(spacing: AppSpacing.sm) {
                PriorityBadge(priority: activity.priority)
                Text(activity.name)
                    .font(AppFont.bodyPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !activity.description.isEmpty {
                Text(activity.description)
                    .font(AppFont.bodyStandard)
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                detailRow(icon: AppSymbols.calendar, label: "Created", value: activity.createdAt.formatted(date: .abbreviated, time: .shortened))
                detailRow(icon: AppSymbols.clock, label: "Deadline", value: activity.deadline.formatted(date: .abbreviated, time: .shortened))
                if let startedAt = activity.startedAt {
                    detailRow(icon: AppSymbols.play, label: "Started", value: startedAt.formatted(date: .abbreviated, time: .shortened))
                }
                if let completedAt = activity.completedAt {
                    detailRow(icon: AppSymbols.checkmark, label: "Completed", value: completedAt.formatted(date: .abbreviated, time: .shortened))
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                detailRow(icon: AppSymbols.timer, label: statusDurationLabel, value: activity.timeCalculator.currentStatusDurationFormatted)
                if activity.status != .completed && activity.status != .canceled {
                    let projectedOutcome = activity.calculateOutcome(completionDate: Date())
                    HStack(spacing: AppSpacing.xs) {
                        Image(symbol: projectedOutcome.icon)
                            .foregroundColor(projectedOutcome.color(using: theme))
                            .frame(width: 16)
                        Text("If completed now:")
                            .font(AppFont.caption)
                            .foregroundColor(.secondary)
                        Text(projectedOutcome.rawValue)
                            .font(AppFont.captionSemibold)
                            .foregroundColor(projectedOutcome.color(using: theme))
                    }
                }
            }
        }
        .padding(AppSpacing.xl)
        .frame(minWidth: 280, maxWidth: 360)
    }

    private func detailRow(icon: String, label: String, value: String) -> some View {
        HStack(spacing: AppSpacing.xs) {
            Image(symbol: icon)
                .font(AppFont.caption)
                .foregroundColor(.secondary)
                .frame(width: 16)
            Text("\(label):")
                .font(AppFont.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(AppFont.captionMedium)
        }
    }

    private var statusDurationLabel: String {
        switch activity.status {
        case .teamMemberPending: return "Waiting"
        case .running: return "Running"
        case .managerPending: return "Awaiting Approval"
        case .completed: return "Total Time"
        case .canceled: return "Duration"
        }
    }
}

// MARK: - Activity Detail Context Menu

/// Context menu content for ActivityRow showing all activity details and dates
struct ActivityDetailContextMenu: View {
    let activity: Activity

    var body: some View {
        Group {
            // Dates Section
            Section("Timeline") {
                Label {
                    Text("Created: \(activity.createdAt.formatted(date: .abbreviated, time: .shortened))")
                } icon: {
                    Image(symbol: AppSymbols.calendar)
                }

                Label {
                    Text("Deadline: \(activity.deadline.formatted(date: .abbreviated, time: .shortened))")
                } icon: {
                    Image(symbol: AppSymbols.clock)
                }

                if let startedAt = activity.startedAt {
                    Label {
                        Text("Started: \(startedAt.formatted(date: .abbreviated, time: .shortened))")
                    } icon: {
                        Image(symbol: AppSymbols.play)
                    }
                }

                if let completedAt = activity.completedAt {
                    Label {
                        Text("Completed: \(completedAt.formatted(date: .abbreviated, time: .shortened))")
                    } icon: {
                        Image(symbol: AppSymbols.checkmark)
                    }
                }
            }

            Divider()

            Section("Durations") {
                Label {
                    Text("\(statusDurationLabel): \(activity.timeCalculator.currentStatusDurationFormatted)")
                } icon: {
                    Image(symbol: AppSymbols.timer)
                }

                // Outcome projection for non-completed activities
                if activity.status != .completed && activity.status != .canceled {
                    let projectedOutcome = activity.calculateOutcome(completionDate: Date())
                    Label {
                        Text("If completed now: \(projectedOutcome.rawValue)")
                    } icon: {
                        Image(symbol: projectedOutcome.icon)
                    }
                }
            }
        }
    }

    private var statusDurationLabel: String {
        switch activity.status {
        case .teamMemberPending:
            return "Waiting"
        case .running:
            return "Running"
        case .managerPending:
            return "Awaiting Approval"
        case .completed:
            return "Total Time"
        case .canceled:
            return "Duration"
        }
    }
}

// MARK: - Preview

#Preview("Context Menu Demo") {
    VStack(spacing: 8) {
        Text("Right-click any row for context menu")
            .font(.caption)
            .foregroundColor(.secondary)

        // Running activity
        ActivityRow(activity: .mock, showAssignee: true)
            .contextMenu {
                ActivityDetailContextMenu(activity: .mock)
            }

        // Pending activity
        ActivityRow(activity: Activity.mockActivities[2])
            .contextMenu {
                ActivityDetailContextMenu(activity: Activity.mockActivities[2])
            }

        // Completed activity
        ActivityRow(activity: Activity.mockActivities[4])
            .contextMenu {
                ActivityDetailContextMenu(activity: Activity.mockActivities[4])
            }
    }
    .padding()
    .frame(width: 600, height: 300)
}

#Preview("Menu Content") {
    VStack {
        ActivityDetailContextMenu(activity: .mock)
    }
    .padding()
    .frame(width: 300, height: 400)
}
