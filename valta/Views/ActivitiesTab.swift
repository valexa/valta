//
//  ActivitiesTab.swift
//  valta
//
//  Activities tab showing the current user's assigned activities.
//  Allows starting activities and requesting completion.
//
//  Created by vlad on 2025-12-04.
//

import SwiftUI
import TipKit

// MARK: - My Activities Filter

enum MyActivitiesFilter: Equatable {
    case all
    case pending
    case running
    case outcome(ActivityOutcome)
}

struct ActivitiesTab: View {
    @Environment(TeamMemberAppState.self) private var appState
    @Environment(DataManager.self) private var dataManager
    @State private var searchText: String = ""
    @State private var statsFilter: MyActivitiesFilter?

    var filteredActivities: [Activity] {
        let activities: [Activity]

        // Determine base activities based on filter
        if let filter = statsFilter {
            switch filter {
            case .all:
                activities = appState.myActivities
            case .pending:
                activities = appState.myActivities.teamMemberPending + appState.myActivities.managerPending
            case .running:
                activities = appState.myActivities.running
            case .outcome(let outcome):
                activities = appState.myActivities.completed.filter { $0.outcome == outcome }
            }
        } else {
            activities = appState.myActivities
        }

        return activities.search(searchText)
    }

    var emptyStateMessage: String {
        if !searchText.isEmpty {
            return "No activities match \"\(searchText)\""
        }
        if let filter = statsFilter {
            switch filter {
            case .all: return "You don't have any activities assigned yet"
            case .pending: return "No pending activities"
            case .running: return "No running activities"
            case .outcome(let outcome): return "No \(outcome.rawValue.lowercased()) activities"
            }
        }
        return "You don't have any activities assigned yet"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            ActivitiesHeader(statsFilter: $statsFilter)

            Divider()

            // Content
            if filteredActivities.isEmpty {
                EmptyStateView(
                    icon: AppSymbols.checkmarkSeal,
                    title: "No Activities",
                    message: emptyStateMessage,
                    iconColor: AppColors.success
                )
            } else if statsFilter != nil || !searchText.isEmpty {
                // Filtered view - show flat list
                ScrollView {
                    LazyVStack(spacing: AppSpacing.xs) {
                        ForEach(filteredActivities) { activity in
                            ActivityRowWithSheet(activity: activity, style: styleForActivity(activity))
                        }
                    }
                    .padding()
                }
            } else {
                // Default view - show grouped sections
                ScrollView {
                    VStack(spacing: AppSpacing.xxl) {
                        // Pending activities that need to be started
                        if !appState.myActivities.teamMemberPending.isEmpty {
                            ActivitySection(
                                title: "Needs Your Attention",
                                activities: appState.myActivities.teamMemberPending,
                                style: .pending
                            )
                        }

                        // Running activities
                        if !appState.myActivities.running.isEmpty {
                            ActivitySection(
                                title: "In Progress",
                                activities: appState.myActivities.running,
                                style: .running
                            )
                        }

                        // Awaiting manager approval
                        if !appState.myActivities.managerPending.isEmpty {
                            ActivitySection(
                                title: "Awaiting Approval",
                                activities: appState.myActivities.managerPending,
                                style: .awaitingApproval
                            )
                        }

                        // Completed activities
                        if !appState.myActivities.completed.isEmpty {
                            ActivitySection(
                                title: "Completed",
                                activities: appState.myActivities.completed,
                                style: .completed
                            )
                        }

                        // Canceled activities (keeps All stat count aligned with visible sections)
                        if !appState.myActivities.canceled.isEmpty {
                            ActivitySection(
                                title: "Canceled",
                                activities: appState.myActivities.canceled,
                                style: .canceled
                            )
                        }
                    }
                    .padding()
                }
            }
        }
        .background(Color(NSColor.controlBackgroundColor))
        .searchable(text: $searchText, placement: .toolbarPrincipal, prompt: "Search activities...")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(action: { Task { await dataManager.refresh() } }) {
                    Image(symbol: AppSymbols.syncSaving)
                }
                .help("Refresh activities (⌘R)")
                .accessibilityLabel("Refresh activities")
            }
        }
        .task {
            #if os(iOS) || os(macOS) || os(visionOS)
            try? Tips.configure([
                .displayFrequency(.immediate),
                .datastoreLocation(.applicationDefault)
            ])
            #endif

        }
    }

    private func styleForActivity(_ activity: Activity) -> ActivitySectionStyle {
        switch activity.status {
        case .teamMemberPending: return .pending
        case .running: return .running
        case .managerPending: return .awaitingApproval
        case .completed: return .completed
        case .canceled: return .canceled
        }
    }
}

// MARK: - Activities Header

struct ActivitiesHeader: View {
    @Environment(TeamMemberAppState.self) private var appState
    @Environment(\.theme) private var theme

    @Binding var statsFilter: MyActivitiesFilter?
    private let avatarTip = AvatarTip()

