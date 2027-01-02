//
//  MapCoordinator+AreaSearch.swift
//  OpenHikes
//
//  The trail maker and the places screens can open over a selected Community
//  tab. The screen on top owns the search, even if it has no source of places
//  and offers no pill.
//

import MapKit
import UIKit

@MainActor
private enum AreaSearchSource {
    case around(TrailPlacesAround)
    case community(CommunityBrowser)
    case maker(TrailDraftController)

    var identifiers: MapAreaSearchView.Identifiers {
        switch self {
        case .community: .community
        case .maker: .trailPoints
        case .around: .placesAround
        }
    }

    var isSearching: Bool {
        switch self {
        case let .community(browser): browser.isSearching
        case let .maker(maker): maker.isSearchingArea
        case let .around(around): around.finder.isSearching
        }
    }

    var canSearch: Bool {
        switch self {
        case let .community(browser): !browser.isTooFarOut && !browser.isSearching
        case let .maker(maker): maker.canSearchArea
        case let .around(around): around.finder.canSearch
        }
    }

    var caption: MapCaptionNotice? {
        switch self {
        case let .community(browser): browser.curatedNotice?.caption
        case let .maker(maker): maker.finder.notice?.caption
        case let .around(around): around.finder.notice?.caption
        }
    }

    /// What a search that has just ended says. A Community search that failed
    /// leaves an earlier answer's caption up, which is not its own.
    var answer: String? {
        if case let .community(browser) = self, browser.state != .settled { return nil }
        return caption?.text
    }

    func isWithinCeiling(_ region: MKCoordinateRegion) -> Bool {
        switch self {
        case .community: CommunityQueryPolicy.isWithinCeiling(region)
        case .maker, .around: TrailPointFinder.isWithinCeiling(region)
        }
    }

    func search(_ region: MKCoordinateRegion) {
        switch self {
        case let .community(browser):
            browser.regionDidSettle(region)
            browser.searchVisibleArea()
        case let .maker(maker):
            maker.finder.regionDidSettle(region)
            maker.searchNearbyPlaces()
        case let .around(around):
            around.finder.regionDidSettle(region)
            around.searchVisibleArea()
        }
    }

    func dismissNotice() {
        switch self {
        case let .community(browser): browser.dismissCuratedNotice()
        case let .maker(maker): maker.finder.dismissNotice()
        case let .around(around): around.finder.dismissNotice()
        }
    }
}

extension MapView.Coordinator {
    /// Observes the browser and shows, hides, dims, spins or captions the pill,
    /// with no SwiftUI view evaluated.
    ///
    /// `animated` is false for the first pass alone, which arranges a control
    /// nobody has seen yet.
    func observeAreaSearch(_ browser: CommunityBrowser, animated: Bool = false) {
        applyAreaSearch(animated: animated)
        reobserving(self, browser) {
            _ = browser.isBrowsing
            _ = browser.isTooFarOut
            _ = browser.curatedNotice
            _ = browser.isSearching
        } onChange: { coordinator, model in
            coordinator.observeAreaSearch(model, animated: true)
        }
    }

    /// Takes the *Search this area* pill off the map while a callout is open,
    /// and puts it back when one closes. MapKit draws a callout *above* its
    /// pin, so near the top of the map it opens underneath the pill, which
    /// would take the tap that opens the gallery.
    func withdrawAreaSearchForCallout(open: Bool) {
        guard hasOpenCallout != open else { return }
        hasOpenCallout = open
        applyAreaSearch(animated: true)
    }

    /// Asks the map itself whether a callout is still up. Taking a selected
    /// annotation off the map closes its callout, and MapKit does not reliably
    /// report that as a deselection: the pill would stay away for the rest of
    /// the session. So this is called wherever annotations are removed.
    ///
    /// `canShowCallout`, because a route dot left selected has nothing drawn
    /// above it.
    func refreshOpenCallout(on mapView: MKMapView) {
        let open = mapView.selectedAnnotations.contains { annotation in
            mapView.view(for: annotation)?.canShowCallout == true
        }
        withdrawAreaSearchForCallout(open: open)
    }

