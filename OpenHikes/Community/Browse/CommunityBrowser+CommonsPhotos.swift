//
//  CommunityBrowser+CommonsPhotos.swift
//  OpenHikes
//
//  The *Community* tab's Wikimedia Commons photographs, as the map reads them
//  and as a tap on one leaves it. See ``CommunityCommonsPhotos``.
//

import Foundation
import MapKit

extension CommunityBrowser {
    /// The photographs the map stands on the area the list answers about. Empty
    /// while the tab is away, as ``nearbyListings`` is. Observed by
    /// `MapCommunityAnnotations.swift`.
    var commonsPins: [CommonsPhoto] {
        isBrowsing ? areaPhotos.shown : []
    }

    /// Where a tapped photo pin goes. Set by ``OpenHikesView``, which owns the
    /// sheet's navigation path.
    func onOpenCommonsPhoto(_ open: @escaping (CommonsPhoto) -> Void) {
        openCommonsPhoto = open
    }

    /// Opens a photograph's screen. Called from the map's photo pins.
    func open(_ photo: CommonsPhoto) {
        openCommonsPhoto?(photo)
    }

    /// Where a tapped group of photo pins goes.
    func onOpenCommonsPhotos(_ open: @escaping ([CommonsPhoto]) -> Void) {
        openCommonsPhotos = open
    }

    /// Opens a group's grid, newest first. Called from the map's grouped photo
    /// pins.
    func open(_ group: [CommonsPhoto]) {
        openCommonsPhotos?(group)
    }

    /// The part of a searched `area` the map is showing: what Commons is asked
    /// about.
    ///
    /// Not the area itself, which is never narrower than
    /// ``CommunityQueryPolicy/minimumRadiusMeters``: spread over that, few
    /// photographs would be on a map zoomed in further.
    /// ``WikimediaCommonsSource`` clamps it to what a geosearch reaches.
    static func photoArea(
        of area: CommunitySearchArea,
        showing region: MKCoordinateRegion?
    ) -> CommunitySearchArea {
        guard let region else { return area }
        let visible = CommunityQueryPolicy.visibleRadiusMeters(for: region)
        // The rectangle travels with it, because the photographs are kept
        // inside it. See ``CommonsAreaPhotos``.
        return CommunitySearchArea(
            coordinate: area.coordinate,
            radiusMeters: min(area.radiusMeters, visible),
            visibleSpan: area.visibleSpan
        )
    }
}
