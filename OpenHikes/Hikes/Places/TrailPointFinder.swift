//
//  TrailPointFinder.swift
//  OpenHikes
//
//  The maker's *Search this area*: the one tap that asks what OpenStreetMap has
//  near the trail being drawn. The places screens use it too.
//
//  What is found goes onto the draft at once, and a place that is not wanted is
//  removed from its card. When Overpass refuses, the places come from
//  ``TrailPointStore`` and the caption still says the search was refused.
//
//  **One tap, one search, and never a pan.** Overpass gives an address a few
//  slots, which the maker's legs can need too. A second tap while a search is
//  out is refused, and nothing here may ever block drawing.
//

import CoreLocation
import Foundation
import MapKit
import Observation
import OpenHikesData
import os

/// The caption under the maker's *Search this area*. An outage is a failure and
/// wears the warning glyph. An empty area is an answer and does not.
nonisolated enum TrailPointNotice: Equatable, Sendable {
    /// OpenStreetMap answered, and the trail already holds every place it
    /// named. Not ``nothingHere``, which would send the hiker to another area
    /// for places whose pins are on the screen.
    case everythingHeld
    case nothingHere
    case outage(CuratedTrailOutage)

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

    /// One short line about a refusal. The *busy* sentence is word for word
    /// ``CuratedTrailOutage``'s, so that it is translated once. The others name
    /// what this pill asks about.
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

    /// Draws the pill's spinner.
    private(set) var isSearching = false

    private(set) var notice: TrailPointNotice?

    /// The part of the map the hiker can see, while it is small enough to ask
    /// about: see ``regionDidSettle(_:)``.
    private(set) var searchableArea: CommunitySearchArea?

    /// Whether this launch can ask at all. False under tests.
    var isAvailable: Bool { source != nil }

    /// Whether the pill can be tapped. False with every switch off too.
    var canSearch: Bool { searchableArea != nil && !isSearching && !filter.shown.isEmpty }

    /// Whether a search waits only for a kind to be switched on.
    var needsKind: Bool { isAvailable && filter.shown.isEmpty }

    /// Which kinds of place a search asks for: the maker's switches.
    let filter: TrailPlaceFilter

    /// Where a search asks. Every place search in the app reads this one, so
    /// that all go through one ``OverpassConversation`` and its rate-limit
    /// gate.
    @ObservationIgnored let source: (any TrailPointSourcing)?
    /// The search in flight. Readable so that a suite can wait for a dropped
    /// search to end before saying it added nothing.
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    @ObservationIgnored private var deliver: (([TrailPlace]) -> Void)?

    init(source: (any TrailPointSourcing)? = nil, filter: TrailPlaceFilter = TrailPlaceFilter(defaults: nil)) {
        self.source = source
        self.filter = filter
    }

    nonisolated deinit { /* intentionally empty */ }

    /// Where an answer goes: set by the maker's controller, and by each places
    /// screen as it claims the map, which takes it back with `nil`.
    func onFound(_ deliver: (([TrailPlace]) -> Void)?) {
        self.deliver = deliver
    }

    /// Takes the part of the map the hiker can see, the map above the sheet,
    /// and offers a search only while it is within the ceiling.
    ///
    /// The rectangle goes with the circle
    /// (``CommunitySearchArea/visibleSpan``), or the search would ask about the
    /// square around the circle, under the sheet and past both sides of the
    /// screen.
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
    /// than twice ``TrailPointQuery/maximumRadiusMeters``.
    ///
    /// A pill's tap asks this too, because a region it hands over that this
    /// refuses would dim the pill and ask nothing: see
    /// ``MapView/Coordinator/areaSearchRegionForTap(of:within:)``. Written as
    /// "within", so that a radius that is not a number is refused.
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

    /// Asks what is in `area` and not where the map last settled, for *Places
    /// Nearby*, which has just asked the map to show `area` and must not wait
    /// for the camera. Refused like any other search, and answers whether it
    /// asked.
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

    /// Drops a search in flight and the caption, as the maker does when it
    /// closes.
    func clear() {
        task?.cancel()
        task = nil
        if isSearching { isSearching = false }
        if notice != nil { notice = nil }
    }

    private enum Outcome {
        /// What is offered, and what was answered before the places already
        /// held were taken out, which tells an empty area from one whose places
        /// are all on the trail.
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
        // any of its limit on a kind that is switched off: a source is only
        // asked to leave the others out.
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

    /// Hands over what landed, less any kind switched off while it was out:
    /// that switch has taken its pins off the map, and this must not put them
    /// back.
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
    /// otherwise whether the area is empty or the trail holds all of it.
    private static func notice(offering places: [TrailPlace], answered: Bool) -> TrailPointNotice? {
        guard places.isEmpty else { return nil }
        return answered ? .everythingHeld : .nothingHere
    }
}
