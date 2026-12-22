//
//  TrailPointFinder.swift
//  OpenHikes
//
//  What OpenStreetMap has to say about the ground near the trail being drawn,
//  and the one tap that asks.
//
//  The map can **tell a hiker** what is there — the waterfall a hundred
//  metres off the line, the spring on the climb, the hut at the saddle. It is
//  the difference between a drawing tool and a planning one.
//
//  A stable `@Observable` reference type for the reason ``TrailDraft`` is one:
//  the pill is a UIKit control on the map and the controller that acts on the
//  answer is not, and both read this.
//
//  ## What is found goes on the trail
//
//  A search's answer is handed to the controller, which adds it to the draft
//  as its places — pins on the map, and a place sheet on each where a hiker
//  reads what OpenStreetMap says about it and removes what they do not want. There is no provisional tier: an offer
//  the hiker had to tap to accept was a second kind of pin meaning *not yet*,
//  and the place sheet already has *Remove*.
//
//  ## Except when Overpass refuses, and this device already knows something
//
//  Then the places come off the disk instead — see ``TrailPointStore``, which
//  is what a successful search writes — and the caption under the pill still
//  says the search was refused. It is the same bargain the curated list makes
//  one feature over: three of five first attempts came back `504` the day this
//  was measured, and the twenty places a valley answered with an hour ago beat
//  nothing.
//
//  ## One tap, one request, and never a pan
//
//  Behind a button for the reason *Search this area* is: Overpass allows a
//  handful of slots per address, this app is one of thousands asking, and the
//  editor already spends one request per leg. A search that followed the map
//  would spend one per pan on top of that. So the pill is the whole of what
//  asks, a second tap while one is out is refused, and **nothing here may ever
//  block drawing**.
//

import CoreLocation
import Foundation
import MapKit
import Observation
import OpenHikesData
import os

/// The caption under the maker's *Search this area*: what the last search has
/// to say for itself.
///
/// Two kinds of sentence rather than one, for the reason
/// ``CuratedTrailNotice`` draws the same distinction one feature over: an
/// outage is a failure, wears the warning glyph and is answered by waiting; an
/// area with nothing mapped in it is not a failure at all and is answered by
/// looking somewhere else. Flattening them would put a warning triangle on a
/// perfectly good answer.
///
/// Its own type rather than ``CuratedTrailNotice`` because every sentence
/// differs: that one says *trails*, and this is about what is on the ground
/// beside one. What the two share is the shape they reach the pill in — see
/// ``MapCaptionNotice``.
nonisolated enum TrailPointNotice: Equatable, Sendable {
    /// OpenStreetMap answered, and every place it named is one the trail
    /// already holds. Not ``nothingHere``: that sends the hiker to another
    /// area for places whose pins are on the screen.
    case everythingHeld
    /// OpenStreetMap answered, and there is nothing here worth offering.
    case nothingHere
    /// OpenStreetMap could not be reached, or asked us to wait.
    case outage(CuratedTrailOutage)

    /// The sentence, the glyph and whether it is a warning.
    var caption: MapCaptionNotice {
        switch self {
        case .nothingHere:
            MapCaptionNotice(
                text: String(localized: "Nothing mapped here — try another area"),
                symbolName: "mappin.slash",
                isWarning: false
            )
        case .everythingHeld:
            MapCaptionNotice(
                text: String(localized: "Every place mapped here is already on the trail"),
                symbolName: "checkmark.circle",
                isWarning: false
            )
        case .outage(let outage):
            MapCaptionNotice(
                text: Self.text(of: outage),
                symbolName: "exclamationmark.triangle.fill",
                isWarning: true
            )
        }
    }

    /// One short line about a refusal.
    ///
    /// The *busy* sentence is word for word ``CuratedTrailOutage``'s, because
    /// it is the same sentence about the same server and two translations of
    /// it would be two ways of saying one thing. The other two are not: those
    /// name *trails*, which is the half of OpenStreetMap this pill is not
    /// asking about.
    private static func text(of outage: CuratedTrailOutage) -> String {
        switch outage {
        case .busy:
            return String(localized: "OpenStreetMap is busy · try again")
        case .rateLimited(let retryAfter):
            guard let wait = CuratedTrailOutage.wait(retryAfter) else {
                return String(localized: "OpenStreetMap rate-limited")
            }
            return String(localized: "OpenStreetMap rate-limited · \(wait)")
        case .unavailable:
            return String(localized: "OpenStreetMap unavailable")
        }
    }
}

