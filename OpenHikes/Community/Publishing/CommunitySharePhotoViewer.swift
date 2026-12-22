//
//  CommunitySharePhotoViewer.swift
//  OpenHikes
//
//  The photographs a hiker is about to send, one at a time and as large as the
//  screen, with the same choice the strip offers on each.
//
//  The strip under *What gets shared* is a row of small squares, which is
//  enough to count photographs and not enough to choose between them. A walk
//  with sixty pictures on it is sixty decisions about what strangers will see,
//  and the hiker had no way to look at any of them properly before making
//  them — the hike's own gallery is one sheet down, under the form.
//
//  ## What it reuses
//
//  The pages are ``HikePhotoPager``, which ``HikePhotoViewer`` pages through:
//  the same decode, the same pinch, and the same notice on a page that cannot
//  be drawn saying why.
//
//  The choice is the strip's, not a copy of it: the toggle writes the same
//  `excluded` set through ``CommunitySharePhotoStrip/toggle(_:in:)``, so
//  striking a picture off here fades its tile when the hiker goes back, and
//  the number above the strip has already moved. Two spellings of that rule is
//  how the two screens would end up meaning different things by the same tap —
//  see the strip's own header.
//
//  ## What it does not inherit
//
//  Delete, *Show on map* and the system share button. All three are about
//  owning the photograph rather than about choosing it, and the first is the
//  dangerous one: a hiker paging through to *leave a picture out* who instead
//  deletes it has lost the only copy — photo files stay on the device they
//  were added on. An unreadable page offers *Try Again* alone for the same
//  reason; see ``HikePhotoPage/onRemove``.
//
//  ## How it is reached
//
//  Pushed onto the form's own navigation stack, where the full-screen gallery
//  opens over everything: a picture here is a step of filling in the form, and
//  Back goes to the next one. The form is a sheet already, and in landscape
//  the system draws a sheet across the whole window, so the push is
//  full-screen there without asking.
//

import Foundation
import OpenHikesData
import SwiftUI

struct CommunitySharePhotoViewer: View {
    /// Every picture the form offers, in the strip's order — which is the
    /// order the upload takes them in.
    let photos: [HikePhoto]
    /// The tile the gallery was opened from. Only the opening position.
    let startID: UUID
    /// Which pictures are struck off. The form's own set, so a choice made here
    /// is the strip's choice.
    @Binding var excluded: Set<UUID>
    /// Which of them this device holds the files of, once the form has
    /// asked — what decides which pictures the cap holds back, as on the
    /// strip. See ``CommunitySharePhotoChoices``.
    var files: CommunityPhotoFiles = .unasked
    var store: HikePhotoStore = .shared
    /// Whether the form is mid-send, the one state the choice is not offered
    /// in — the strip refuses taps then too.
    var isSending = false

    /// The page on screen, as the scroll view reports it and as the bars
    /// describe it, which is not always the same — see
    /// ``PhotoPagePosition``.
    @State private var page = PhotoPagePosition<UUID>()
    @State private var didRestoreStart = false
    /// The pages' positions and choices, kept across the passes a page turn
    /// makes — see ``CommunitySharePhotoPages``.
    @State private var pages = CommunitySharePhotoPages()

    var body: some View {
        let currentIndex = pages.index(of: page.current(opening: startID), in: photos)
        let current = currentIndex.map { photos[$0] }
        let choices = pages.choices(for: photos, excluding: excluded, files: files)
        // The identifier goes on the pages and not on the overlay: SwiftUI
        // pushes a container's identifier down onto every descendant, and the
        // toggle below has a name of its own to answer to.
        return pagesOnBlack
            .accessibilityIdentifier("community-share-photo-viewer")
            .overlay(alignment: .bottom) {
                bottomBar(current, choices: choices, currentIndex: currentIndex)
            }
            .navigationTitle(title(currentIndex))
            .navigationSubtitle(sharedSummary(choices), below: title(currentIndex))
            .onAppear {
                // Assigning the scroll position before the scroll view exists
                // is ignored, so the opening page is set on the first
                // appearance and never again.
                guard !didRestoreStart else { return }
                didRestoreStart = true
                page.reported = pages.index(of: startID, in: photos) == nil ? photos.first?.id : startID
            }
    }

