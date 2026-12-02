//
//  SharedComponents.swift
//  Shared
//
//  Reusable UI components shared between valtaManager and valta apps.
//  Includes badges, avatars, and common card elements.
//
//  Created by vlad on 2025-12-04.
//

import SwiftUI

// MARK: - Live Clock

/// Re-renders its content every second for activities that are still active, so countdowns
/// tick without waiting for the periodic data refresh. Completed/canceled activities are
/// static and render once.
struct ActivityLiveClock<Content: View>: View {
    let activity: Activity
    @ViewBuilder let content: (Date) -> Content

    private var isActive: Bool {
        activity.status != .completed && activity.status != .canceled
    }

    var body: some View {
        if isActive {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(context.date)
            }
        } else {
            content(Date())
        }
    }
}

// MARK: - Time Remaining Label

struct TimeRemainingLabel: View {
    let activity: Activity
    var compact: Bool = false
    var showProgressBar: Bool = false

    var body: some View {
        ActivityLiveClock(activity: activity) { date in
            TimeRemainingLabelContent(
                activity: activity,
                date: date,
                compact: compact,
                showProgressBar: showProgressBar
            )
        }
    }
}

private struct TimeRemainingLabelContent: View {
    @Environment(\.theme) private var theme

    let activity: Activity
    let date: Date
    let compact: Bool
    let showProgressBar: Bool

    var body: some View {
        // Label, colour and progress all evaluated at the same instant so they always agree.
        let isOverdue = activity.isOverdue(at: date)

        HStack(spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.xxs) {
                Image(symbol: AppSymbols.clock)
                    .font(AppFont.caption)
                Text(activity.timeRemaining(at: date))
                    .font(isOverdue ? AppFont.bodyStandardSemibold : AppFont.bodySmall)
                    .monospacedDigit()
            }
            .foregroundColor(isOverdue ? theme.destructive : .secondary)

            if showProgressBar && activity.status != .completed && activity.status != .canceled {
                TimeProgressBarContent(
                    activity: activity,
                    date: date,
                    height: compact ? 3 : 4,
                    width: compact ? 40 : 50
                )
            }
        }
    }
}

// MARK: - Overdue Indicator

/// Warning triangle shown while an active activity is past its deadline. Ticks live.
/// Warning icon shown while an activity is overdue at `date`.
///
/// Renders nothing otherwise (no placeholder), so stacks add no spacing for it. It does not
/// tick by itself: place it inside the caller's `ActivityLiveClock` so it appears the moment
/// the deadline passes.
struct OverdueIndicator: View {
    @Environment(\.theme) private var theme

    let activity: Activity
    let date: Date
    var font: Font = AppFont.caption

    var body: some View {
        if activity.isOverdue(at: date) {
            Image(symbol: AppSymbols.exclamationTriangle)
                .foregroundColor(theme.destructive)
                .font(font)
        }
    }
}

// MARK: - Time Progress Bar

struct TimeProgressBar: View {
    let activity: Activity
    var height: CGFloat = 4
    var width: CGFloat = 60

    var body: some View {
        ActivityLiveClock(activity: activity) { date in
            TimeProgressBarContent(activity: activity, date: date, height: height, width: width)
        }
    }
}

private struct TimeProgressBarContent: View {
    @Environment(\.theme) private var theme

    let activity: Activity
    let date: Date
    let height: CGFloat
    let width: CGFloat

    private var remaining: Double {
        activity.timeRemainingProgress(at: date)
    }

    private var progressColor: Color {
        if remaining <= 0 || activity.isOverdue(at: date) {
            return theme.destructive
        } else if remaining < 0.25 {
            return theme.warning  // Orange - urgent
        } else if remaining < 0.5 {
            return theme.color(for: .jit)  // Yellow - caution
        } else {
            return theme.success  // Green - good
        }
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                // Background track
                Capsule()
                    .fill(Color.secondary.opacity(0.2))

                // Progress fill
                Capsule()
                    .fill(progressColor.gradient)
                    .frame(width: max(geometry.size.width * remaining, 0))
            }
        }
        .frame(width: width, height: height)
    }
}

