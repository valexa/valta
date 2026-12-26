//
//  TeamCard.swift
//  valta
//
//  A reusable card component for displaying team information with selection state.
//
//  Created by vlad on 2025-12-04.
//

import SwiftUI

struct TeamCard: View {
    let team: Team
    let isSelected: Bool
    var accentColor: Color = AppColors.TeamMember.primary
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: AppSpacing.base) {
                Image(symbol: AppSymbols.teamMembers)
                    .font(AppFont.headerLargeRegular)
                    .foregroundColor(.white.opacity(0.9))
                VStack(alignment: .leading, spacing: AppSpacing.xxs) {
                    Text(team.name)
                        .font(AppFont.bodyLargeSemibold)
                        .foregroundColor(.white)

                    Text("\(team.members.count) member\(team.members.count == 1 ? "" : "s")")
                        .font(AppFont.bodyStandard)
                        .foregroundColor(.white.opacity(0.7))
                }
                #if os(macOS)
                // Member preview avatars (capped to fit cleanly inside card width)
                HStack(spacing: -6) {
                    ForEach(Array(team.members.prefix(5))) { member in
                        MemberAvatar(member: member, size: 32)
                    }
                    if team.members.count > 5 {
                        Text("+\(team.members.count - 5)")
                            .font(AppFont.captionSemibold)
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.leading, AppSpacing.base)
                    }
                }
                #endif
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                CheckmarkButton(isSelected: isSelected)
            }
            .padding(AppSpacing.xl)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.xl)
                    .fill(isSelected ? Color.white.opacity(0.14) : (isHovered ? Color.white.opacity(0.10) : Color.white.opacity(0.06)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.xl)
                    .stroke(
                        isSelected ? accentColor : Color.white.opacity(0.15),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(AppAnimations.easeQuick) {
                isHovered = hovering
            }
        }
        .accessibilityLabel("\(team.name), \(team.members.count) members")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

}

// MARK: - Preview

#Preview {
    TeamCard(team: .mock, isSelected: false) {}
}
