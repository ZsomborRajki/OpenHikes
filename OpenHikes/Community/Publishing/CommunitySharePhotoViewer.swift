//
//  CommunitySharePhotoViewer.swift
//  OpenHikes
//
//  The photographs a hiker is about to send, one at a time and as large as the
//  screen, with the strip's choice on each.
//
//  The pages are ``HikePhotoPager``'s, and the choice is the strip's own
//  (``CommunitySharePhotoStrip/toggle(_:in:)``), so a picture struck off here
//  is struck off there.
//
//  There is no *Delete*, on a page that cannot be read either: a hiker who
//  means to *leave a picture out* would lose the only copy of it.
//
//  Pushed onto the form's own stack, and not opened over everything, because it
//  is a step of the form.
//

import Foundation
import OpenHikesData
import SwiftUI

struct CommunitySharePhotoViewer: View {
    /// Every picture the form offers, in the order the upload takes them in,
    /// and which of them go. The form's own value, so that it is not worked out
    /// on every page turned.
    let choices: CommunitySharePhotoChoices
    /// The tile the gallery was opened from. Only the opening position.
    let startID: UUID
    /// Which pictures are struck off: the form's own set.
    @Binding var excluded: Set<UUID>
    var store: HikePhotoStore = .shared
    /// Whether the form is mid-send, when no choice is offered.
    var isSending = false

    /// The page on screen. ``PhotoPagePosition`` says why the bars do not
    /// always describe the page the scroll view reports.
    @State private var page = PhotoPagePosition<UUID>()
    @State private var didRestoreStart = false

    private var photos: [HikePhoto] { choices.photos }

    var body: some View {
        let currentIndex = choices.index(of: page.current(opening: startID))
        let current = currentIndex.map { photos[$0] }
        // On the pages and not on the overlay, because SwiftUI pushes a
        // container's identifier down onto every descendant, and the toggle has
        // its own.
        return pagesOnBlack
            .accessibilityIdentifier("community-share-photo-viewer")
            .overlay(alignment: .bottom) {
                bottomBar(current, currentIndex: currentIndex)
            }
            .navigationTitle(title(currentIndex))
            .navigationSubtitle(sharedSummary, below: title(currentIndex))
            .onAppear {
                // A scroll position set before the scroll view exists is
                // ignored, so the opening page is set on the first appearance
                // and never again.
                guard !didRestoreStart else { return }
                didRestoreStart = true
                page.reported = choices.index(of: startID) == nil ? photos.first?.id : startID
            }
    }

