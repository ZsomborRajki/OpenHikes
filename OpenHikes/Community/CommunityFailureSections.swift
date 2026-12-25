//
//  CommunityFailureSections.swift
//  OpenHikes
//
//  The two ways a community form says that a request failed:
//
//  - ``CommunityRetryableFailureSection`` where the failure is *all* there is,
//    so it carries the way to try again.
//  - ``CommunityFailureNotice`` where the form is still standing and one action
//    on it failed.
//
//  A reviewer's decisions and takedowns are ``CommunityReviewOutcome``'s.
//

import SwiftUI

/// A failure that replaced the content, with the way back.
struct CommunityRetryableFailureSection: View {
    let failure: CommunityFailure
    let identifier: String
    /// Runs the load again. The caller owns the state it resets.
    let retry: () -> Void

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(failure.localizedDescription)
                if let suggestion = failure.recoverySuggestion {
                    Text(suggestion)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("Try Again", action: retry)
            }
        }
        .accessibilityIdentifier(identifier)
    }
}

/// A failure under a form that is still usable. No retry: the button the hiker
/// pressed is still there.
struct CommunityFailureNotice: View {
    let failure: CommunityFailure
    let identifier: String

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(failure.localizedDescription)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.red)
                if let suggestion = failure.recoverySuggestion {
                    Text(suggestion)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(failure.spokenSuggestion ?? suggestion)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifier)
        }
    }
}

nonisolated extension CommunityFailure {
    /// ``recoverySuggestion`` as VoiceOver is given it, with the units in words.
    var spokenSuggestion: String? {
        guard case .notEligible(let reason) = self else { return recoverySuggestion }
        return reason.explanation(isSpoken: true)
    }
}
