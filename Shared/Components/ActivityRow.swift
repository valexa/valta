//
//  ActivityRow.swift
//  Shared
//
//  Unified activity row component used across all tabs in both apps.
//  Displays activity details, status, time remaining/delta, and optional actions.
//
//  Created by vlad on 2025-12-04.
//

import SwiftUI
import TipKit

// MARK: - Activity Row

/// Unified activity row component used across all tabs in both apps
struct ActivityRow: View {
    @Environment(\.theme) private var theme

    let activity: Activity
    var showAssignee: Bool = false
    var isHighlighted: Bool = false
    var onStart: (() -> Void)?
    var onComplete: (() -> Void)?

    @State private var isHovered = false
    @State private var showingDetailPopover = false
    private let activityRowTip = ActivityRowTip()

    var body: some View {

        HStack(spacing: AppSpacing.md) {
            // Priority badge
            PriorityBadge(priority: activity.priority)

            // Activity name
            Text(activity.name)
                .font(AppFont.bodyStandardMedium)
                .lineLimit(1)
                .frame(minWidth: 100, alignment: .leading)

            // Assignee (optional)
            if showAssignee {
                HStack(spacing: AppSpacing.xxs) {
                    MemberAvatar(member: activity.assignedMember, size: 20)
                    Text(activity.assignedMember.name.components(separatedBy: " ").first ?? "")
                        .font(AppFont.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                .frame(width: 80, alignment: .leading)
            }

            Spacer()

            // Time remaining with progress bar, and the overdue warning (non-completed
            // activities only; both tick live)
            if activity.status != .completed && activity.status != .canceled {
                ActivityLiveClock(activity: activity) { date in
                    HStack(spacing: AppSpacing.md) {
                        TimeRemainingLabel(activity: activity, compact: true, showProgressBar: true)
                        OverdueIndicator(activity: activity, date: date)
                    }
                }
            }

            // Time delta for completed activities (shows how much ahead/overrun)
            if activity.status == .completed {
                CompletionTimeDelta(activity: activity)
            }

            // Status/Outcome badge
            if activity.status == .completed, let outcome = activity.outcome {
                OutcomeBadge(outcome: outcome)
            } else {
                StatusBadge(
                    status: activity.status,
                    outcome: activity.outcome,
                    displayColor: activity.displayColor(using: theme),
                    compact: true
                )
            }

            // Action buttons (always in view hierarchy for keyboard & VoiceOver accessibility,
            // with subtle rest opacity and full emphasis on hover — zero layout shift)
            if hasAvailableActions {
                actionButtons
                    .opacity(isHovered ? 1.0 : 0.85)
            }
        }
        .padding(.horizontal, AppSpacing.base)
        .padding(.vertical, AppSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.md)
                .fill(isHighlighted ? Color.accentColor.opacity(0.05) : Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.md)
                .stroke(isHovered ? Color.accentColor.opacity(0.3) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            showingDetailPopover.toggle()
        }
        .popover(isPresented: $showingDetailPopover, arrowEdge: .trailing) {
            ActivityDetailPopoverView(activity: activity)
        }
        .onHover { hovering in
            withAnimation(AppAnimations.easeQuick) {
                isHovered = hovering
            }
        }
        .contextMenu {
            if activity.status == .teamMemberPending, let onStart = onStart {
                Button("Start Activity", systemImage: AppSymbols.play, action: onStart)
                Divider()
            }
            if activity.status == .running, let onComplete = onComplete {
                Button("Request Completion", systemImage: AppSymbols.checkmark, action: onComplete)
                Divider()
            }
            ActivityDetailContextMenu(activity: activity)
        }
        .help(activity.description.isEmpty ? "Click for details" : activity.description)
        .popoverTip(activityRowTip, arrowEdge: .bottom)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(activity.priority.shortName), \(activity.name), \(activity.status.rawValue)")
        .accessibilityHint("Click to view full activity details")
    }

    /// Check if there are any actions that can be shown
    private var hasAvailableActions: Bool {
        (activity.status == .teamMemberPending && onStart != nil) ||
            (activity.status == .running && onComplete != nil)
    }

    @ViewBuilder
    var actionButtons: some View {
        HStack(spacing: AppSpacing.xs) {
            if activity.status == .teamMemberPending, let onStart = onStart {
                StartButton(action: onStart)
            }

            if activity.status == .running, let onComplete = onComplete {
                CompleteButton(action: onComplete)
            }
        }
    }
}

// MARK: - Completion Time Delta

/// Shows how much time ahead or overrun the activity was completed
struct CompletionTimeDelta: View {
    let activity: Activity

    private var deltaText: String {
        activity.timeCalculator.completionDeltaFormatted ?? "-"
    }

    var body: some View {
        Text(deltaText)
            .font(AppFont.captionMonospaced)
            .foregroundColor(.secondary)
    }
}

// MARK: - Preview

#Preview("States") {
    VStack(spacing: 8) {
        // Running activity
        ActivityRow(
            activity: .mock,
            showAssignee: true
        )

        // Pending activity
        ActivityRow(
            activity: Activity.mockActivities[2]
        )

        // Completed activity (ahead)
        ActivityRow(
            activity: Activity.mockActivities[4]
        )

        // Completed activity (JIT)
        ActivityRow(
            activity: Activity.mockActivities[9]
        )

        // Completed activity (overrun)
        ActivityRow(
            activity: Activity.mockActivities[10]
        )
    }
    .padding()
    .frame(width: 700)
}

#Preview("Action Buttons") {
    VStack(spacing: 12) {
        // Pending activity with Start button - hover to see
        Text("Hover to see action buttons:")
            .font(.caption)
            .foregroundColor(.secondary)

        ActivityRow(
            activity: Activity.mockActivities[2], // teamMemberPending
            onStart: { print("Start tapped") }
        )

        ActivityRow(
            activity: .mock, // running
            onComplete: { print("Done tapped") }
        )
    }
    .padding()
    .frame(width: 700)
}
