//
//  SyncStatusBanner.swift
//  Shared
//
//  Surfaces save state so writes never fail silently:
//  - "Saving…" while local changes are waiting to be confirmed by the server
//  - an error line when saving failed (changes are kept and retried)
//  - an alert listing changes rejected because someone else edited first
//

import SwiftUI

struct SyncStatusBanner: View {
    @Environment(\.theme) private var theme
    @Environment(DataManager.self) private var dataManager

    var body: some View {
        Group {
            switch dataManager.syncState {
            case .failed(let message):
                failedBanner(message)
            case .saving:
                label("Saving…", symbol: AppSymbols.syncSaving, color: .secondary)
            case .idle:
                EmptyView()
            }
        }
        .animation(AppAnimations.springQuick, value: dataManager.syncState)
        .alert(
            "Some changes were not saved",
            isPresented: Binding(
                get: { !dataManager.rejectedOperations.isEmpty },
                set: { if !$0 { dataManager.dismissRejectedOperations() } }
            )
        ) {
            Button("OK") { dataManager.dismissRejectedOperations() }
        } message: {
            Text(dataManager.rejectedOperations.map(\.message).joined(separator: "\n\n"))
        }
    }

    private func failedBanner(_ message: String) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Image(symbol: AppSymbols.syncFailed)
                .font(AppFont.caption)
                .foregroundColor(theme.destructive)

            Text(message)
                .font(AppFont.caption)
                .foregroundColor(theme.destructive)
                .lineLimit(2)
                .frame(maxWidth: 320, alignment: .leading)

            Button("Retry") {
                Task { await dataManager.flush() }
            }
            .font(AppFont.captionSemibold)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.xs)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AppCornerRadius.lg))
        .overlay(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg)
                .stroke(theme.destructive.opacity(0.3), lineWidth: 1)
        )
        .padding(AppSpacing.md)
        .help(message)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private func label(_ text: String, symbol: String, color: Color) -> some View {
        HStack(spacing: AppSpacing.xs) {
            Image(symbol: symbol)
                .font(AppFont.caption)
            Text(text)
                .font(AppFont.caption)
                .lineLimit(1)
        }
        .foregroundColor(color)
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.xs)
        .background(.regularMaterial, in: Capsule())
        .padding(AppSpacing.md)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}
