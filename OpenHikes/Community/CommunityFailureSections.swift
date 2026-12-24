//
//  CommunityFailureSections.swift
//  OpenHikes
//
//  The four ways a community screen says that a request failed:
//
//  - ``CommunityRetryableFailureSection`` where the failure is *all* there is,
//    so it carries the way to try again.
//  - ``CommunityFailureNotice`` where the form is still standing and one action
//    on it failed.
//  - ``SwiftUI/View/communityFailureAlert(_:failure:)`` for an action that was
//    refused, with nothing on screen to hang a notice under.
//  - ``SwiftUI/View/unlistedCleanupAlert(failure:message:)`` for a take-down
//    that happened and left something behind.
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

extension View {
    /// An alert for an action that failed, titled for what was being done, with
    /// the failure's own suggestion when it has one. Presented while `failure`
    /// holds a value.
    func communityFailureAlert(
        _ title: LocalizedStringKey,
        failure binding: Binding<CommunityFailure?>
    ) -> some View {
        alert(
            title,
            isPresented: binding.isPresent(),
            presenting: binding.wrappedValue
        ) { _ in
            Button("OK", role: .cancel) { binding.wrappedValue = nil }
        } message: { failure in
            Text(failure.recoverySuggestion ?? failure.localizedDescription)
        }
    }

    /// An alert for a take-down that took something off the list and could not
    /// delete the copy behind it.
    ///
    /// Not ``communityFailureAlert(_:failure:)``, because this take-down did
    /// happen. `message` says what happened, what is left, the failure's own
    /// suggestion, and where the retry lives.
    func unlistedCleanupAlert(
        failure binding: Binding<CommunityFailure?>,
        message: @escaping (CommunityFailure) -> Text
    ) -> some View {
        alert(
            "Taken down, but not deleted",
            isPresented: binding.isPresent(),
            presenting: binding.wrappedValue
        ) { _ in
            Button("OK", role: .cancel) { binding.wrappedValue = nil }
        } message: { failure in
            message(failure.aboutSubmission)
        }
    }
}
