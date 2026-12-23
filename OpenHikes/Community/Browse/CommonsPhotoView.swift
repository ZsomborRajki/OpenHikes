//
//  CommonsPhotoView.swift
//  OpenHikes
//
//  A Wikimedia Commons photograph the *Community* tab found
//  (``CommunityCommonsPhotos``), on its own screen, laid out as the maker's
//  place card is for a photograph.
//
//  *Plan a Trail Here* goes to where the camera stood and not to what it was
//  pointed at, because that is the spot a hiker can walk to and see the view
//  from.
//

import Algorithms
import CoreLocation
import OpenHikesData
import OpenHikesShared
import SwiftUI

struct CommonsPhotoView: View {
    let photo: CommonsPhoto
    /// What the tab found, for the full-screen viewer to page through.
    let found: CommunityCommonsPhotos
    let mapController: MapController
    let maker: TrailDraftController
    /// Whether the map is still to be asked to bring the photograph into view.
    /// Asked once a push, because `.task` runs again whenever the screen is
    /// built again, and by then the hiker may have moved the map. See
    /// ``SheetPresentation/claimsFirstFraming(of:)``.
    let claimsFirstFraming: () -> Bool
    /// Opens the gallery over this screen.
    let onOpenGallery: (_ photos: [CommonsPhoto], _ opening: CommonsPhoto) -> Void

    /// `nil` until MapKit answers, and for a spot it cannot place.
    @State private var address: String?
    /// The photograph with a file still on disk, once the one this screen
    /// opened on has lost its own. See ``CommunityCommonsPhotos/usable(_:)``.
    @State private var restored: CommonsPhoto?

    init(
        _ photo: CommonsPhoto,
        among found: CommunityCommonsPhotos,
        map: MapController,
        maker: TrailDraftController,
        claimsFirstFraming: @escaping () -> Bool,
        onOpenGallery: @escaping (_ photos: [CommonsPhoto], _ opening: CommonsPhoto) -> Void
    ) {
        self.photo = photo
        self.found = found
        mapController = map
        self.maker = maker
        self.claimsFirstFraming = claimsFirstFraming
        self.onOpenGallery = onOpenGallery
    }

    /// What the picture, its viewer and *Plan a Trail Here* read.
    private var current: CommonsPhoto { restored ?? photo }

    var body: some View {
        Group {
            if let camera = photo.pin.coordinate {
                content(at: camera)
            } else {
                // Unreachable: a photograph with no camera has no pin to tap.
                ContentUnavailableView("No Location", systemImage: "mappin.slash")
            }
        }
        .navigationTitle(Text("Photo"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func content(at camera: CLLocationCoordinate2D) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StatCardMetrics.sectionSpacing) {
                TrailPlacePhotoHeader(
                    photo: current,
                    accessibilityIdentifier: "commons-photo-header"
                ) { [found, current, onOpenGallery] in
                    // The tab's answer to page through, unless a newer one has
                    // replaced it. Read on the tap, so that a search landing
                    // behind the screen does not redraw it.
                    onOpenGallery(found.photos.contains(current) ? found.photos : [current], current)
                }
                header
                actions(at: camera)
                TrailPlaceFactsAndLocation(facts: [], address: address, coordinate: camera)
            }
            .padding()
        }
        .softScrollEdgeEffect(for: .top)
        .fitsSidePanel()
        .accessibilityIdentifier("commons-photo-screen")
        .task(id: photo.fileURL) {
            if claimsFirstFraming() {
                // Up from under the sheet, at the hiker's zoom. *Show on Map*
                // is the close look.
                mapController.reveal(camera)
                address = nil
            }
            // Asked again only if the screen going cancelled the last ask.
            guard address == nil else { return }
            address = await maker.address(at: camera)
        }
        // Every answer that lands while the screen is up can delete the file.
        .task(id: found.revision) {
            guard let usable = await found.usable(current), usable != current else { return }
            restored = usable
        }
    }

    private var header: some View {
        PlaceCardHeader {
            TrailPlaceBadge(systemImage: "photo", tint: .purple)
        } title: {
            Text("Photo")
                .accessibilityAddTraits(.isHeader)
        } subtitle: {
            Text(subtitle)
        }
    }

    private var subtitle: String {
        [
            String(localized: "Taken \(photo.pin.capturedAt.formatted(date: .abbreviated, time: .omitted))"),
            String(localized: "Wikimedia Commons"),
        ].joined(separator: " · ")
    }

    private func actions(at camera: CLLocationCoordinate2D) -> some View {
        TrailPlaceActions {
            Button {
                maker.plan(to: current)
                HapticMoment.targetHit.play()
            } label: {
                Label("Plan a Trail Here", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .labelStyle(TrailPlaceActionLabelStyle())
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint("Opens the trail maker with this spot as the destination")
            .accessibilityIdentifier("commons-photo-plan-trail")
            Button {
                mapController.showPhotoSpot(camera)
            } label: {
                Label("Show on Map", systemImage: "map")
                    .labelStyle(TrailPlaceActionLabelStyle())
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("commons-photo-show-on-map")
            // The photograph's page on Commons, and not the title, which would
            // only say *Photo*.
            TrailPlaceShareButton(
                title: String(localized: "Photo"),
                coordinate: camera,
                message: [address, TrailPlaceCoordinates.text(camera), photo.credit.license.sourceURL.absoluteString]
                    .compacted()
                    .joined(separator: "\n"),
                identifier: "commons-photo-share"
            )
        }
    }
}

extension CommonsPhotoView: Equatable {
    /// Without the two closures, for the reason in
    /// `HikeDetailView+Equatable.swift`.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.photo == rhs.photo && lhs.found === rhs.found && lhs.mapController === rhs.mapController
            && lhs.maker === rhs.maker
    }
}
