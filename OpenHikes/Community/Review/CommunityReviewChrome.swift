//
//  CommunityReviewChrome.swift
//  OpenHikes
//
//  What is around a review on either screen: the title bar, the confirmation a
//  decline goes through, the alert a failed decision comes back as, the two
//  buttons at the foot, and the calls that tell the map behind the sheet what
//  is on screen. What a reviewer reads stays on the screens.
//
//  **The browser is called and never read**, which keeps a screen over the map
//  out of the map's own redraws (``CommunityBrowser/previewOpened(_:)``).
//

import SwiftUI

/// The title bar, lifecycle, decline confirmation and failure alert every
/// review screen wears. Applied with `.modifier(...)`, because a method on
/// `View` would need more parameters than the linter allows.
struct CommunityReviewChrome: ViewModifier {
    let title: LocalizedStringKey
    /// What the map should draw behind the sheet while this is open.
    let listing: CommunityListing
    let browser: CommunityBrowser
    /// The question the confirmation asks, which names what is being declined.
    let declineQuestion: LocalizedStringKey
    /// What a decline costs, in each screen's own words.
    let declineWarning: LocalizedStringKey
    @Binding var isConfirmingDecline: Bool
    @Binding var decisionFailure: CommunityFailure?
    /// Downloads the subject and shows it, or shows what has already arrived.
    /// Built on the screen, because it closes over that screen's current state
    /// (``CommunityReviewDecisions``).
    let begin: () -> Void
    /// Asked as the screen goes, because the route is still on the stack after
    /// a turn of the phone and not after Back or a decision.
    let remainsPushed: () -> Bool
    let decline: () -> Void

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onAppear {
                browser.previewOpened(listing)
                begin()
            }
            .onDisappear {
                // A turn of the phone takes this screen away and brings up
                // another for the same review, in either order, so the route
                // stays on the map for it. The downloads go when the route
                // leaves the path (``CommunityReviewDecisions/end()``).
                guard !remainsPushed() else { return }
                browser.previewClosed(listing)
            }
            .confirmationDialog(
                declineQuestion,
                isPresented: $isConfirmingDecline,
                titleVisibility: .visible
            ) {
                Button("Decline and Delete", role: .destructive, action: decline)
                Button("Cancel", role: .cancel) { /* the dialog closing is the whole action */ }
            } message: {
                Text(declineWarning)
            }
            .communityFailureAlert("Couldn’t finish", failure: shownFailure)
    }

    private var shownFailure: Binding<CommunityFailure?> {
        Binding { decisionFailure?.aboutSubmission } set: { decisionFailure = $0 }
    }
}

/// The two buttons a review ends at. The footer says why *Publish* is
/// unavailable. *Decline* stays, because a subject that will not load can still
/// be declined.
struct CommunityReviewDecisionSection<Footer: View>: View {
    let isDeciding: Bool
    let canPublish: Bool
    let publishIdentifier: String
    let declineIdentifier: String
    let publish: () -> Void
    let decline: () -> Void
    @ViewBuilder let footer: Footer

    var body: some View {
        Section {
            Button(action: publish) {
                if isDeciding {
                    ProgressView()
                } else {
                    Text("Publish")
                }
            }
            .disabled(!canPublish)
            .accessibilityIdentifier(publishIdentifier)

            Button("Decline", role: .destructive, action: decline)
                .disabled(isDeciding)
                .accessibilityIdentifier(declineIdentifier)
        } footer: {
            footer
        }
    }
}