    /// The pages, on black to the edges. The bar is told that the screen is
    /// dark, or its title would be black on black in the light scheme.
    private var pagesOnBlack: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            HikePhotoPager(photos: photos, currentID: $page.reported, store: store)
                .ignoresSafeArea(edges: .bottom)
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        #endif
    }

    // MARK: - Controls

    /// The choice about the picture on screen, over the way to the next one.
    /// One ``GlassStack``, so that the two pieces of glass merge.
    private func bottomBar(_ current: HikePhoto?, currentIndex: Int?) -> some View {
        GlassStack(spacing: 6) {
            VStack(spacing: 10) {
                if let current {
                    choice(current, choice: choices.choice(for: current))
                }
                PhotoStepControls(
                    hasDestination: { destination(from: currentIndex, by: $0) != nil },
                    step: { step(by: $0) }
                )
                // Faded and not removed, so that the choice keeps its place.
                // Hidden too, because an invisible button can still be reached
                // by its label.
                .opacity(photos.count > 1 ? 1 : 0)
                .accessibilityHidden(photos.count <= 1)
            }
        }
        .padding(.bottom, 20)
        // Not a `withAnimation` around the tap: the choices come back through
        // the form's pass, which no longer carries its animation.
        .animation(.snappy, value: choices.excluded)
    }

    /// Whether this picture goes, with the strip's glyphs, and whether a
    /// previous send already carried it.
    private func choice(_ photo: HikePhoto, choice: CommunitySharePhotoChoices.Choice) -> some View {
        let isExcluded = choice == .struckOff
        return Button {
            CommunitySharePhotoStrip.toggle(photo, in: &excluded)
        } label: {
            Label {
                Text(Self.title(of: choice, alreadySent: photo.hasBeenSentToCommunity))
            } icon: {
                Image(systemName: CommunitySharePhotoStrip.symbol(for: choice))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, choice == .shared ? Color.accentColor : Color.secondary)
            }
            .contentTransition(.symbolEffect(.replace))
            .padding(.horizontal, 4)
            .minimumTapTarget()
        }
        .glassButtonStyle()
        .disabled(isSending)
        // The backdrop is black whatever the device is set to.
        .environment(\.colorScheme, .dark)
        .accessibilityLabel(
            CommunitySharePhotoStrip.label(for: photo, choice: choice, among: photos.count)
        )
        // The tap and not its outcome, which depends on the cap as well. The
        // label says the outcome, and VoiceOver reads it again after the tap.
        .accessibilityHint(
            isExcluded
                ? String(localized: "Puts this photo back")
                : String(localized: "Strikes this photo off")
        )
        .accessibilityIdentifier("community-share-photo-toggle")
        // The set and not this page's state of it, or paging from one picture
        // to the next would tick.
        .sensoryFeedback(.selection, trigger: excluded)
    }

    /// What the choice button says, in the strip's three states.
    private static func title(
        of choice: CommunitySharePhotoChoices.Choice,
        alreadySent: Bool
    ) -> LocalizedStringKey {
        switch (choice, alreadySent) {
        case (.shared, false): "Sharing"
        case (.struckOff, false): "Left Out"
        case (.overTheLimit, false): "Over the Limit"
        case (.shared, true): "Already Sent \u{00B7} Sharing"
        case (.struckOff, true): "Already Sent \u{00B7} Left Out"
        case (.overTheLimit, true): "Already Sent \u{00B7} Over the Limit"
        }
    }

    // MARK: - Titles

    private func title(_ currentIndex: Int?) -> String {
        guard let index = currentIndex else { return String(localized: "Photo") }
        return String(localized: "\(index + 1) of \(photos.count)")
    }

    /// How many are going, after the cap: the number the form's count row says.
    private var sharedSummary: String {
        String(localized: "\(choices.sharedCount) of \(photos.count) shared")
    }

    // MARK: - Actions

    /// The index `offset` steps away, or `nil` at either end.
    private func destination(from index: Int?, by offset: Int) -> Int? {
        guard let index else { return nil }
        let target = index + offset
        return photos.indices.contains(target) ? target : nil
    }

    private func step(by offset: Int) {
        let index = choices.index(of: page.current(opening: startID))
        guard let target = destination(from: index, by: offset) else { return }
        withAnimation { page.reported = photos[target].id }
    }
}

/// The two chevrons that turn the page.
private struct PhotoStepControls: View {
    /// Whether there is a photograph this many steps away.
    let hasDestination: (Int) -> Bool
    let step: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            PhotoStepButton(
                systemImage: "chevron.left",
                label: "Previous photo",
                identifier: "community-share-previous-photo-button",
                hasDestination: hasDestination(-1),
                step: { step(-1) }
            )
            PhotoStepButton(
                systemImage: "chevron.right",
                label: "Next photo",
                identifier: "community-share-next-photo-button",
                hasDestination: hasDestination(1),
                step: { step(1) }
            )
        }
    }
}

/// One step, as a circular glass chevron.
private struct PhotoStepButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    let identifier: String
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

private extension View {
    /// `navigationSubtitle(_:)` on iOS 26 and later. Below 26 there is no
    /// subtitle, so the two lines are drawn in the bar's middle.
    @ViewBuilder
    func navigationSubtitle(_ subtitle: String, below title: String) -> some View {
        if #available(iOS 26.0, *) {
            navigationSubtitle(subtitle)
        } else {
            toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(title).font(.headline)
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

extension View {
    /// Pushes ``CommunitySharePhotoViewer`` over a send form's own navigation
    /// stack when `startID` is set.
    func communitySharePhotoGallery(
        _ startID: Binding<UUID?>,
        choices: CommunitySharePhotoChoices,
        excluded: Binding<Set<UUID>>,
        store: HikePhotoStore,
        isSending: Bool
    ) -> some View {
        navigationDestination(item: startID) { id in
            CommunitySharePhotoViewer(
                choices: choices,
                startID: id,
                excluded: excluded,
                store: store,
                isSending: isSending
            )
        }
    }
}