    /// Shows, hides, dims, spins or captions the pill as the maker and its
    /// finder change. Only a re-registration is `animated`: the first pass
    /// arranges a control nobody has seen.
    func observeTrailPointSearch(_ controller: TrailDraftController, animated: Bool = false) {
        applyAreaSearch(animated: animated)
        reobserving(self, controller) {
            _ = controller.isEditing
            _ = controller.finder.isSearching
            // The photographs are the same tap's other question, so their
            // search spins the same pill.
            _ = controller.photos.isSearching
            _ = controller.finder.searchableArea
            _ = controller.finder.notice
            _ = controller.finder.filter.hidden
            _ = controller.finder.filter.photosShown
            _ = controller.finder.filter.placesShown
        } onChange: { coordinator, model in
            coordinator.observeTrailPointSearch(model, animated: true)
        }
    }

    func applyAreaSearch(animated: Bool) {
        guard let control = areaSearchControl else { return }
        let source = areaSearchSource
        // The search ending and not the caption changing: a second search of an
        // empty area leaves the caption as it was.
        let hasEnded = control.isSearching && source?.isSearching == false
            && control.identifiers == source?.identifiers
        control.identifiers = source?.identifiers
        control.isSearching = source?.isSearching == true
        control.isEnabled = source?.canSearch == true
        control.notice = source?.caption
        control.fadeMapControl(visible: source != nil, restingAlpha: 1, animated: animated)
        syncMapTips(animated: animated)
        if hasEnded, let answer = source?.answer { announce(answer) }
    }

    private var areaSearchSource: AreaSearchSource? {
        if hasOpenCallout { return nil }
        if let maker = trailDraftController, maker.isEditing {
            return maker.finder.isAvailable && maker.finder.filter.placesShown ? .maker(maker) : nil
        }
        if let around = placesAroundMap.around, around.isActive {
            return around.canSearch ? .around(around) : nil
        }
        if let community, community.isBrowsing { return .community(community) }
        return nil
    }

    /// The first-run tip belongs only to Community.
    var isAreaSearchOffered: Bool {
        if case .community = areaSearchSource { return true }
        return false
    }

    /// A push or a pop can change the source before its observation reaches
    /// the pill. A tap meant for one screen must never search another.
    private var displayedSearch: AreaSearchSource? {
        guard let source = areaSearchSource, source.identifiers == areaSearchControl?.identifiers else { return nil }
        return source
    }

    private func searchArea() {
        guard let map, let source = displayedSearch, source.canSearch else { return }
        if case .community = source { controlUsed(retiring: SearchThisAreaTip()) }
        source.search(areaSearchRegionForTap(of: map, within: source.isWithinCeiling))
    }
}

extension MapView.Coordinator {
    /// How much room a *Search this area* pill leaves on each side: enough for
    /// MapKit's compass on the trailing edge, which cannot be anchored against,
    /// and the same on the leading edge to keep the pill centered.
    private static let areaSearchSideClearance: CGFloat = 56

    /// *Search this area*, centered at the top of the map, where the sheet
    /// never reaches it.
    ///
    /// The tap tells the search what is on screen first, with the sheet where
    /// it is now: a settle measures the map above the sheet's middle detent,
    /// and the hiker may have lowered it since. See
    /// `MapCoordinator+AreaSearchRegion.swift`.
    func addAreaSearchControl(
        to mapView: MKMapView,
        alignedTo guide: UILayoutGuide
    ) {
        let control = MapAreaSearchView(
            onTap: { [weak self] in self?.searchArea() },
            onDismissNotice: { [weak self] in self?.displayedSearch?.dismissNotice() }
        )
        areaSearchControl = control
        control.translatesAutoresizingMaskIntoConstraints = false
        control.isHidden = true
        control.alpha = 0
        mapView.addSubview(control)

        NSLayoutConstraint.activate([
            control.topAnchor.constraint(equalTo: guide.topAnchor, constant: MapView.controlInset),
            control.leadingAnchor.constraint(
                equalTo: guide.leadingAnchor,
                constant: Self.areaSearchSideClearance
            ),
            control.trailingAnchor.constraint(
                equalTo: guide.trailingAnchor,
                constant: -Self.areaSearchSideClearance
            ),
        ])
        control.keepNoticeClear(of: guide.topAnchor)
    }
}
