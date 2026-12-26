//
//  SharedFilterMenus.swift
//  Shared
//
//  reusable filter menu components used in both Manager and Member apps.
//  Encapsulates the Menu, Picker/Button logic, and consistent visual styling.
//
//  Created by vlad on 2025-12-06.
//

import SwiftUI

// MARK: - Status Filter Menu

struct StatusFilterMenu: View {
    @Binding var selection: ActivityStatus?

    var body: some View {
        Menu {
            Picker("Status", selection: $selection) {
                Text("All Statuses").tag(ActivityStatus?.none)

                Divider()

                ForEach(ActivityStatus.allCases, id: \.self) { status in
                    Label(status.rawValue, systemImage: status.icon)
                        .tag(ActivityStatus?.some(status))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: AppSpacing.xxs) {
                Image(symbol: AppSymbols.filter)
                Text(selection?.rawValue ?? "Status")
                    .lineLimit(1)
                    .fixedSize()
                Image(symbol: AppSymbols.chevronDown)
                    .font(.caption2)
            }
            .foregroundColor(selection != nil ? .accentColor : .primary)
        }
        .accessibilityLabel("Filter by status: \(selection?.rawValue ?? "All")")
    }
}

// MARK: - Priority Filter Menu

struct PriorityFilterMenu: View {
    @Binding var selection: ActivityPriority?

    var body: some View {
        Menu {
            Picker("Priority", selection: $selection) {
                Text("All Priorities").tag(ActivityPriority?.none)

                Divider()

                ForEach(ActivityPriority.allCases, id: \.self) { priority in
                    Label(priority.displayName, systemImage: priority.icon)
                        .tag(ActivityPriority?.some(priority))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: AppSpacing.xxs) {
                Image(symbol: AppSymbols.flagBadge)
                Text(selection?.shortName ?? "Priority")
                Image(symbol: AppSymbols.chevronDown)
                    .font(.caption2)
            }
            .foregroundColor(selection != nil ? .accentColor : .primary)
        }
        .accessibilityLabel("Filter by priority: \(selection?.displayName ?? "All")")
    }
}

// MARK: - Outcome Filter Menu

struct OutcomeFilterMenu: View {
    @Binding var selection: ActivityOutcome?

    var body: some View {
        Menu {
            Picker("Outcome", selection: $selection) {
                Text("All Outcomes").tag(ActivityOutcome?.none)

                Divider()

                ForEach(ActivityOutcome.allCases, id: \.self) { outcome in
                    Label(outcome.rawValue, systemImage: outcome.icon)
                        .tag(ActivityOutcome?.some(outcome))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: AppSpacing.xxs) {
                Image(symbol: AppSymbols.outcome)
                Text(selection?.rawValue ?? "Outcome")
                Image(symbol: AppSymbols.chevronDown)
                    .font(.caption2)
            }
            .foregroundColor(selection != nil ? .accentColor : .primary)
        }
        .accessibilityLabel("Filter by outcome: \(selection?.rawValue ?? "All")")
    }
}

// MARK: - Preview

#Preview {
    HStack {
        StatusFilterMenu(selection: .constant(nil))
        PriorityFilterMenu(selection: .constant(nil))
        OutcomeFilterMenu(selection: .constant(nil))
    }
    .padding()
}

// MARK: - Shared Filter Bar

struct SharedFilterBar: ToolbarContent {
    @Bindable var filterState: ActivityFilterState

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Picker("Scope", selection: $filterState.showOnlyMine) {
                Text("All").tag(false)
                Text("Mine").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 100)
            .accessibilityLabel("Filter scope")
        }

        ToolbarItem(placement: .automatic) {
            StatusFilterMenu(selection: $filterState.statusFilter)
        }

        ToolbarItem(placement: .automatic) {
            PriorityFilterMenu(selection: $filterState.priorityFilter)
        }

        ToolbarItem(placement: .automatic) {
            OutcomeFilterMenu(selection: $filterState.outcomeFilter)
        }

        ToolbarItem(placement: .automatic) {
            if filterState.hasActiveFilters {
                Button(action: {
                    withAnimation {
                        filterState.reset()
                    }
                }) {
                    Image(symbol: AppSymbols.xmarkCircleFill)
                        .foregroundColor(.secondary)
                }
                .help("Clear all filters")
                .accessibilityLabel("Clear all filters")
            } else {
                Spacer()
            }
        }
    }
}