    var body: some View {
        VStack(spacing: AppSpacing.base) {
            HStack(spacing: AppSpacing.xxl) {
                // User info
                if let member = appState.currentMember {
                    HStack(spacing: AppSpacing.base) {
                        MemberAvatarColored(member: member, size: theme.avatarSize)
                            .popoverTip(avatarTip, arrowEdge: .top)
                        VStack(alignment: .leading, spacing: AppSpacing.xxxs) {
                            Text(member.name)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }

                Spacer()

                // Stats buttons (filterable)
                HStack(spacing: AppSpacing.base) {
                    StatButton(
                        icon: AppSymbols.trayFullFill,
                        value: appState.myActivities.count,
                        label: "All",
                        color: AppColors.statTotal,
                        isSelected: statsFilter == .all
                    ) { toggleFilter(.all) }

                    StatButton(
                        icon: AppSymbols.clock,
                        value: appState.myActivities.teamMemberPending.count + appState.myActivities.managerPending.count,
                        label: "Pending",
                        color: AppColors.statusTeamMemberPending,
                        isSelected: statsFilter == .pending
                    ) { toggleFilter(.pending) }

                    StatButton(
                        icon: AppSymbols.running,
                        value: appState.myActivities.running.count,
                        label: "Running",
                        color: AppColors.statusRunning,
                        isSelected: statsFilter == .running
                    ) { toggleFilter(.running) }

                    Divider()
                        .frame(height: 30)

                    StatButton(
                        icon: AppSymbols.outcomeAhead,
                        value: appState.myActivities.completedAhead.count,
                        label: "Ahead",
                        color: AppColors.outcomeAhead,
                        isSelected: statsFilter == .outcome(.ahead)
                    ) { toggleFilter(.outcome(.ahead)) }

                    StatButton(
                        icon: AppSymbols.outcomeJIT,
                        value: appState.myActivities.completedJIT.count,
                        label: "Just In Time",
                        color: AppColors.outcomeJIT,
                        isSelected: statsFilter == .outcome(.jit)
                    ) { toggleFilter(.outcome(.jit)) }

                    StatButton(
                        icon: AppSymbols.outcomeOverrun,
                        value: appState.myActivities.completedOverrun.count,
                        label: "Overrun",
                        color: AppColors.outcomeOverrun,
                        isSelected: statsFilter == .outcome(.overrun)
                    ) { toggleFilter(.outcome(.overrun)) }
                }
            }

            // Clear filter button row
            if statsFilter != nil {
                HStack {
                    Button(action: {
                        withAnimation(AppAnimations.easeStandard) {
                            statsFilter = nil
                        }
                    }) {
                        HStack(spacing: AppSpacing.xxs) {
                            Image(symbol: AppSymbols.xmark)
                                .font(AppFont.caption)
                            Text("Clear Filter")
                                .font(AppFont.bodyStandard)
                        }
                        .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
            }
        }
        .padding()
        .background(Color(NSColor.windowBackgroundColor))
    }

    private func toggleFilter(_ filter: MyActivitiesFilter) {
        withAnimation(AppAnimations.easeStandard) {
            if statsFilter == filter {
                statsFilter = nil
            } else {
                statsFilter = filter
            }
        }
    }
}

// MARK: - Activity Section

enum ActivitySectionStyle {
    case pending, running, awaitingApproval, completed, canceled

    var headerColor: Color {
        switch self {
        case .pending: return AppColors.statusTeamMemberPending
        case .running: return AppColors.statusRunning
        case .awaitingApproval: return AppColors.statusManagerPending
        case .completed: return AppColors.statusCompleted
        case .canceled: return AppColors.statusCanceled
        }
    }
}

struct ActivitySection: View {
    let title: String
    let activities: [Activity]
    let style: ActivitySectionStyle

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack {
                Circle()
                    .fill(style.headerColor)
                    .frame(width: 6, height: 6)

                Text(title)
                    .font(AppFont.bodyStandardSemibold)
                    .foregroundColor(.secondary)

                Text("(\(activities.count))")
                    .font(AppFont.caption)
                    .foregroundColor(.secondary.opacity(0.7))
            }

            LazyVStack(spacing: 6) {
                ForEach(activities) { activity in
                    ActivityRowWithSheet(activity: activity, style: style)
                }
            }
        }
    }
}

// MARK: - Activity Row With Sheet

struct ActivityRowWithSheet: View {
    let activity: Activity
    let style: ActivitySectionStyle
    @Environment(TeamMemberAppState.self) private var appState

    @State private var showingCompletionAlert = false
    @State private var remainingWaitSeconds: Int = 0

    private var formattedRemainingWait: String {
        let minutes = remainingWaitSeconds / 60
        let seconds = remainingWaitSeconds % 60
        if minutes > 0 {
            return "\(minutes)m \(seconds)s"
        }
        return "\(seconds)s"
    }

    var body: some View {
        ActivityRow(
            activity: activity,
            showAssignee: false,
            isHighlighted: false,
            onStart: style == .pending ? { withAnimation(AppAnimations.springAction) { appState.startActivity(activity) } } : nil,
            onComplete: style == .running ? {
                if let startedAt = activity.startedAt {
                    let elapsed = Date().timeIntervalSince(startedAt)
                    if elapsed < 300 {
                        remainingWaitSeconds = max(1, Int(ceil(300 - elapsed)))
                        showingCompletionAlert = true
                        return
                    }
                }
                withAnimation(AppAnimations.springAction) { appState.requestReview(activity) }
            } : nil
        )
        .alert("Cannot Complete Yet", isPresented: $showingCompletionAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Activities require at least 5 minutes of work before completion. You can submit this activity in \(formattedRemainingWait).")
        }
    }
}

// MARK: - Preview

#Preview {
    ActivitiesTab()
        .environment({
            let state = TeamMemberAppState()
            state.currentMember = .mock
            state.hasCompletedOnboarding = true
            return state
        }())
        .frame(width: 800, height: 600)
}