    /// The pages, which letterbox rather than crop, on black to the edges.
    ///
    /// The bar is told it stands on a dark screen, or in the light scheme its
    /// title is drawn black on black.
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
    ///
    /// One ``GlassStack`` around both: two pieces of glass that nearly touch
    /// should merge rather than render as two panes.
    private func bottomBar(
        _ current: HikePhoto?,
        choices: CommunitySharePhotoChoices,
        currentIndex: Int?
    ) -> some View {
        GlassStack(spacing: 6) {
            VStack(spacing: 10) {
                if let current {
                    choice(current, choice: choices.choice(for: current))
                }
                PhotoStepControls(
                    hasDestination: { destination(from: currentIndex, by: $0) != nil },
                    step: { step(by: $0) }
                )
                // Faded rather than removed, so the choice above keeps its
                // place, and hidden because an invisible button is otherwise
                // still reachable by its label.
                .opacity(photos.count > 1 ? 1 : 0)
                .accessibilityHidden(photos.count <= 1)
            }
        }
        .padding(.bottom, 20)
    }

    /// Whether this picture goes, as the strip's tick says it — the same
    /// glyphs, so the two read as one control at two sizes.
    ///
    /// A picture a previous send already carried says so on the button, which
    /// is the fact the strip draws as a badge in the tile's corner.
    private func choice(_ photo: HikePhoto, choice: CommunitySharePhotoChoices.Choice) -> some View {
        let isExcluded = choice == .struckOff
        return Button {
            withAnimation(.snappy) {
                CommunitySharePhotoStrip.toggle(photo, in: &excluded)
            }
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
        // The strip's own sentence for the same state, so VoiceOver says the
        // same thing about a picture at either size.
        .accessibilityLabel(
            CommunitySharePhotoStrip.label(for: photo, choice: choice, among: photos.count)
        )
        // The tap, not what it leads to. Whether a picture goes depends on
        // the cap as well as on its tick: striking off a picture past the cap
        // changes nothing that is sent, and putting one back past it leaves it
        // over the limit. The label says the outcome, and VoiceOver reads it
        // again after the tap.
        .accessibilityHint(
            isExcluded
                ? String(localized: "Puts this photo back")
                : String(localized: "Strikes this photo off")
        )
        .accessibilityIdentifier("community-share-photo-toggle")
        // The set rather than this page's state of it: paging from a picture
        // left out to one being shared changes `isExcluded` without anybody
        // choosing anything, and that must not tick.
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

    /// How many are going, so a hiker paging through sixty can see the tally
    /// move without going back to the form. Counted after the cap, so it is
    /// the number the form's count row says rather than the ticks.
    private func sharedSummary(_ choices: CommunitySharePhotoChoices) -> String {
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
        let index = pages.index(of: page.current(opening: startID), in: photos)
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
    /// subtitle, so the bar's middle draws the two lines iOS 18's own apps
    /// draw there, and the tally still moves with every tick.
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
    /// Pushes ``CommunitySharePhotoViewer`` when `startID` is set, over a send
    /// form's own navigation stack.
    ///
    /// One modifier for both forms that draw ``CommunitySharePhotoStrip``, so
    /// the gallery the strip opens is the same screen on each.
    func communitySharePhotoGallery(
        _ startID: Binding<UUID?>,
        photos: [HikePhoto],
        excluded: Binding<Set<UUID>>,
        files: CommunityPhotoFiles,
        store: HikePhotoStore,
        isSending: Bool
    ) -> some View {
        navigationDestination(item: startID) { id in
            CommunitySharePhotoViewer(
                photos: photos,
                startID: id,
                excluded: excluded,
                files: files,
                store: store,
                isSending: isSending
            )
        }
    }
}
