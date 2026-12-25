//
//  CommunityNearbyAnswer.swift
//  OpenHikes
//
//  Which sources a nearby question asks, and what the OpenStreetMap half of its
//  answer came to.
//
//  That half's failure is reported beside the rows and never thrown: the
//  published hikes that did arrive are a real list, and a `429` from Overpass
//  must not disown it.
//

import Foundation
import OpenHikesData

/// Which sources a nearby question reaches. The published hikes are always
/// asked; this decides whether OpenStreetMap is asked beside them.
///
/// A parameter on the question rather than a setting on the transport, which
/// every caller shares and two requests in flight could disagree about.
nonisolated enum CommunityNearbyScope: Equatable, Sendable {
    /// The published hikes alone: what a request the hiker did not make asks,
    /// the refill after a block above all.
    case publishedOnly
    /// The published hikes and the OpenStreetMap routes beside them: what a
    /// hiker looking for trails asks, by opening the *Community* tab, with
    /// *Search this area* or with *Try Again*.
    ///
    /// Opening the tab asks both halves, or the list would open looking empty
    /// wherever the routes are the answer.
    case withCuratedTrails
}

/// Why there are no OpenStreetMap trails in an answer that asked for them. Not
/// a ``CommunityFailure``, which is drawn over the rows.
nonisolated enum CuratedTrailOutage: Equatable, Sendable {
    /// Overpass could not serve this now: no free slot, a gateway's refusal, or
    /// a query it gave up part-way through.
    ///
    /// Apart from ``unavailable``, which a hiker reads as being offline. Here
    /// the answer is to tap again in a moment.
    case busy
    /// Overpass asked us to stop for this long, counted from when the answer
    /// landed. A later tap is refused with a figure worked out afresh.
    case rateLimited(retryAfter: TimeInterval)
    /// Anything else: no network, a timeout, an answer that could not be read,
    /// or a search too wide for Overpass that the pre-built squares could not
    /// answer. See ``CuratedTrailSearchRefusal``.
    case unavailable

    /// The outage `error` amounts to, or `nil` for a cancellation: a search
    /// that was replaced is not one to report.
    ///
    /// A cancellation has two spellings, `CancellationError` and
    /// `URLError(.cancelled)`. See ``RequestCancellation``.
    init?(_ error: any Error) {
        if RequestCancellation.covers(error) { return nil }
        guard let overpass = error as? TrailGraphProviderError else {
            self = .unavailable
            return
        }
        if case .rateLimited(let retryAfter) = overpass {
            self = .rateLimited(retryAfter: retryAfter)
            return
        }
        self = OverpassRequest.isMomentarilyBusy(overpass) ? .busy : .unavailable
    }

    /// The caption under *Search this area*. It names OpenStreetMap, so that it
    /// casts no doubt on the community hikes in the list. Short, because it is
    /// drawn over the map at any text size.
    var text: String {
        switch self {
        case .busy:
            return String(localized: "OpenStreetMap is busy · try again")
        case .rateLimited(let retryAfter):
            guard let wait = Self.wait(retryAfter) else {
                return String(localized: "OpenStreetMap trails rate-limited")
            }
            return String(localized: "OpenStreetMap trails rate-limited · \(wait)")
        case .unavailable:
            return String(localized: "OpenStreetMap trails unavailable")
        }
    }

    /// `retryAfter` as "1 min", or `nil` once there is nothing left to wait.
    /// One unit, rounded up, so that a wait is never reported as already over.
    /// ``TrailPointNotice`` says the same figure.
    static func wait(_ retryAfter: TimeInterval) -> String? {
        guard retryAfter > 0 else { return nil }
        // `Int(.infinity)` traps, so the number is bounded before it is a
        // `Duration`.
        let seconds = min(retryAfter, TimeInterval(RetryAfterHeader.maximumDelay.components.seconds))
        return Duration.seconds(Int(seconds.rounded(.up)))
            .formatted(
                .units(allowed: [.minutes, .seconds], width: .abbreviated, maximumUnitCount: 1)
            )
    }
}

