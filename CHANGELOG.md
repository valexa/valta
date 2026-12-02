# Changelog

## [2026-12-02]

### v1.5 (15)

### Fixes

#### Time remaining labels
- Under a minute, labels now show a live seconds countdown ("45s left", "Due now", "Overdue by 12s") instead of "0m left" / "Overdue by 0m".
- Longer spans use compound units ("1h 59m left", "1d 23h left") instead of rounding down to "1h left" / "1d left".
- Labels, overdue styling and progress bars tick every second and always agree with each other.
- Status durations under a minute show seconds; a completion exactly on the deadline shows "0s" instead of "-0d 0h 0m".

#### Concurrent saves (data loss)
- Activities created in the Manager app could silently disappear, and concurrent saves by different people, or rapid changes by one person, could overwrite each other. All writes now go through a persisted operation queue that rebases onto the latest file and uploads with a generation compare-and-swap enforced by the new `storage.rules`.
- A change made against an outdated view (e.g. requesting review on an activity the manager just canceled) is rejected and shown to the user instead of overwriting the newer change.
- Notifications are sent only after the change is confirmed saved.
- A "Saving…" / error badge shows save state in both apps.
- Activities with multi-line descriptions are no longer corrupted and deleted.
- Rows a client cannot parse (unknown member, unparseable date, unknown status) are preserved instead of deleted; the legacy `yyyy-MM-dd HH:mm:ss Z` date format is now parsed.

#### Save reliability (review fixes)
- A save retried after a lost network response no longer undoes a newer change by someone else (for example re-sending a review request the manager had just sent back), and is no longer wrongly reported as "not saved". Each save records the changes it contains in the file's metadata.
- A real permission refusal from the server now shows as such immediately, instead of 8 retries ending in "the file is busy".
- A refresh triggered by a push notification during another refresh is no longer dropped.
- Notifications for changes made offline are sent when the change is saved after a relaunch.
- Overdue warning icons no longer add stray spacing to activity rows that are not overdue.

#### Manager activity lists
- Activity lists in the manager app are sorted newest first, so a newly created activity appears at the top instead of the bottom of long lists.

#### Required updates (team member app)
- New releases can be marked as required in the appcast (`<sparkle:criticalUpdate sparkle:version="N"/>`). Team member builds below N show a blocking "Update Required" screen until updated; the manager app is never blocked. See `.agent/workflows/required-updates.md`.

### Deployment
- Released 1.5 (15) via Sparkle as a critical update for builds below 15; manager 1.5 distributed directly.
- Notification Cloud Functions moved to 2nd gen on Node 22 (`firebase-admin` 14, `firebase-functions` 7.4); `npm audit` reports 0 vulnerabilities.
- Deployed `storage.rules` (compare-and-swap on `activities.csv`) after 1.5 shipped; verified with a live save. Builds before 1.5 can no longer save.

## [2026-01-24]

### v1.0(8)

### Features & Enhancements

#### Timeline (Migration & UI/UX)
- **Migrated Timeline**: Moved the `TimelineTab` from the Manager app to the Member app to allow team members better visibility into team activity.
- **Improved Alignment**: The timeline view is now horizontally centered when data is sparse, providing a more balanced layout on large screens.
- **Dynamic Sizing**: Removed fixed-height constraints on activity sections; they now expand to utilize all available vertical space.
- **Outcome Visualization**: Added color-coded dots in activity popovers (Green for Ahead, Blue for Just-In-Time, Red for Overrun) for immediate performance feedback.

#### Analytics & Projections
- **Monthly Analytics**: Updated analytics graphs to automatically switch to a monthly view when logs span multiple months, improving long-term trend visibility.
- **Outcome Projections**: Introduced a new "Projections" tab in the Manager app, powered by a dedicated `OutcomeProjectionService` to forecast activity finishing states.

#### Data & Infrastructure
- **Unified Filtering System**: Implemented a reusable `ActivityFilterState` and `SharedFilterBar` to provide consistent filtering (Status, Priority, Outcome, Search) across both the Log and Timeline tabs.
- **Enhanced Data Management**: Improved `CSVService` and `ActivityService` for more robust handling of activity data and outcomes.
- **Navigation Updates**: Integrated the new Timeline and Projections features into the respective app's `MainTabView` and `AppState`.

### Technical Details
- Added `ActivityFilterState` and `SharedFilterBar` reusable components.
- Added `OutcomeProjectionService.swift`.
- Added `ProjectionsTab.swift` to Manager app.
- Moved and refactored `TimelineTab.swift` to Member app.
- Updated `TeamMemberAppState` and `ManagerAppState` to support new tabs and data services.
- Updated `LogTab.swift` to utilize the new shared filtering system.
