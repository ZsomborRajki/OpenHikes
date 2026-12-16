//
//  PhotoGalleryScreen.swift
//  OpenHikes
//
//  The bars around a full-screen photograph: the way back, which one it is and
//  what can be done with it above, and where it comes from below.
//
//  Both galleries are this screen, the hiker's own and the one over somebody
//  else's photographs. What they put in it is theirs: the pages, the buttons
//  at the top right, and the caption.
//
//  The photograph is centered in the whole screen and the bars lie over it,
//  which is what lets it fly there from a tile and stay put when a tap takes
//  the bars away. They are translucent for the same reason Apple Maps' are: a
//  portrait photograph reaches under both.
//

import SwiftUI

struct PhotoGalleryScreen<Pages: View, Actions: ToolbarContent>: View {
    let title: String
    let caption: PhotoGalleryCaption?
    /// What the pages are reached by in automation.
    let identifier: String
    @ViewBuilder let pages: Pages
    @ToolbarContentBuilder let actions: Actions

    @Environment(\.photoGallery) private var gallery

    /// What the system's bars and the screen's own edges take.
    @State private var safeArea = EdgeInsets()
    @State private var footerHeight: CGFloat = 0

    var body: some View {
        let showsBars = gallery?.showsBars ?? true
        NavigationStack {
            pages
                .ignoresSafeArea()
                .environment(\.photoGalleryBars, bars(withFooter: showsBars && caption != nil))
                .accessibilityIdentifier(identifier)
                .overlay(alignment: .bottom) {
                    if showsBars, let caption {
                        PhotoGalleryFooter(caption: caption)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
                            .transition(.opacity)
                    }
                }
                .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeArea = $0 }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { PhotoGalleryBackButton() }
                    actions
                }
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarVisibility(showsBars ? .visible : .hidden, for: .navigationBar)
                // The black, and the photograph on its way up, are the
                // window's and lie under this.
                .containerBackground(.clear, for: .navigation)
        }
        .statusBarHidden(!showsBars)
    }

    private func bars(withFooter hasFooter: Bool) -> EdgeInsets {
        var bars = safeArea
        if hasFooter { bars.bottom += footerHeight }
        return bars
    }
}

nonisolated extension EnvironmentValues {
    /// How much of each edge of a full-screen gallery's page is under a bar.
    /// For what a page says or offers in place of a photograph, which has to
    /// be read and pressed: the photograph itself goes under them.
    @Entry var photoGalleryBars = EdgeInsets()
}

/// The way back to where the photograph was opened.
private struct PhotoGalleryBackButton: View {
    @Environment(\.photoGallery) private var gallery

    var body: some View {
        Button {
            gallery?.close()
        } label: {
            Image(systemName: "chevron.backward")
        }
        .accessibilityLabel("Back")
        .accessibilityIdentifier("photo-gallery-back-button")
    }
}

/// The bar along the foot of a full-screen photograph.
private struct PhotoGalleryFooter: View {
    let caption: PhotoGalleryCaption

    var body: some View {
        // Beside the source where the two fit on a line, and under it where
        // a long name or large type leaves no room. Each is a target of its
        // own, a finger high.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                source
                Spacer(minLength: 0)
                license
            }
            VStack(alignment: .leading, spacing: 0) {
                source
                license
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar, ignoresSafeAreaEdges: [.bottom, .horizontal])
        .overlay(alignment: .top) { Divider() }
    }

    /// Where the photograph is from. For a Commons photograph both lines are
    /// one link to its page, and the source's name alone is drawn as one.
    @ViewBuilder private var source: some View {
        if let link = caption.sourceLink {
            Link(destination: link.url) {
                VStack(alignment: .leading, spacing: Self.lineSpacing) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Self.naming(link.words, in: caption.headline))
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    // The color by name: inside a link `.primary` is the
                    // link's own tint.
                    .foregroundStyle(Color.primary)
                    detail
                }
                .multilineTextAlignment(.leading)
                .minimumTapTarget()
            }
            .accessibilityLabel(caption.headline)
            .accessibilityValue(caption.detail ?? "")
            .accessibilityHint("Shows where this photo comes from and its license")
            .accessibilityIdentifier("photo-source-link")
        } else {
            VStack(alignment: .leading, spacing: Self.lineSpacing) {
                Text(caption.headline)
                    .font(.subheadline)
                    .accessibilityIdentifier("photo-credit")
                detail
                    .accessibilityIdentifier("photo-caption-detail")
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let words = caption.detail {
            Text(words)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
        }
    }

    @ViewBuilder private var license: some View {
        if let link = caption.licenseLink {
            Link(destination: link.url) {
                Text(link.words)
                    .font(.footnote)
                    .foregroundStyle(.blue)
                    .minimumTapTarget()
            }
            .accessibilityLabel("About the \(link.words) License")
            .accessibilityIdentifier("photo-license-link")
        }
    }

    private static let lineSpacing: CGFloat = 2

    private static func naming(_ words: String, in line: String) -> AttributedString {
        var text = AttributedString(line)
        if let range = text.range(of: words) {
            text[range].foregroundColor = .blue
            text[range].font = .subheadline.weight(.semibold)
        }
        return text
    }
}

/// The button that takes the map to where a photograph was taken, and puts the
/// gallery away so it can be seen.
///
/// The same control in both galleries, down to the label a reader hears. Which
/// pin opens is the gallery's: the hiker's own photographs and a shared hike's
/// are two sets of pins with a controller each.
struct ShowPhotoSpotButton: View {
    let identifier: String
    /// Frames the spot and asks for its pin. The gallery goes after it, so the
    /// map is already on its way when it comes into view.
    let show: () -> Void

    @Environment(\.photoGallery) private var gallery

    var body: some View {
        Button {
            show()
            gallery?.close(.revealingTheMap)
        } label: {
            Image(systemName: "mappin.and.ellipse")
        }
        .accessibilityLabel("Show where this photo was taken")
        .accessibilityIdentifier(identifier)
    }
}

extension View {
    /// Puts the gallery away while `isAsked`, so a question about the hike or
    /// the recording under way is not asked underneath it. A fix raises one of
    /// those, and a button on the Lock Screen another, whatever the hiker is
    /// looking at.
    func photoGalleryGivesWay(while isAsked: Bool) -> some View {
        modifier(PhotoGalleryGivesWay(isAsked: isAsked))
    }

    /// Brings a card over the map down to its middle height when a photograph
    /// opened from it is shown on the map. The card's detent is its own, so
    /// only it can.
    func makesRoomForPhotoOnMap(_ detent: Binding<PresentationDetent>) -> some View {
        modifier(MakesRoomForPhotoOnMap(detent: detent))
    }
}

private struct PhotoGalleryGivesWay: ViewModifier {
    let isAsked: Bool

    @Environment(\.photoGallery) private var gallery

    func body(content: Content) -> some View {
        content.onChange(of: isAsked) { _, isAsked in
            if isAsked { gallery?.close(.givingWay) }
        }
    }
}

private struct MakesRoomForPhotoOnMap: ViewModifier {
    @Binding var detent: PresentationDetent

    @Environment(\.photoGallery) private var gallery

    func body(content: Content) -> some View {
        content.onChange(of: gallery?.mapRequests) { _, _ in
            if detent == .large { detent = .medium }
        }
    }
}