/// The caption under *Search this area*: what the last search that asked
/// OpenStreetMap has to say.
///
/// An outage is a failure, whether it cost all of the area's trails or some of
/// them, and wears the warning glyph. An empty area is an answer and must not:
/// the hiker looks somewhere else.
nonisolated enum CuratedTrailNotice: Equatable, Sendable {
    /// Some of the area's trails are in the list, and the rest could not be
    /// had, for this reason.
    case incomplete(CuratedTrailOutage)
    /// OpenStreetMap answered, and there are no waymarked day hikes here.
    case noTrailsHere
    /// OpenStreetMap could not be reached, or asked us to wait.
    case outage(CuratedTrailOutage)

    /// The line itself. A part says *some*, because the list under it has
    /// trails in it. A busy or a rate-limited Overpass keeps its own sentence,
    /// which says what to do.
    var text: String {
        switch self {
        case .noTrailsHere:
            String(localized: "No OpenStreetMap trails here — try another area")
        case .outage(let outage):
            outage.text
        case .incomplete(.unavailable):
            String(localized: "Some OpenStreetMap trails unavailable")
        case .incomplete(let outage):
            outage.text
        }
    }

    var symbolName: String {
        switch self {
        case .noTrailsHere: "mappin.slash"
        case .outage, .incomplete: "exclamationmark.triangle.fill"
        }
    }

    /// Whether something went wrong, which is what colors the glyph.
    var isWarning: Bool {
        switch self {
        case .noTrailsHere: false
        case .outage, .incomplete: true
        }
    }

    /// The three together, as the pill draws them. See ``MapCaptionNotice``.
    var caption: MapCaptionNotice {
        MapCaptionNotice(text: text, symbolName: symbolName, isWarning: isWarning)
    }

    /// What of this caption comes back with the rows when the hiker returns to
    /// the tab, which asks nothing again. See
    /// ``CommunityBrowser/startBrowsing()``.
    ///
    /// Only that the rows are a part, or they would read as the area's whole
    /// answer. Why the rest was missing, and for how long, was true at the
    /// search.
    var keptWithRows: Self? {
        switch self {
        case .incomplete: .incomplete(.unavailable)
        case .noTrailsHere, .outage: nil
        }
    }
}

/// What the OpenStreetMap half of a nearby answer came to. One value, so that
/// no caller can read two fields in disagreement.
nonisolated enum CuratedTrailOutcome: Equatable, Sendable {
    /// The question did not ask about OpenStreetMap, so there is nothing to
    /// report and nothing on screen to clear.
    case notAsked
    /// The listing pass, or the geometry pass behind it, could not be made.
    case outage(CuratedTrailOutage)
    /// Part of the area answered from the pre-built squares, and nothing could
    /// answer for the rest, for this reason. See ``CuratedListing/gap``.
    case partial(CuratedTrailOutage)
    /// The listing pass answered, with this many routes near the area.
    ///
    /// What was listed, not how many rows the answer carries: the merge spends
    /// the page on published hikes first, and counting rows would call an area
    /// full of trails empty. See
    /// ``MergedCommunityTransport/merge(published:curated:limit:)``.
    case trails(Int)

    /// What to draw beside *Search this area*, or `nil` when the answer needs
    /// no sentence: trails that arrived are in the list.
    var notice: CuratedTrailNotice? {
        switch self {
        case .notAsked:
            nil
        case .outage(let outage):
            .outage(outage)
        case .partial(let gap):
            .incomplete(gap)
        case .trails(let count):
            count == 0 ? .noTrailsHere : nil
        }
    }
}

/// A nearby answer: the rows, the lines that came with them, and what the
/// OpenStreetMap half had to say.
nonisolated struct CommunityNearbyAnswer: Equatable, Sendable {
    /// The published hikes and, when the question asked for them, the curated
    /// routes, already merged and in order. See ``MergedCommunityTransport``.
    var listings: [CommunityListing]
    /// The curated rows' lines by listing, thinned by
    /// ``CommunityRouteOutline``. A route whose line was refused has none. Nor
    /// has a published hike, whose line is on another record and takes a
    /// request of its own (``CommunityTransporting/outlines(for:)``).
    var outlines: [String: [RouteCoordinate]]
    /// ``CuratedTrailOutcome/notAsked`` for a transport with one source behind
    /// it.
    var curated: CuratedTrailOutcome

    init(
        listings: [CommunityListing],
        outlines: [String: [RouteCoordinate]] = [:],
        curated: CuratedTrailOutcome = .notAsked
    ) {
        self.listings = listings
        self.outlines = outlines
        self.curated = curated
    }
}
