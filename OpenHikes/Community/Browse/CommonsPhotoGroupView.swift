//
//  CommonsPhotoGroupView.swift
//  OpenHikes
//
//  Wikimedia Commons photographs too close together on the map to draw apart,
//  as a grid. See `MapCommunityCommonsPhotos.swift`.
//
//  A grid, by the owner's decision: photographs taken from one spot are a group
//  no zoom separates. A tile opens the photograph's own screen,
//  ``CommonsPhotoView``, over this one. Each photograph's credit is there, and
//  the grid carries one sentence for the set.
//

import Algorithms
import CoreLocation
import OpenHikesData
import SwiftUI

struct CommonsPhotoGroupView: View {
    /// Newest first — see ``CommunityCommonsPhotoAnnotation/photos(in:)``.
    let photos: [CommonsPhoto]
    /// What the tab found, which a tile asks for a file again once a later
    /// search has deleted it.
    let found: CommunityCommonsPhotos
    let mapController: MapController
    /// Whether the map is still to be asked to bring the group into view. Asked
    /// once a push, because `.task` runs again when a photograph opened from
    /// here is popped and when a rotation builds the screen again. See
    /// ``SheetPresentation/claimsFirstFraming(of:)``.
    let claimsFirstFraming: () -> Bool
    /// Opens a photograph's screen over this one.
    let onOpen: (CommonsPhoto) -> Void

    private static let tileMinimum: CGFloat = 96
    private static let tileSpacing: CGFloat = 4

    init(
        _ photos: [CommonsPhoto],
        among found: CommunityCommonsPhotos,
        map: MapController,
        claimsFirstFraming: @escaping () -> Bool,
        onOpen: @escaping (CommonsPhoto) -> Void
    ) {
        self.photos = photos
        self.found = found
        mapController = map
        self.claimsFirstFraming = claimsFirstFraming
        self.onOpen = onOpen
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StatCardMetrics.sectionSpacing) {
                header
                grid
                Text("Photos from Wikimedia Commons, each under its own license. Open one to see who took it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("commons-photo-group-attribution")
            }
            .padding()
        }
        .softScrollEdgeEffect(for: .top)
        .fitsSidePanel()
        .accessibilityIdentifier("commons-photo-group-screen")
        .navigationTitle(Text("Photos"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            guard let spot = Self.spot(of: photos), claimsFirstFraming() else { return }
            // Up from under the sheet, at the hiker's zoom.
            mapController.reveal(spot)
        }
    }

    private var header: some View {
        PlaceCardHeader {
            TrailPlaceBadge(systemImage: "photo.stack", tint: .purple)
        } title: {
            Text("\(photos.count) photos")
                .accessibilityAddTraits(.isHeader)
        } subtitle: {
            Text(subtitle)
        }
    }

    /// When they were taken, as years, and where they come from.
    private var subtitle: String {
        let taken = photos.map(\.pin.capturedAt)
        guard let (oldest, newest) = taken.minAndMax() else { return String(localized: "Wikimedia Commons") }
        return [
            String(localized: "Taken \((oldest..<newest).formatted(.interval.year()))"),
            String(localized: "Wikimedia Commons"),
        ].joined(separator: " · ")
    }

    private var grid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: Self.tileMinimum), spacing: Self.tileSpacing)],
            spacing: Self.tileSpacing
        ) {
            ForEach(photos.indexed(), id: \.element.credit.license.sourceURL) { index, photo in
                Button {
                    onOpen(photo)
                } label: {
                    CommonsPhotoGroupTile(photo: photo, found: found)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.label(for: photo))
                .accessibilityHint("Opens the photo")
                .accessibilityIdentifier("commons-photo-group-\(index)")
            }
        }
    }

    /// The credit and the day, which tells two photographs by one person apart.
    private static func label(for photo: CommonsPhoto) -> String {
        let credit = PhotoLicenseCredit.line(author: photo.credit.author, license: photo.credit.license)
        let taken = photo.pin.capturedAt.formatted(date: .abbreviated, time: .omitted)
        return String(localized: "\(credit), taken \(taken)")
    }

    /// Where the group stands: the newest photograph's camera, the one its pin
    /// drew. Not the middle of them all, which across the 180th meridian is the
    /// other side of the world.
    static func spot(of photos: [CommonsPhoto]) -> CLLocationCoordinate2D? {
        photos.lazy.compactMap(\.pin.coordinate).first
    }
}

extension CommonsPhotoGroupView: Equatable {
    /// What the screen draws from, by identity, and not the closures. See
    /// `HikeDetailView+Equatable.swift`.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.photos == rhs.photos && lhs.found === rhs.found && lhs.mapController === rhs.mapController
    }
}

/// One photograph of the group, square, as wide as its column.
private struct CommonsPhotoGroupTile: View {
    let photo: CommonsPhoto
    let found: CommunityCommonsPhotos

    @State private var image: PhotoImage?

    private static let cornerRadius: CGFloat = 8
    /// A column is a third of a phone's width at most, at three pixels a point.
    private static let maxPixelSize = 480

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(photoImage: image).resizable().scaledToFill().accessibilityHidden(true)
                }
            }
            .photoTileClip(cornerRadius: Self.cornerRadius)
            .task(id: photo.fileURL) { await load() }
    }

    private func load() async {
        // The task runs again whenever the grid reappears.
        guard image == nil else { return }
        if let decoded = await CommunityPhotoTile.decode(photo.fileURL, maxPixelSize: Self.maxPixelSize) {
            image = decoded
            return
        }
        // Its file went with the answer it came in. See
        // ``CommunityCommonsPhotos/usable(_:)``.
        guard let usable = await found.usable(photo), usable != photo else { return }
        image = await CommunityPhotoTile.decode(usable.fileURL, maxPixelSize: Self.maxPixelSize)
    }
}