/// Runs one place search at a time and hands over what it finds, keeping none
/// of it.
@MainActor
@Observable
final class TrailPointFinder {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    /// Whether a search is out. Draws the pill's spinner.
    private(set) var isSearching = false

    /// What the last search has to say for itself, or `nil`.
    private(set) var notice: TrailPointNotice?

    /// The part of the map the hiker can see, when it is small enough to ask
    /// about — see ``regionDidSettle(_:)``.
    private(set) var searchableArea: CommunitySearchArea?

    /// Whether this launch can ask at all. False under tests, which reach no
    /// network.
    var isAvailable: Bool { source != nil }

    /// Whether the pill can be tapped. False with every switch off as well as
    /// while the map is too wide or a search is out: there is nothing left to
    /// ask for.
    var canSearch: Bool { searchableArea != nil && !isSearching && !filter.shown.isEmpty }

    /// Whether a search waits only for a kind: this launch can ask, and every
    /// kind is switched off.
    var needsKind: Bool { isAvailable && filter.shown.isEmpty }

    /// Which kinds of place a search asks for — the maker's switches.
    let filter: TrailPlaceFilter

    /// Where a search asks. Read by the app model too — see
    /// ``OpenHikesModel/placeSource`` — so every place search in the app goes
    /// through one ``OverpassConversation`` and its rate-limit gate.
    @ObservationIgnored let source: (any TrailPointSourcing)?
    /// The search in flight. Readable as a test seam, so a suite can wait for
    /// a dropped search to have run to its end before saying it added nothing.
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    @ObservationIgnored private var deliver: (([TrailPlace]) -> Void)?

    init(source: (any TrailPointSourcing)? = nil, filter: TrailPlaceFilter = TrailPlaceFilter(defaults: nil)) {
        self.source = source
        self.filter = filter
    }

    nonisolated deinit { /* intentionally empty */ }

    /// Where an answer goes: set once by the maker's controller, and by each
    /// places screen as it claims the map, which takes it back with `nil` —
    /// see ``TrailPlacesAround/detach(token:)``.
    func onFound(_ deliver: (([TrailPlace]) -> Void)?) {
        self.deliver = deliver
    }

    /// Takes the part of the map the hiker can see — the map above the sheet,
    /// which is what `MapView.Coordinator` hands over at a settle and at the
    /// pill's tap, see `MapCoordinator+AreaSearchRegion.swift` — and offers a
    /// search only while it is within the ceiling.
    ///
    /// The rectangle goes with the circle, so what Overpass is asked about is
    /// the map on screen — see ``CommunitySearchArea/visibleSpan``. Without it
    /// the search asked about the square around the circle, which was the
    /// square around the whole map: as wide as the screen is tall, under the
    /// sheet and past both sides of the screen. The middle is the middle of
    /// what is visible too, which is what a search with no line to rank
    /// against keeps the nearest places to — see ``TrailPointRanking``.
    ///
    /// The maker's photograph search is handed the same area. Commons takes
    /// only a circle, so it is asked about the one through the rectangle's
    /// corners, which this circle falls short of — see ``CommonsAreaPhotos``.
    func regionDidSettle(_ region: MKCoordinateRegion) {
        guard Self.isWithinCeiling(region) else {
            guard searchableArea != nil else { return }
            searchableArea = nil
            return
        }
        let area = CommunitySearchArea(
            coordinate: region.center,
            radiusMeters: CommunityQueryPolicy.visibleRadiusMeters(for: region),
            visibleSpan: CommunitySearchArea.Span(
                latitudeDelta: region.span.latitudeDelta,
                longitudeDelta: region.span.longitudeDelta
            )
        )
        guard searchableArea != area else { return }
        searchableArea = area
    }

    /// Whether `region` is narrow enough to ask about: its longer side no more
    /// than twice ``TrailPointQuery/maximumRadiusMeters``, measured as
    /// ``CommunityQueryPolicy/visibleRadiusMeters(for:)`` measures it.
    ///
    /// Shared with the pills' taps, not only ``regionDidSettle(_:)``. A region
    /// a tap hands over has to be one this accepts, or the finder drops its
    /// area, dims the pill it came from and asks nothing — see
    /// ``MapView/Coordinator/areaSearchRegionForTap(of:within:)``. Written as
    /// "within" for the reason the community's ceiling is: a region whose
    /// radius is not a number is refused rather than searched.
    static func isWithinCeiling(_ region: MKCoordinateRegion) -> Bool {
        let radius = CommunityQueryPolicy.visibleRadiusMeters(for: region)
        return radius > 0 && radius <= TrailPointQuery.maximumRadiusMeters
    }

