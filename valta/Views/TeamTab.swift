//
//  TeamTab.swift
//  valta
//
//  Team tab displaying all running or pending activities in the user's team.
//  Provides visibility into what all team members are working on.
//
//  Created by vlad on 2025-12-04.
//

import SwiftUI

// MARK: - Team Stats Filter

enum TeamStatsFilter: Equatable {
    case all
    case pending
    case running
    case outcome(ActivityOutcome)

    var includesCompleted: Bool {
        switch self {
        case .outcome: return true
        default: return false
        }
    }
}

struct TeamTab: View {
    @Environment(TeamMemberAppState.self) private var appState
    @Environment(DataManager.self) private var dataManager
    @State private var searchText: String = ""
    @State private var statsFilter: TeamStatsFilter = .running

    var filteredActivities: [Activity] {
        let activities: [Activity]

        // Determine base activities based on filter
        switch statsFilter {
        case .all:
            activities = appState.team.activities
        case .pending:
            activities = appState.allPendingActivities
        case .running:
            activities = appState.runningActivities
        case .outcome(let outcome):
            activities = appState.completedActivities.filter { $0.outcome == outcome }
        }

        // Apply search filter (matches name, description, and member name)
        return activities.search(searchText)
    }

    var groupedActivities: [(member: TeamMember, activities: [Activity])] {
        let grouped = Dictionary(grouping: filteredActivities) { $0.assignedMember.id }

        return appState.team.members.compactMap { member in
            guard let activities = grouped[member.id], !activities.isEmpty else { return nil }
            return (member: member, activities: activities)
        }
    }

    var emptyStateMessage: String {
        if !searchText.isEmpty {
            return "No team activities match \"\(searchText)\""
        }
        switch statsFilter {
        case .all: return "No activities in your team"
        case .pending: return "No pending activities"
        case .running: return "No running activities"
        case .outcome(let outcome): return "No \(outcome.rawValue.lowercased()) activities"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            TeamTabHeader(searchText: $searchText, statsFilter: $statsFilter)

            Divider()

            // Content
            if groupedActivities.isEmpty {
                EmptyStateView(
                    icon: AppSymbols.teamMembers,
                    title: "No Team Activities",
                    message: emptyStateMessage,
                    iconColor: AppColors.statusRunning
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: AppSpacing.xxxl) {
                        ForEach(groupedActivities, id: \.member.id) { group in
                            TeamMemberSection(member: group.member, activities: group.activities)
                        }
                    }
                    .padding()
                }
            }
        }
        .background(Color(NSColor.controlBackgroundColor))
        .searchable(text: $searchText, placement: .toolbarPrincipal, prompt: "Search activities or members...")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(action: { Task { await dataManager.refresh() } }) {
                    Image(symbol: AppSymbols.syncSaving)
                }
                .help("Refresh team activities (⌘R)")
                .accessibilityLabel("Refresh team activities")
            }
        }
    }
}

// MARK: - Team Tab Header

struct TeamTabHeader: View {
    @Environment(TeamMemberAppState.self) private var appState
    @Binding var searchText: String
    @Binding var statsFilter: TeamStatsFilter

