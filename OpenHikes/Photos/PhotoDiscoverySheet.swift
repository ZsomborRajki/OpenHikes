//
//  PhotoDiscoverySheet.swift
//  OpenHikes
//
//  The review screen for photographs the app found but did not take: a grid of
//  what a walk's own timestamps say belongs to it.
//
//  Everything is ticked when the grid arrives, and nothing is attached until
//  the button is pressed, because the match is a guess. Each cell says *how* it
//  was placed: the camera's own position is a stronger claim than a clock four
//  minutes off the nearest fix.
//
//  The selection is read only by the cells, the bar and the Add button, each a
//  view of its own. Read here, or in a `.toolbar` closure, which is inlined
//  into this body, one tick would rebuild the whole grid.
//

import Algorithms
import Foundation
import OpenHikesData
import SwiftUI

struct PhotoDiscoverySheet: View {
    let hike: Hike
    let session: PhotoDiscoverySession

    /// A `let` of the session's, so reading it subscribes this body to nothing.
    private var controller: PhotoDiscoveryController { session.controller }

    private static let badgeSize: CGFloat = 22

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Photos of This Hike")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { toolbarContent }
        }
        // Unless this presentation has had its answer: a rotation builds this
        // sheet again, and a search would put back every photograph the hiker
        // had unticked — see ``PhotoDiscoverySession``.
        .task {
            await controller.searchUnlessAnswered(in: hike)
            await controller.followSaves(of: hike)
        }
        // The search above is cancelled with the view. An import is not: it
        // runs in a button's `Task`, and ``PhotoDiscoverySession/closed()``
        // stops it, because this view cannot tell a close from a rotation.
    }

    @ViewBuilder private var content: some View {
        switch controller.phase {
        case .accessDenied: deniedView
        case .accessRestricted: restrictedView
        case .empty: DiscoveryEmptyState(hike: hike, controller: controller)
        case .idle, .searching: searchingView
        case let .importing(completed, total):
            importingView(completed: completed, total: total)
        case .readFailed: readFailedView
        case .results: grid
        case .unsupported: unsupportedView
        }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            // Not a `Button` closing over `dismiss`: this closure is part of
            // the sheet's body, and the environment's dismiss action is new on
            // every presentation pass, a backgrounding included.
            DismissButton()
                .accessibilityIdentifier("photo-discovery-done-button")
        }
        ToolbarItem(placement: .primaryAction) {
            // Withdrawn rather than disabled when there is nothing to review: a
            // dimmed Add over an explanation of why nothing was found is an
            // offer the screen cannot honor.
            if !controller.matches.isEmpty {
                DiscoveryAddButton(session: session, hike: hike)
            }
        }
    }

    // MARK: - Results

    private var grid: some View {
        ScrollView {
            LazyVGrid(
                columns: [
                    GridItem(
                        .adaptive(minimum: PhotoTileMetrics.gridCellSize),
                        spacing: PhotoTileMetrics.spacing
                    ),
                ],
                spacing: PhotoTileMetrics.spacing
            ) {
                ForEach(controller.matches.indexed(), id: \.element.id) { index, match in
                    DiscoveredPhotoCell(
                        match: match,
                        controller: controller,
                        index: index,
                        size: PhotoTileMetrics.gridCellSize,
                        cornerRadius: PhotoTileMetrics.cornerRadius,
                        badgeSize: Self.badgeSize
                    )
                }
            }
            .padding()

            footnote
                .padding(.horizontal)
                .padding(.bottom)
        }
        // On the scroll view rather than on a stack around it, whose identifier
        // would replace every cell's own.
        .accessibilityIdentifier("photo-discovery-grid")
        // A glass bar rather than a `safeAreaInset`, for the scroll-edge
        // behavior that goes with it. See
        // ``SwiftUI/View/glassBar(_:content:)``.
        .glassBar(.bottom) { selectionBar }
    }

    private var selectionBar: some View {
        DiscoverySelectionBar(controller: controller)
    }

    private var footnote: some View {
        Text("Matched by the time and place each photo was taken. Nothing is added until you tap Add.")
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    // MARK: - The other states

    private var searchingView: some View {
        ProgressView("Looking through your photo library\u{2026}")
            .accessibilityIdentifier("photo-discovery-searching")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func importingView(completed: Int, total: Int) -> some View {
        ProgressView(
            value: Double(completed),
            total: Double(total)
        ) {
            Text("Adding \(completed) of \(total)\u{2026}")
        }
        .progressViewStyle(.linear)
        .padding()
        .accessibilityIdentifier("photo-discovery-importing")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private var deniedView: some View {
        ContentUnavailableView {
            Label("Photo Access Off", systemImage: "lock")
        } description: {
            Text(
                """
                OpenHikes needs to read your photo library to find pictures \
                taken during this hike. You can turn that on in Settings.
                """
            )
        } actions: {
            OpenSettingsLink.link
        }
        .accessibilityIdentifier("photo-discovery-denied")
    }

    private var restrictedView: some View {
        ContentUnavailableView {
            Label("Photo Access Unavailable", systemImage: "lock")
        } description: {
            Text(
                """
                Photo library access is turned off for this device, so \
                OpenHikes can\u{2019}t look for pictures of this hike.
                """
            )
        }
        .accessibilityIdentifier("photo-discovery-restricted")
    }

    /// Neither the route nor a walk along it has a clock: the one case the
    /// offer cannot be honored on.
    private var unsupportedView: some View {
        ContentUnavailableView {
            Label("No Times on This Route", systemImage: "clock.badge.questionmark")
        } description: {
            // The words of the photo caption for the same case
            // (``HikePhotoSection``).
            Text(
                """
                This hike\u{2019}s route doesn\u{2019}t record when each point was \
                reached, so photos can\u{2019}t be matched to it by time. Hike it \
                with OpenHikes and they can.
                """
            )
        }
        .accessibilityIdentifier("photo-discovery-unsupported")
    }

    /// A read of the hike that failed, which says nothing about its route, so
    /// the screen says only that it could not search. A save after which the
    /// hike can be read asks again by itself.
    private var readFailedView: some View {
        ContentUnavailableView {
            Label("Couldn’t Search", systemImage: "exclamationmark.triangle")
        } description: {
            Text("This hike couldn’t be read just now.")
        } actions: {
            // Glass, because a bare text button is too small a target.
            Button("Try Again") {
                Task { await controller.searchAgain(in: hike) }
            }
            .glassButtonStyle()
            .accessibilityIdentifier("photo-discovery-retry-button")
        }
    }

    /// What a cell says to VoiceOver: when the picture was taken, whether it is
    /// going to be added, and on what evidence it was placed.
    static func label(for match: LibraryPhotoMatch) -> String {
        let taken = HikeFormat.timeOfDay(match.asset.createdAt)
        return String(
            localized: "Photo taken at \(taken), \(evidenceDescription(match))"
        )
    }

    static func evidenceDescription(_ match: LibraryPhotoMatch) -> String {
        switch match.evidence {
        case .place: String(localized: "placed by where your camera says it was")
        case .time where match.secondsFromFix < 1:
            String(localized: "taken on a recorded point of this hike")
        case .time:
            String(
                localized: """
                    placed by time, \(HikeFormat.duration(match.secondsFromFix)) \
                    from the nearest recorded point
                    """
            )
        case .timeAndPlace: String(localized: "matched by both time and place")
        case .walk: String(localized: "placed by how far your hike had got")
        }
    }
}

/// The end of a search that found nothing. Under limited access that is about
/// the photos somebody chose to share, so the screen says so and offers to
/// share more.
///
/// A view of its own, so the access level and the presenter are not inputs of
/// the whole sheet.
private struct DiscoveryEmptyState: View {
    let hike: Hike
    let controller: PhotoDiscoveryController

    @State private var presenter = LimitedLibraryPresenter()

    private static let spacing: CGFloat = 16

    var body: some View {
        let canSelectMore = controller.canSelectMorePhotos
        return VStack(spacing: Self.spacing) {
            ContentUnavailableView {
                Label(
                    canSelectMore
                        ? String(localized: "No Shared Photos From This Hike")
                        : String(localized: "No Photos Found"),
                    systemImage: "photo.on.rectangle.angled"
                )
            } description: {
                Text(canSelectMore ? Self.limitedMessage : Self.fullMessage)
            }
            // The button is a sibling rather than a `ContentUnavailableView`
            // action, so this identifier does not replace its own.
            .accessibilityIdentifier("photo-discovery-empty")

            if canSelectMore { selectMoreButton }
        }
        .limitedLibraryAnchor(presenter)
    }

    private var selectMoreButton: some View {
        Button("Select More Photos\u{2026}") {
            Task { await controller.selectMorePhotos(in: hike, from: presenter) }
        }
        .prominentGlassButtonStyle()
        .accessibilityIdentifier("photo-discovery-select-more-button")
    }

    private static let fullMessage = String(
        localized: """
            Nothing in your photo library was taken while you were out on this \
            hike — or everything that was is already here.
            """
    )

    /// Says what was looked at, and makes no claim about the whole library.
    private static let limitedMessage = String(
        localized: """
            OpenHikes can only see the photos you’ve shared with it, and none of \
            those were taken during this hike. Share more to look again.
            """
    )
}

/// One square of the review grid, and the only thing that reads whether it is
/// ticked, so a tick rebuilds a border and a glyph.
private struct DiscoveredPhotoCell: View {
    let match: LibraryPhotoMatch
    let controller: PhotoDiscoveryController
    let index: Int
    let size: CGFloat
    let cornerRadius: CGFloat
    let badgeSize: CGFloat

    var body: some View {
        let isSelected = controller.isSelected(match.id)
        return Button {
            controller.toggle(match.id)
        } label: {
            DiscoveredPhotoTile(
                match: match,
                controller: controller,
                isSelected: isSelected,
                size: size,
                cornerRadius: cornerRadius,
                badgeSize: badgeSize
            )
        }
        .buttonStyle(.plain)
        // One element, because a cell is a single tap target.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PhotoDiscoverySheet.label(for: match))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("discovered-photo-\(index)")
    }
}

/// The count and the select-all switch.
private struct DiscoverySelectionBar: View {
    let controller: PhotoDiscoveryController

    var body: some View {
        let selected = controller.selectedCount
        let total = controller.matches.count
        return VStack(spacing: 0) {
            if controller.importFailed { failureNotice }
            HStack {
                Button(selected == total ? String(localized: "Deselect All") : String(localized: "Select All")) {
                    if selected == total {
                        controller.deselectAll()
                    } else {
                        controller.selectAll()
                    }
                }
                .accessibilityIdentifier("photo-discovery-select-all-button")

                Spacer()

                Text("\(selected) of \(total) selected")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("photo-discovery-selection-count")
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    /// What is left on screen when a copy did not go through. The photographs
    /// that failed are still in the list and still ticked, so tapping Add again
    /// retries them.
    private var failureNotice: some View {
        Label(
            "Some photos couldn\u{2019}t be added. Try adding them again.",
            systemImage: "exclamationmark.triangle"
        )
        .font(.footnote)
        .foregroundStyle(.orange)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.top, 8)
        .accessibilityIdentifier("photo-discovery-import-failed")
    }
}

/// The toolbar's Add button, which counts the selection in its own title.
///
/// Drawn as a `+` and the count, because a toolbar shows a plain `Label` as its
/// glyph alone. VoiceOver still hears "Add 3".
private struct DiscoveryAddButton: View {
    let session: PhotoDiscoverySession
    let hike: Hike

    private var controller: PhotoDiscoveryController { session.controller }

    var body: some View {
        let count = controller.selectedCount
        let title = count > 0 ? String(localized: "Add \(count)") : String(localized: "Add")
        return Button {
            // Through the session, so the import has an owner that outlives
            // this button and closes whichever sheet is up once it is done —
            // see ``PhotoDiscoverySession/importChosen(into:store:)``.
            Task { await session.importChosen(into: hike) }
        } label: {
            if count > 0 {
                Label {
                    Text(count, format: .number)
                } icon: {
                    Image(systemName: "plus")
                }
                .labelStyle(.titleAndIcon)
            } else {
                Image(systemName: "plus")
            }
        }
        .accessibilityLabel(title)
        .disabled(!controller.canImport)
        .accessibilityIdentifier("photo-discovery-add-button")
    }
}

/// One square of the review grid. `.task(id:)` rather than `onAppear`, because
/// the grid reuses cells, and a reused one must not show the previous photo
/// until its own lands. See ``PhotoDiscoveryController/thumbnail(for:show:)``.
private struct DiscoveredPhotoTile: View {
    let match: LibraryPhotoMatch
    let controller: PhotoDiscoveryController
    let isSelected: Bool
    let size: CGFloat
    let cornerRadius: CGFloat
    let badgeSize: CGFloat

    @State private var image: PhotoImage?

    private static let unselectedBadgeOpacity: Double = 0.8
    private static let badgeInset: CGFloat = 6

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            picture
            badge
                .padding(Self.badgeInset)
        }
        .frame(width: size, height: size)
        .photoTileClip(cornerRadius: cornerRadius)
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3)
        }
        .task(id: match.id) {
            await controller.thumbnail(for: match) { image = $0?.image }
        }
    }

    @ViewBuilder private var picture: some View {
        if let image {
            Image(photoImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                // The cell around it speaks for the photograph.
                .accessibilityHidden(true)
        } else {
            Rectangle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "photo")
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
        }
    }

    private var badge: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: badgeSize))
            .symbolRenderingMode(.palette)
            .foregroundStyle(
                .white,
                isSelected
                    ? AnyShapeStyle(Color.accentColor)
                    : AnyShapeStyle(.black.opacity(Self.unselectedBadgeOpacity))
            )
            .shadow(radius: 1)
            // The cell above is one element and says this.
            .accessibilityHidden(true)
    }
}
