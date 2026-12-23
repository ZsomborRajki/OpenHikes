//
//  CommunityOutcomeSection.swift
//  OpenHikes
//

import OpenHikesShared
import SwiftUI

/// The centered symbol, headline and sentence a Community form ends on.
///
/// `Text` and not `LocalizedStringKey`, because the mail sheets pass a sentence
/// that is already put together.
struct CommunityOutcomeSection: View {
    let symbol: String
    let tint: AnyShapeStyle
    let headline: Text
    let detail: Text
    let identifier: String
    /// How this ending feels, or `nil` for one that is *not news*: a form
    /// opened on something an earlier launch left standing.
    let moment: HapticMoment?

    /// Turned on once, when the section reaches the screen. A `Section` can
    /// appear again as it is scrolled past, and only the first time is news.
    @State private var appeared = false

    var body: some View {
        Section {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.largeTitle)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                headline
                    .font(.headline)
                detail
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifier)
        }
        .onAppear { appeared = true }
        .sensoryFeedback(trigger: appeared) { _, isShown in
            isShown ? moment?.feedback : nil
        }
    }
}