    /// Asks what is in the visible area, ranked against `route` and leaving out
    /// anything already `placed`.
    func search(along route: [RouteCoordinate], avoiding placed: [TrailPlace]) {
        guard let area = searchableArea, canSearch else { return }
        search(in: area, along: route, avoiding: placed)
    }

    /// Asks what is in `area` rather than in the area the map last settled
    /// on — for a screen that has just asked the map to show `area` and must
    /// not wait for the camera to arrive before asking. *Places Nearby* is the
    /// one: see ``HikePlacesNearbyView``. Still one request, and still refused
    /// while one is out or past ``TrailPointQuery/maximumRadiusMeters``.
    /// Answers whether it asked, so a screen that must ask again once the one
    /// out has landed knows this one was refused.
    @discardableResult func search(
        in area: CommunitySearchArea,
        along route: [RouteCoordinate],
        avoiding placed: [TrailPlace]
    ) -> Bool {
        guard let source, !isSearching, !filter.shown.isEmpty,
              area.radiusMeters > 0, area.radiusMeters <= TrailPointQuery.maximumRadiusMeters
        else { return false }
        let symbols = filter.shown
        isSearching = true
        task?.cancel()
        task = Task { [weak self] in
            let outcome = await Self.answer(
                from: source,
                near: area,
                showing: symbols,
                along: route,
                avoiding: placed
            )
            guard let self, !Task.isCancelled else { return }
            receive(outcome)
        }
        return true
    }

    func dismissNotice() {
        guard notice != nil else { return }
        notice = nil
    }

    /// Drops a search in flight and the caption — what the maker closing does.
    func clear() {
        task?.cancel()
        task = nil
        if isSearching { isSearching = false }
        if notice != nil { notice = nil }
    }

    private enum Outcome {
        /// What is offered, and what the answer held of the kinds asked for
        /// before the places already held were taken out — which is what
        /// tells an empty area from one whose places are all on the trail.
        case found([TrailPlace], answered: [TrailPlace])
        case refused(CuratedTrailOutage, standingIn: [TrailPlace])
        case cancelled
    }

    private static func answer(
        from source: any TrailPointSourcing,
        near area: CommunitySearchArea,
        showing symbols: Set<TrailPlaceSymbol>,
        along route: [RouteCoordinate],
        avoiding placed: [TrailPlace]
    ) async -> Outcome {
        // Filtered here as well as in the request, before the ranking spends
        // any of its forty on a kind that is switched off: the store answers
        // with whatever it kept, under the symbol it was drawn as when it was
        // kept, and a source is only asked to leave the others out. A refusal's
        // stand-in is asked for the same kinds, so that none of the places it
        // reads goes to a kind this then throws away (see
        // ``TrailPointSourcing/cachedPlaces(near:showing:limit:)``).
        let wanted = { (place: TrailPlace) in place.symbol.map(symbols.contains) ?? true }
        do {
            let found = try await source.places(near: area, showing: symbols).filter(wanted)
            return .found(
                await TrailPointRanking.offered(from: found, along: route, in: area, excluding: placed),
                answered: found
            )
        } catch {
            guard let outage = CuratedTrailOutage(error) else { return .cancelled }
            let stored = await source
                .cachedPlaces(near: area, showing: symbols, limit: TrailPointQuery.maximumStoredResults)
                .filter(wanted)
            return .refused(
                outage,
                standingIn: await TrailPointRanking.offered(
                    from: stored,
                    along: route,
                    in: area,
                    excluding: placed
                )
            )
        }
    }

    /// Hands over what landed, less any kind switched off while it was out —
    /// a switch turned off takes its pins off the map, and a search that
    /// landed a moment later must not put them back.
    private func receive(_ outcome: Outcome) {
        isSearching = false
        switch outcome {
        case .cancelled:
            return
        case let .found(found, answered):
            let places = found.filter(filter.admits)
            notice = Self.notice(offering: places, answered: answered.contains(where: filter.admits))
            deliver?(places)
        case let .refused(outage, standingIn):
            Self.logger.info(
                """
                A place search was refused: \
                \(String(describing: outage), privacy: .public); \
                adding \(standingIn.count, privacy: .public) places already on this device.
                """
            )
            notice = .outage(outage)
            deliver?(standingIn.filter(filter.admits))
        }
    }

    /// What a search that landed says: nothing when it offers places, and
    /// when it offers none, whether the area is empty or only holds what the
    /// trail already has.
    private static func notice(offering places: [TrailPlace], answered: Bool) -> TrailPointNotice? {
        guard places.isEmpty else { return nil }
        return answered ? .everythingHeld : .nothingHere
    }
}
