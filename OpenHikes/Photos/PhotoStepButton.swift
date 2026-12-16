//
//  PhotoStepButton.swift
//  OpenHikes
//
//  The circular chevron that moves a photo gallery on by one.
//
//  The share form's gallery draws a pair of them under each picture — see
//  ``CommunitySharePhotoViewer``. The full-screen galleries draw none: a swipe
//  turns their pages, and an arrow key, as it does in Photos.
//
//  Reached by **label** rather than by identifier: the viewer carries its own
//  identifier on the pages around this, and SwiftUI pushes a container's
//  identifier down onto every descendant, smothering the leaf names inside.
//

import SwiftUI

/// One step of a photo gallery, as a glass chevron.
struct PhotoStepButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    let identifier: String
    /// Whether there is a photograph in this direction. The caller's question
    /// about its own list.
    let hasDestination: Bool
    let step: () -> Void

    var body: some View {
        Button(action: step) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .minimumTapTarget()
        }
        .glassButtonStyle()
        .buttonBorderShape(.circle)
        .disabled(!hasDestination)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

/// Both steps of a photo gallery, and the rule about when there are none.
///
/// The chevrons and their labels are fixed here rather than passed: a gallery
/// whose *previous* button pointed right, or whose next button was called
/// something else, would be a bug rather than a variation. What is passed is
/// the screen's own answer about its own list.
///
/// Whether there is anything to step to at all is
/// ``SwiftUI/View/photoStepVisibility(count:)``, applied by the caller.
struct PhotoStepControls: View {
    let previousIdentifier: String
    let nextIdentifier: String
    /// Whether there is a photograph this many steps away.
    let hasDestination: (Int) -> Bool
    let step: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            PhotoStepButton(
                systemImage: "chevron.left",
                label: "Previous photo",
                identifier: previousIdentifier,
                hasDestination: hasDestination(-1),
                step: { step(-1) }
            )
            PhotoStepButton(
                systemImage: "chevron.right",
                label: "Next photo",
                identifier: nextIdentifier,
                hasDestination: hasDestination(1),
                step: { step(1) }
            )
        }
    }
}

extension View {
    /// Fades a gallery's step controls away when there is nowhere to step.
    ///
    /// Opacity rather than removal, so a single-photograph gallery keeps the
    /// space and nothing beside it moves — the same reason the two buttons are
    /// disabled at the ends rather than taken away. `accessibilityHidden`
    /// because an invisible control is still reachable by label otherwise, and
    /// by label is exactly how automation reaches these.
    func photoStepVisibility(count: Int) -> some View {
        opacity(count > 1 ? 1 : 0)
            .accessibilityHidden(count <= 1)
    }
}
