//
//  RequiredUpdateGate.swift
//  Shared
//
//  Locks the app behind an "Update required" screen while a critical update is
//  available (see SparkleUpdateManager.startRequiredUpdateMonitoring).
//  Used by the team member app only. The manager app is intentionally not gated.
//
//  To require an update, mark the newest appcast item as critical for builds below N:
//      <sparkle:criticalUpdate sparkle:version="N"></sparkle:criticalUpdate>
//

import SwiftUI

struct RequiredUpdateGate<Content: View>: View {
    @ObservedObject private var updates = SparkleUpdateManager.shared
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            if let version = updates.requiredUpdateVersion {
                UpdateRequiredView(requiredVersion: version)
            } else {
                content()
            }
        }
        .task {
            updates.startRequiredUpdateMonitoring()
        }
    }
}

struct UpdateRequiredView: View {
    let requiredVersion: String

    private var currentVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: AppSpacing.xl) {
            Image(symbol: AppSymbols.updateRequired)
                .font(AppFont.iconXL)
                .foregroundStyle(Color.accentColor)

            Text("Update Required")
                .font(AppFont.headerSection)

            Text("Version \(requiredVersion) is required to keep using Valta.\nYou have version \(currentVersion).")
                .font(AppFont.bodyStandard)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            Text("Changes you haven't saved yet are kept and will be saved after the update.")
                .font(AppFont.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: AppSpacing.md) {
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.glass)

                Button("Update Now") {
                    SparkleUpdateManager.shared.checkForUpdates()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(AppSpacing.xl)
        .frame(minWidth: 400, maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
        .background(Color(NSColor.windowBackgroundColor).ignoresSafeArea())
    }
}

#Preview("Update Required") {
    UpdateRequiredView(requiredVersion: "1.6")
        .frame(width: 600, height: 400)
}
