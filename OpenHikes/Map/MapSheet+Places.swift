//
//  MapSheet+Places.swift
//  OpenHikes
//
//  A hike's place, pushed onto the sheet, and the form that adds one from the
//  map's pill.
//

import OpenHikesData
import SwiftUI

extension MapSheet {
    /// *Places Around Trail*. A press on the map opens *Add Place* at that spot,
    /// over this screen. What the screen has found is kept by the presentation, so
    /// a rotation neither closes the card open on it nor asks again.
    func placesAroundDestination(of hike: Hike, search: HikePlacesAroundSearch) -> some View {
        let line = presentation.hikeInteraction(for: hike).line
        return HikePlacesAroundView(
            hike: hike,
            line: line,
            around: placePins.around,
            mapController: mapController,
            placePins: placePins,
            photoPins: photoPins,
            search: search,
            claimsFirstFraming: { presentation.claimsFirstFraming(of: .placesAround(hike)) },
            onShowMap: presentation.makeRoomForTheMap,
            onOpenPhoto: { photo in openGallery(of: hike, at: photo.id) },
            onAddPlace: { spot in
                presentation.makeRoomForTheMap()
                // The path last: the press arrives from the map, not as a
                // tap's action — see ``SheetPresentation/path``.
                presentation.path.append(.newPlace(hike, spot))
            }
        )
        .showing(line, of: hike, in: appModel)
    }

    /// *Places Nearby*, over the recording screen, on the same terms.
    func placesNearbyDestination(of hike: Hike, session: HikePlacesNearbySession) -> some View {
        HikePlacesNearbyView(
            hike: hike,
            around: placePins.around,
            mapController: mapController,
            placePins: placePins,
            photoPins: photoPins,
            session: session,
            line: { [recorder = hikeRecorder] in recorder.trace.recordedCoordinates },
            position: { [recorder = hikeRecorder] in
                PhotoTrailAnchor.recordingCoordinate(recorder.lastAcceptedPoint)
            },
            hasFix: { [recorder = hikeRecorder] in recorder.stats.pointCount > 0 },
            onShowMap: presentation.makeRoomForTheMap,
            onOpenPhoto: { photo in openGallery(of: hike, at: photo.id) },
            onAddPlace: { spot in
                presentation.makeRoomForTheMap()
                // The path last: the press arrives from the map, not as a
                // tap's action — see ``SheetPresentation/path``.
                presentation.path.append(.newPlace(hike, spot))
            }
        )
        // The closures above make every copy a new view: see
        // `HikePlacesNearbyView+Equatable.swift`.
        .equatable()
    }

    /// A place's screen. What its *Edit* form holds is kept by the presentation,
    /// so a rotation does not close it.
    func placeDestination(_ placeID: UUID, of hike: Hike, session: HikePlaceEditSession) -> some View {
        let line = presentation.hikeInteraction(for: hike).line
        return HikePlaceView(
            hike: hike,
            placeID: placeID,
            line: line,
            session: session,
            mapController: mapController,
            photoCapture: photoCapture,
            photoPins: photoPins,
            placePins: placePins,
            onShowOnMap: presentation.makeRoomForTheMap,
            onOpenPhoto: { photo in openGallery(of: hike, at: photo.id) },
            onOpenPlace: { placeID in openPlace(placeID, of: hike) }
        )
        .showing(line, of: hike, in: appModel)
    }

    /// Pushes one of a hike's places, or replaces another place's screen, so
    /// tapping from pin to pin does not stack a screen per tap.
    func openPlace(_ placeID: UUID, of hike: Hike) {
        if case let .place(shown, shownID) = presentation.path.last, shown.id == hike.id {
            guard shownID != placeID else { return }
            presentation.path[presentation.path.count - 1] = .place(hike, placeID)
        } else {
            presentation.path.append(.place(hike, placeID))
        }
    }

    /// *Add Place*, at the spot the pill resolved. Adding replaces the form with
    /// the new place's screen, so back from there is the hike. What the form holds
    /// is kept by the presentation, so a rotation does not empty it.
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
    /// Has `line` show `hike` from here on, for a screen that may have no hike's
    /// screen under it. Over a hike's own, asking again changes nothing.
    func showing(_ line: ShownLine, of hike: Hike?, in model: OpenHikesModel) -> some View {
        task {
            guard let hike else { return }
            line.show(hike, selection: model.selectedLine, followedBy: model.selectedLineStoreWatch)
        }
    }
}

// MARK: - Totals

extension MapSheet {
    /// One of *Totals*' records, pushed over the totals. A second tap before the
    /// push lands would otherwise stack the hike twice.
    func openRecord(_ hike: Hike) {
        guard presentation.path.last != .hike(hike) else { return }
        selectedHike = hike
        presentation.path.append(.hike(hike))
    }
}