    var body: some View {
        VStack(spacing: AppSpacing.base) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Team Activities")
                        .font(AppFont.headerSection)

                    Text(appState.team.name)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                Spacer()

                // Team stats (filterable)
                HStack(spacing: AppSpacing.base) {
                    StatButton(
                        icon: AppSymbols.allActivities,
                        value: appState.team.activities.count,
                        label: "All",
                        color: AppColors.statTotal,
                        isSelected: statsFilter == .all
                    ) { toggleFilter(.all) }

                    StatButton(
                        icon: AppSymbols.clock,
                        value: appState.teamPendingCount,
                        label: "Pending",
                        color: AppColors.statusTeamMemberPending,
                        isSelected: statsFilter == .pending
                    ) { toggleFilter(.pending) }

                    StatButton(
                        icon: AppSymbols.running,
                        value: appState.teamRunningCount,
                        label: "Running",
                        color: AppColors.statusRunning,
                        isSelected: statsFilter == .running
                    ) { toggleFilter(.running) }

                    Divider()
                        .frame(height: 30)

                    StatButton(
                        icon: AppSymbols.outcomeAhead,
                        value: appState.teamAheadCount,
                        label: "Ahead",
                        color: AppColors.outcomeAhead,
                        isSelected: statsFilter == .outcome(.ahead)
                    ) { toggleFilter(.outcome(.ahead)) }

                    StatButton(
                        icon: AppSymbols.outcomeJIT,
                        value: appState.teamJITCount,
                        label: "Just In Time",
                        color: AppColors.outcomeJIT,
                        isSelected: statsFilter == .outcome(.jit)
                    ) { toggleFilter(.outcome(.jit)) }

                    StatButton(
                        icon: AppSymbols.outcomeOverrun,
                        value: appState.teamOverrunCount,
                        label: "Overrun",
                        color: AppColors.outcomeOverrun,
                        isSelected: statsFilter == .outcome(.overrun)
                    ) { toggleFilter(.outcome(.overrun)) }
                }
            }

        }
        .padding()
        .background(Color(NSColor.windowBackgroundColor))
    }

    private func toggleFilter(_ filter: TeamStatsFilter) {
        withAnimation(AppAnimations.easeStandard) {
            statsFilter = filter
        }
    }
}

// MARK: - Team Member Section

struct TeamMemberSection: View {
    let member: TeamMember
    let activities: [Activity]

    @Environment(TeamMemberAppState.self) private var appState
    @Environment(\.theme) private var theme

    @State private var isExpanded: Bool = true

    var isCurrentUser: Bool {
        appState.currentMember?.id == member.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.base) {
            // Member header
            Button(action: { withAnimation(AppAnimations.springInteractive) { isExpanded.toggle() } }) {
                HStack(spacing: AppSpacing.base) {
                    MemberAvatarColored(member: member, size: theme.avatarSize)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: AppSpacing.xs) {
                            Text(member.name)
                                .font(AppFont.bodyPrimary)

                            if isCurrentUser {
                                Text("(You)")
                                    .font(AppFont.bodyStandard)
                                    .foregroundColor(.accentColor)
                                    .padding(.horizontal, AppSpacing.xs)
                                    .padding(.vertical, AppSpacing.xxxs)
                                    .background(Color.accentColor.opacity(0.1))
                                    .cornerRadius(AppCornerRadius.xs)
                            }
                        }

                        Text("\(activities.count) activit\(activities.count == 1 ? "y" : "ies")")
                            .font(AppFont.bodyStandard)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Image(symbol: isExpanded ? AppSymbols.chevronDown : AppSymbols.chevronRight)
                        .font(AppFont.bodyStandardSemibold)
                        .foregroundColor(.secondary)
                }
            }
            .buttonStyle(.plain)

            // Activities
            if isExpanded {
                LazyVStack(spacing: AppSpacing.sm) {
                    ForEach(activities) { activity in
                        TeamActivityRow(activity: activity, isOwnActivity: isCurrentUser)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(AppSpacing.xl)
        .background(Color(NSColor.windowBackgroundColor))
        .cornerRadius(AppCornerRadius.lg)
    }
}

// MARK: - Team Activity Row (Uses Unified Component)

struct TeamActivityRow: View {
    let activity: Activity
    let isOwnActivity: Bool

    var body: some View {
        ActivityRow(
            activity: activity,
            showAssignee: false,
            isHighlighted: isOwnActivity,
            onStart: nil,
            onComplete: nil
        )
    }
}

// MARK: - Preview

#Preview {
    TeamTab()
        .environment({
            let state = TeamMemberAppState()
            state.currentMember = .mock
            state.hasCompletedOnboarding = true
            return state
        }())
        .frame(width: 900, height: 700)
}