// MARK: - Activity Info Row

struct ActivityInfoRow: View {
    let icon: String
    let text: String
    var color: Color = .secondary

    var body: some View {
        HStack(spacing: AppSpacing.xxs) {
            Image(symbol: icon)
                .font(AppFont.caption)
            Text(text)
                .font(AppFont.bodyStandard)
        }
        .foregroundColor(color)
    }
}

// MARK: - Empty State View

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var iconColor: Color = .secondary

    var body: some View {
        VStack(spacing: AppSpacing.xl) {
            Image(symbol: icon)
                .font(AppFont.iconXL)
                .foregroundColor(iconColor)

            Text(title)
                .font(AppFont.headerSectionSemibold)

            Text(message)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Error View

struct ErrorView: View {
    var title: String = "Something went wrong"
    let message: String
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: AppSpacing.xl) {
            Image(symbol: AppSymbols.exclamationTriangle)
                .font(AppFont.iconXL)
                .foregroundColor(AppColors.destructive)
            Text(title)
                .font(.headline)
                .foregroundColor(.white)
            Text(message)
                .font(.caption)
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            Button("Retry", action: onRetry)
                .buttonStyle(.glassProminent)
        }
        .padding()
    }
}

// MARK: - Loading View

struct LoadingView: View {
    var message: String = "Loading..."

    var body: some View {
        VStack(spacing: AppSpacing.xl) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            Text(message)
                .font(.headline)
                .foregroundColor(.white.opacity(0.8))
        }
    }
}

// MARK: - Section Header

struct SectionHeader: View {
    let title: String
    var count: Int?

    var body: some View {
        HStack {
            Text(title)
                .font(AppFont.bodyStandardSemibold)
                .foregroundColor(.secondary)

            if let count = count {
                Text("(\(count))")
                    .font(AppFont.bodyStandard)
                    .foregroundColor(.secondary.opacity(0.7))
            }

            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, AppSpacing.sm)
    }
}

// MARK: - Previews

#Preview("Components") {
    VStack(spacing: 20) {
        // MemberAvatar
        HStack(spacing: 12) {
            MemberAvatar(member: .mock)
            MemberAvatar(member: .mock, size: 72)
                .disabled(true)
        }

        Divider()

        // TimeRemainingLabel & TimeProgressBar
        VStack(alignment: .leading, spacing: 8) {
            Text("TimeRemainingLabel").font(.caption).foregroundColor(.secondary)
            TimeRemainingLabel(activity: .mock, showProgressBar: true)
            TimeRemainingLabel(activity: .mock, compact: true, showProgressBar: true)
        }

        Divider()

        // ActivityInfoRow
        VStack(alignment: .leading, spacing: 8) {
            Text("ActivityInfoRow").font(.caption).foregroundColor(.secondary)
            ActivityInfoRow(icon: AppSymbols.clock, text: "2 hours remaining")
            ActivityInfoRow(icon: AppSymbols.allActivities, text: "Assigned to John", color: .blue)
        }

        Divider()

        // EmptyStateView
        VStack(alignment: .leading, spacing: 8) {
            Text("EmptyStateView").font(.caption).foregroundColor(.secondary)
            EmptyStateView(
                icon: AppSymbols.tray,
                title: "No Activities",
                message: "You have no pending activities."
            )
            .frame(height: 150)
        }

        Divider()

        // SectionHeader
        VStack(alignment: .leading, spacing: 8) {
            Text("SectionHeader").font(.caption).foregroundColor(.secondary)
            SectionHeader(title: "Pending", count: 5)
            SectionHeader(title: "Completed")
        }
    }
    .padding()
    .frame(width: 400)
}

#Preview("LoadingView") {
    ZStack {
        AppGradients.teamMemberBackground.ignoresSafeArea()
        LoadingView(message: "Loading Teams...")
    }
    .frame(width: 400, height: 300)
}

#Preview("ErrorView") {
    ZStack {
        AppGradients.managerBackground.ignoresSafeArea()
        ErrorView(title: "Error loading teams", message: "Failed to connect to server.") {}
    }
    .frame(width: 400, height: 300)
}
