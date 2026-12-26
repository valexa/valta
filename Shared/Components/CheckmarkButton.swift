//
//  CheckmarkButton.swift
//  valta
//
//  Created by vlad on 10/12/2025.
//

import SwiftUI

struct CheckmarkButton: View {
    var isSelected: Bool = true
    var placeholder: Bool = true

    var body: some View {
        if !placeholder, !isSelected {
            EmptyView()
        } else {
            button
        }
    }

    var button: some View {
        ZStack {
            if isSelected {
                Circle()
                    .fill(Color.accentColor)
                Image(symbol: AppSymbols.checkmark)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
            } else {
                Circle()
                    .stroke(Color.white.opacity(0.25), lineWidth: 1.5)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

// MARK: - Preview

#Preview {
    List {
        CheckmarkButton(isSelected: true)
            .padding()
        CheckmarkButton(isSelected: false, placeholder: false)
            .padding()
        CheckmarkButton(isSelected: false)
            .padding()
    }
}
