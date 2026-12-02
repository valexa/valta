import Sparkle
import SwiftUI
public import Combine

/// Wrapper around Sparkle's SPUStandardUpdaterController
@MainActor
public class SparkleUpdateManager: NSObject, ObservableObject, SPUUpdaterDelegate {
    public static let shared = SparkleUpdateManager()

    // We keep a strong reference to the controller
    private var updaterController: SPUStandardUpdaterController?

    @Published public var canInstallUpdates: Bool = false

    // MARK: - Required (critical) updates

    /// Display version of a critical update that must be installed before the app can be used,
    /// or `nil` when none is required. Driven by `<sparkle:criticalUpdate>` in the appcast.
    @Published public private(set) var requiredUpdateVersion: String?

    private static let requiredBuildKey = "com.valta.requiredUpdate.build"
    private static let requiredDisplayVersionKey = "com.valta.requiredUpdate.displayVersion"
    private var requiredUpdateMonitor: Task<Void, Never>?

    private override init() {
        super.init()
    }

    /// Must be called from applicationDidFinishLaunching
    public func start() {
        if updaterController == nil {
            // Initialize Sparkle
            // SPUStandardUpdaterController must be initialized on the main thread
            self.updaterController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        }
    }

    /// Trigger a check for updates user action
    public func checkForUpdates() {
        updaterController?.checkForUpdates(nil)
    }

    /// Starts watching the appcast for critical updates (team member app only).
    ///
    /// Restores a previously seen requirement first, so the app stays locked across offline
    /// launches until it is actually updated. Then probes the appcast silently (no UI) now and
    /// every `interval` seconds. Sparkle's own scheduled checks report through the same
    /// delegate callbacks, so they update the requirement too.
    public func startRequiredUpdateMonitoring(interval: TimeInterval = 3600) {
        restoreRequiredUpdate()
        guard requiredUpdateMonitor == nil else { return }

        requiredUpdateMonitor = Task { [weak self] in
            while !Task.isCancelled {
                // No-op while another update session is in progress.
                self?.updaterController?.updater.checkForUpdateInformation()
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    private static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    private func markRequiredUpdate(_ item: SUAppcastItem) {
        let defaults = UserDefaults.standard
        defaults.set(item.versionString, forKey: Self.requiredBuildKey)
        defaults.set(item.displayVersionString, forKey: Self.requiredDisplayVersionKey)
        requiredUpdateVersion = item.displayVersionString
        print("⛔️ Required update \(item.displayVersionString) (\(item.versionString)) — app locked until updated")
    }

    private func clearRequiredUpdate() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.requiredBuildKey)
        defaults.removeObject(forKey: Self.requiredDisplayVersionKey)
        requiredUpdateVersion = nil
    }

    /// Re-applies a stored requirement unless this build already satisfies it (i.e. the
    /// user has since updated).
    func restoreRequiredUpdate() {
        let defaults = UserDefaults.standard
        guard let requiredBuild = defaults.string(forKey: Self.requiredBuildKey) else { return }

        let comparison = SUStandardVersionComparator.default.compareVersion(Self.currentBuild, toVersion: requiredBuild)
        if comparison == .orderedAscending {
            requiredUpdateVersion = defaults.string(forKey: Self.requiredDisplayVersionKey) ?? requiredBuild
        } else {
            clearRequiredUpdate()
        }
    }

    public var automaticallyChecksForUpdates: Bool {
        get { return updaterController?.updater.automaticallyChecksForUpdates ?? true }
        set { updaterController?.updater.automaticallyChecksForUpdates = newValue }
    }

    /// Returns true if updates are automatically downloaded
    public var automaticallyDownloadsUpdates: Bool {
        get { return updaterController?.updater.automaticallyDownloadsUpdates ?? true }
        set { updaterController?.updater.automaticallyDownloadsUpdates = newValue }
    }

    // MARK: - SPUUpdaterDelegate

    public func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        self.canInstallUpdates = true

        // Sparkle evaluates `<sparkle:criticalUpdate sparkle:version="N"/>` against this
        // app's build, so `isCriticalUpdate` is only true when this build is below N.
        if item.isCriticalUpdate {
            markRequiredUpdate(item)
        } else {
            clearRequiredUpdate()
        }
    }

    public func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        // Up to date: nothing can be required.
        self.canInstallUpdates = false
        clearRequiredUpdate()
    }

    public func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        // Reset state after update cycle if no update was applied or if tailored behavior is needed.
        // For now, we keep it simple: if cycle finishes, we assume the immediate check is done.
        // However, standard behavior is: if found, it stays 'found' until actioned.
        // But if the user cancels, we might want to untint.
        if error != nil {
            self.canInstallUpdates = false
        }
    }
}

