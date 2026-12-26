//
//  ManagerAppState.swift
//  valtaManager
//
//  Observable state management for the Manager app.
//  Delegates to services for filtering, stats, and mutations.
//
//  Uses Observation framework for automatic UI updates.
//
//  Created by Vlad on 2025-12-08.
//

import SwiftUI
import Observation
import FirebaseAuth

@Observable
final class ManagerAppState: BaseAppState, ActivityDataProviding {

    // MARK: - Constants

    static let selectedTeamIdKey = "com.valtaManager.selectedTeamId"

    // MARK: - UI State

    var showingNewActivitySheet: Bool = false
    var selectedActivity: Activity?
    var selectedTeamId: UUID?

    // MARK: - Initialization

    override init() {
        super.init()
        if let saved = UserDefaults.standard.string(forKey: Self.selectedTeamIdKey),
           let uuid = UUID(uuidString: saved) {
            selectedTeamId = uuid
        }
    }

    override func onTeamsChanged() {
        super.onTeamsChanged()

        // Restore saved team onboarding if available
        if !hasCompletedOnboarding,
           let teamId = selectedTeamId,
           dataManager.teams.contains(where: { $0.id == teamId }) {
            hasCompletedOnboarding = true
        }

        // Register manager email for notifications once data is loaded
        if let managerEmail = team.managerEmail {
            Task {
                await NotificationService.shared.registerMemberEmail(managerEmail)
            }
        }
    }

    // MARK: - Data Accessors

    var team: Team {
        _ = dataVersion
        if let teamId = selectedTeamId,
           let matched = dataManager.teams.first(where: { $0.id == teamId }) {
            return matched
        }
        return dataManager.teams.first ?? Team(name: "Loading...", members: [])
    }

    func selectTeam(_ team: Team) {
        selectedTeamId = team.id
        hasCompletedOnboarding = true
        UserDefaults.standard.set(team.id.uuidString, forKey: Self.selectedTeamIdKey)

        if let managerEmail = team.managerEmail {
            Task {
                await NotificationService.shared.registerMemberEmail(managerEmail)
            }
        }
    }

    // Protocol provides: activityFilter, activityStats

    var totalActivities: Int { totalActivitiesCount }
    var pendingCount: Int { allPendingCount }

    // MARK: - Activity Actions
    //
    // Changes are applied locally at once and saved through DataManager's conflict-safe
    // queue. Notifications are stored with the queued change and sent only once it is
    // actually saved (even after a relaunch), never for a change that was rejected.

    func approveCompletion(_ activity: Activity) {
        activity.updateInBackend(notifying: .activityApproved) { mutableActivity in
            mutableActivity.status = .completed
            // Calculate outcome based on existing completion time (if set) or now
            let completionTime = mutableActivity.completedAt ?? Date()
            mutableActivity.completedAt = completionTime
            mutableActivity.outcome = mutableActivity.calculateOutcome(completionDate: completionTime)
        }
    }

    func rejectCompletion(_ activity: Activity) {
        activity.updateInBackend(notifying: .activityRejected) { mutableActivity in
            mutableActivity.status = .running
            mutableActivity.outcome = nil
            mutableActivity.completedAt = nil
        }
    }

    func completeActivity(_ activity: Activity) {
        activity.updateInBackend(notifying: .activityApproved) { mutableActivity in
            let now = Date()
            mutableActivity.status = .completed
            mutableActivity.completedAt = now
            mutableActivity.outcome = mutableActivity.calculateOutcome(completionDate: now)
        }
    }

    func cancelActivity(_ activity: Activity) {
        activity.updateInBackend { mutableActivity in
            mutableActivity.status = .canceled
            mutableActivity.startedAt = nil
            mutableActivity.completedAt = nil
            mutableActivity.outcome = nil
        }
    }

    func pauseActivity(_ activity: Activity) {
        activity.updateInBackend { mutableActivity in
            mutableActivity.status = .teamMemberPending
            mutableActivity.startedAt = nil
            mutableActivity.outcome = nil
        }
    }

    // MARK: - Team Actions

    func addActivity(_ activity: Activity) {
        // Inject manager email from team data
        var newActivity = activity
        newActivity.managerEmail = team.managerEmail

        // Shows immediately; saved through the conflict-safe queue (never lost to a
        // concurrent save by someone else, retried if offline). The assigned member is
        // notified once it is actually saved.
        dataManager.createActivity(newActivity, notification: .activityAssigned)
    }
}
