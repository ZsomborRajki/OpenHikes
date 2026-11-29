//
//  MapSheet+Places.swift
//  OpenHikes
//
//  A hike's place, pushed onto the sheet — see ``HikePlaceView`` — and the
//  form that adds one from the map's pill — see ``HikePlaceAdder``.
//
//  Its own file for the reason ``MapSheetHikes`` is one: the sheet's own file
//  is at the length the linter allows, and this is a destination rather than
//  more of the sheet.
//

import OpenHikesData
import SwiftUI

extension MapSheet {
    /// The four screens about a hike's places: one place, *Add Place*,
    /// *Places Around Trail* and the recording's *Places Nearby*. A switch of its own so the sheet's list of
    /// destinations stays one the linter allows.
    @ViewBuilder
    func placesDestination(for route: SheetRoute) -> some View {
        switch route {
        case let .place(hike, placeID):
            placeDestination(placeID, of: hike)
        case let .newPlace(hike, spot):
            placeAdderDestination(at: spot, on: hike, session: presentation.placeAdder(for: route))
        case let .placesAround(hike):
            placesAroundDestination(of: hike, search: presentation.placesAroundSearch(for: route))
        case let .placesNearby(hike):
            placesNearbyDestination(of: hike, session: presentation.placesNearby(for: route))
        case .commonsGallery, .commonsPhoto, .commonsPhotos, .communityHike, .communityPhoto, .hike, .pendingPhotos,
            .offlineCountries, .pendingSubmission, .photo, .recording, .routeEdit, .routeStyle, .totals,
            .trailDraft, .walk:
            EmptyView()
        }
    }

    /// *Places Around Trail*. A press on the map opens *Add Place* at that
    /// spot, over this screen, so back from the new place returns here.
    ///
    /// What the screen has found is kept by the presentation rather than by
    /// the screen, so a rotation neither closes the card open on it nor asks
    /// again — see ``HikePlacesAroundSearch``. *Places Nearby* is kept the
    /// same way.
    func placesAroundDestination(of hike: Hike, search: HikePlacesAroundSearch) -> some View {
        let line = presentation.hikeInteraction(for: hike).line
        return HikePlacesAroundView(
            hike: hike,
            line: line,
            around: placePins.around,
            mapController: mapController,
            placePins: placePins,
            search: search,
            onShowMap: presentation.makeRoomForTheMap,
            onOpenPhoto: { photo in presentation.path.append(.photo(hike, photo.id)) },
            onAddPlace: { spot in
                presentation.makeRoomForTheMap()
                // The path last: the press arrives from the map, not as a
                // tap's action — see ``SheetPresentation/path``.
                presentation.path.append(.newPlace(hike, spot))
            }
        )
        .showing(line, of: hike, in: appModel)
    }

    /// *Places Nearby*, over the recording screen: the walk so far and where
    /// the hiker is, read as it opens. A press on the map opens *Add Place*,
    /// as it does on *Places Around Trail*.
    func placesNearbyDestination(of hike: Hike, session: HikePlacesNearbySession) -> some View {
        HikePlacesNearbyView(
            hike: hike,
            around: placePins.around,
            mapController: mapController,
            placePins: placePins,
            session: session,
            line: { [recorder = hikeRecorder] in recorder.trace.recordedCoordinates },
            position: { [recorder = hikeRecorder] in
                PhotoTrailAnchor.recordingCoordinate(recorder.lastAcceptedPoint)
            },
            onShowMap: presentation.makeRoomForTheMap,
            onOpenPhoto: { photo in presentation.path.append(.photo(hike, photo.id)) },
            onAddPlace: { spot in
                presentation.makeRoomForTheMap()
                // The path last: the press arrives from the map, not as a
                // tap's action — see ``SheetPresentation/path``.
                presentation.path.append(.newPlace(hike, spot))
            }
        )
        // A pass of the sheet runs this builder again, and the closures
        // above make every copy a new view — see
        // `HikePlacesNearbyView+Equatable.swift`.
        .equatable()
    }

    /// One of a hike's places.
    func placeDestination(_ placeID: UUID, of hike: Hike) -> some View {
        let line = presentation.hikeInteraction(for: hike).line
        return HikePlaceView(
            hike: hike,
            placeID: placeID,
            line: line,
            mapController: mapController,
            photoCapture: photoCapture,
            photoPins: photoPins,
            placePins: placePins,
            onShowOnMap: presentation.makeRoomForTheMap,
            onOpenPhoto: { photo in presentation.path.append(.photo(hike, photo.id)) },
            onOpenPlace: { placeID in openPlace(placeID, of: hike) }
        )
        .showing(line, of: hike, in: appModel)
    }

    /// Pushes one of a hike's places — or, from another place's screen,
    /// replaces it, so tapping from pin to pin does not stack a screen per
    /// tap under the back button.
    func openPlace(_ placeID: UUID, of hike: Hike) {
        if case let .place(shown, shownID) = presentation.path.last, shown.id == hike.id {
            guard shownID != placeID else { return }
            presentation.path[presentation.path.count - 1] = .place(hike, placeID)
        } else {
            presentation.path.append(.place(hike, placeID))
        }
    }

    /// *Add Place*, at the spot the pill resolved.
    ///
    /// Adding replaces the form with the new place's screen rather than
    /// stacking it, so back from there is the hike rather than a spent form.
    /// What the form holds is kept by the presentation rather than by the
    /// form, so a rotation neither empties it nor leaves its camera closed —
    /// see ``HikePlaceAdderSession``.
    func placeAdderDestination(
        at spot: HikePlaceSpot,
        on hike: Hike,
        session: HikePlaceAdderSession
    ) -> some View {
        let line = presentation.hikeInteraction(for: hike).line
        return HikePlaceAdder(
            hike: hike,
            line: line,
            spot: spot,
            placePins: placePins,
            session: session,
            onAdded: { placeID in
                guard case .newPlace = presentation.path.last else { return }
                presentation.path[presentation.path.count - 1] = .place(hike, placeID)
            },
            onCancel: {
                guard case .newPlace = presentation.path.last else { return }
                presentation.path.removeLast()
            }
        )
        .showing(line, of: hike, in: appModel)
    }
}

extension View {
    /// Has `line` show `hike` from here on, for a screen pushed over a hike's
    /// own or with none under it, such as a place opened over the recording
    /// screen. Over a hike's own the line is on screen already, and asking
    /// again changes nothing — see ``ShownLine/show(_:selection:followedBy:)``.
    func showing(_ line: ShownLine, of hike: Hike?, in model: OpenHikesModel) -> some View {
        task {
            guard let hike else { return }
            line.show(hike, selection: model.selectedLine, followedBy: model.selectedLineStoreWatch)
        }
    }
}

// MARK: - Totals

extension MapSheet {
    /// One of *Totals*' records, pushed over the totals rather than in place
    /// of them, so Back goes back to the figures it was chosen from. A second
    /// tap before the push lands would otherwise stack the hike twice.
    func openRecord(_ hike: Hike) {
        guard presentation.path.last != .hike(hike) else { return }
        selectedHike = hike
        presentation.path.append(.hike(hike))
    }
}
