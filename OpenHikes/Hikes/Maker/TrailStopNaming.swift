//
//  TrailStopNaming.swift
//  OpenHikes
//
//  What a stop nobody named is called.
//
//  **A description, never a choice.** The answer comes a second after the
//  stop goes down. It goes in through
//  ``TrailDraft/describe(waypointWith:as:)``, which moves no leg and never
//  overwrites a name, and ``TrailDraft/move(waypointAt:to:)`` drops it,
//  because it was about the old spot.
//
//  **One request at a time, and once per spot.** Five questions at once from
//  one phone earn a rate limit. A refusal is not asked again until the maker
//  is reopened. A spot is the stop's id *and* where it stands
//  (``TrailStopQuestion``): a dragged stop keeps its id and has to be asked
//  about again, and ``TrailDraftController`` refuses an answer about the spot
//  it left.
//
//  `MKReverseGeocodingRequest` answers on iOS 26 and later, and `CLGeocoder`
//  below it (``ReverseGeocode``). Their answers stand in different places, so
//  ``TrailStopName/here(_:at:)`` reads them by different rules.
//

import Algorithms
import CoreLocation
import Foundation
import MapKit
import OpenHikesData
import os

/// What MapKit knows about a coordinate, or `nil` for a lookup that found
/// nothing. A suite hands the maker a stub, or nothing: see *Deliberate test
/// seams* in `AGENTS.md`.
@MainActor
protocol TrailStopNaming {
    func mapItem(at coordinate: CLLocationCoordinate2D) async -> MKMapItem?
}

/// MapKit's answer to *what is here*.
@MainActor
struct MapKitTrailStopNaming: TrailStopNaming {
    func mapItem(at coordinate: CLLocationCoordinate2D) async -> MKMapItem? {
        let location = CLLocation(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        // `nil` for a location MapKit will not accept.
        guard let request = ReverseGeocode(location: location) else {
            return nil
        }
        return try? await request.mapItems.first
    }
}

/// Which of the things MapKit says about a place a row reads.
///
/// **`MKMapItem.name` is never empty.** Assigned `nil`, it hands back a
/// localized placeholder, "Unknown Location", which cannot be told from a name.
/// So ``chosen(_:)``, for a search result, may use the name, and
/// ``here(_:at:)``, for a coordinate, never does.
///
/// **An answer can be about somewhere else.** Where MapKit has no address near
/// a point it answers with the whole area, placed at the area's middle: every
/// pin in the forest above the Traunsee is "4810 Gmunden". Of fifty random
/// Alpine spots, thirty came back as a postcode and six as a park or a
/// municipality, 0.4 to 25 km away, all but two of them beyond
/// ``farthestAnswerMeters``. The street addresses stood within 70 m and the
/// named things within 570 m. The place sheet's ``address(of:)`` has no such
/// limit, because it says *where* a spot is.
nonisolated enum TrailStopName {
    /// How far MapKit's answer may stand from a spot and still name it.
    static let farthestAnswerMeters: CLLocationDistance = 1000

    /// The best line for a place chosen in the search: its name, and its
    /// address only if MapKit does not name it.
    static func chosen(_ item: MKMapItem?) -> String? {
        guard let item else { return nil }
        return first(of: [item.name, shortAddress(of: item), item.fullAddressLine])
    }

    /// The whole address, for the place sheet.
    static func address(of item: MKMapItem) -> String? {
        first(of: [item.fullAddressLine, shortAddress(of: item)])
    }

    /// The best line for a coordinate nobody named: the address, and never the
    /// name. `nil` for an item with no address, and for one standing further
    /// than ``farthestAnswerMeters`` away. "Stop 2" says more than a
    /// placeholder, and does not repeat the row above.
    ///
    /// Below iOS 26 Core Location puts every answer at the spot itself, so its
    /// distance says nothing, and ``here(_:)`` reads what the answer is.
    static func here(_ item: MKMapItem?, at coordinate: CLLocationCoordinate2D) -> String? {
        guard let item else { return nil }
        guard #available(iOS 26.0, *) else {
            return here(EarlierAnswer(item.placemark))
        }
        let spot = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard item.location.distance(from: spot) <= farthestAnswerMeters else { return nil }
        return first(of: [shortAddress(of: item), item.fullAddressLine])
    }

    /// What Core Location says about a spot, in the fields ``here(_:)`` reads.
    /// Its own type, so that a suite can build it on any release.
    nonisolated struct EarlierAnswer: Equatable {
        var name: String?
        var thoroughfare: String?
        var areaOfInterest: String?
        var locality: String?
    }

    /// The same line below iOS 26. An area of interest or a street address is
    /// what stands at the spot. An answer with neither is only the postcode or
    /// the municipality the spot is in.
    static func here(_ answer: EarlierAnswer) -> String? {
        if let feature = answer.areaOfInterest {
            return first(of: [joined(feature, answer.locality)])
        }
        guard let street = answer.thoroughfare else { return nil }
        return first(of: [joined(answer.name ?? street, answer.locality)])
    }

    private static func joined(_ place: String, _ locality: String?) -> String {
        guard let locality, !locality.isEmpty, locality != place else { return place }
        return "\(place), \(locality)"
    }

    /// MapKit's short address, without the empty part it has for a place with
    /// no street, as in "Traunstein,, Gmunden".
    private static func shortAddress(of item: MKMapItem) -> String? {
        item.shortAddressLine.map { address in
            address
                .split(separator: ",", omittingEmptySubsequences: false)
                .filter { !$0.allSatisfy(\.isWhitespace) }
                .joined(separator: ",")
        }
    }

    /// The first candidate with anything in it, bounded where it enters as
    /// every name is (``HikeTitle``).
    private static func first(of candidates: [String?]) -> String? {
        candidates.firstNonNil { BoundedText.bounded($0, to: .title) }
    }
}

nonisolated extension TrailStopName.EarlierAnswer {
    init(_ placemark: CLPlacemark) {
        self.init(
            name: placemark.name,
            thoroughfare: placemark.thoroughfare,
            areaOfInterest: placemark.areasOfInterest?.first,
            locality: placemark.locality
        )
    }
}

/// One lookup: which point, and where it stood when it was asked about. See the
/// file header.
nonisolated struct TrailStopQuestion: Hashable, Sendable {
    let id: UUID
    let latitude: Double
    let longitude: Double

    init(_ waypoint: TrailWaypoint) {
        id = waypoint.id
        latitude = waypoint.latitude
        longitude = waypoint.longitude
    }

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// The queue in front of the places a stop's name is looked for, and the record
/// of what has been asked. ``TrailDraftController`` writes the answers, because
/// a name has to be persisted as it lands.
///
/// A name is looked for in this order:
///
/// 1. **A named place within reach**, from the app's own place squares. A hut
///    nearby names a hillside better than an address down the valley.
/// 2. **Apple's address**, where ``TrailStopName/here(_:at:)`` accepts it.
/// 3. **The path or hiking route the spot is on**, from the trail graph.
///
/// With none, the row reads the stop's height, which is asked for every stop
/// (``TrailStopLine``).
///
/// **The path is asked about again once its graph has come.** The graph is read
/// only where the device has it, and a stop usually goes down *before* the leg
/// that fetches its region. So a leg that lands asks again for the unnamed
/// stops at its ends (``lookAgainForTrails(in:at:)``), until the graph has
/// answered.
///
/// **What a spot answered is kept**, because a stop moved away and back has
/// lost its name and height, and its spot is not asked about twice.
@MainActor
final class TrailStopNamer {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    /// One thing to ask of the reader.
    private enum Ask {
        /// Everything about a spot: its name, if wanted, and its height.
        case describe(TrailStopQuestion, wantsName: Bool)
        /// Only the path it is on, after a leg landed.
        case trail(TrailStopQuestion)
    }

    /// Finishing the questions ends the task that reads them.
    nonisolated deinit { questions?.finish() }

    private let source: (any TrailStopNaming)?
    private let ground: (any TrailStopGroundReading)?

    /// Every spot this namer is finished with, answered or refused.
    private var settled: Set<TrailStopQuestion> = []

    /// What has been handed to the reader and not yet asked, so that no point
    /// is queued twice.
    private var waiting: Set<TrailStopQuestion> = []

    /// The points nothing named whose graph was not there to read. Each leaves
    /// when the graph has answered, with a name or without.
    private var unnamed: Set<TrailStopQuestion> = []

    /// Those of them asked about again and not yet answered, so that two legs
    /// landing at one stop queue one question.
    private var lookingAgain: Set<TrailStopQuestion> = []

    /// Those of *them* a leg landed at while the question was out. The graph it
    /// brought may have come after the question read none, so one that comes
    /// back empty-handed is put again.
    private var landedMeanwhile: Set<TrailStopQuestion> = []

    /// What each spot answered.
    private var known: [TrailStopQuestion: Known] = [:]

    private struct Known {
        var name: String?
        var heightMeters: Double?
    }

    /// Where questions go, or `nil` when no reader is running.
    private var questions: AsyncStream<Ask>.Continuation?

    /// The one reader, asking the questions in order.
    private var reader: Task<Void, Never>?

    /// How a name reaches the drawing. The controller's, which also writes the
    /// draft down.
    private var apply: ((TrailStopQuestion, String) -> Void)?

    /// How a height reaches the drawing.
    private var measure: ((TrailStopQuestion, Double) -> Void)?

    init(source: (any TrailStopNaming)?, ground: (any TrailStopGroundReading)? = nil) {
        self.source = source
        self.ground = ground
    }

    /// Whether this namer can ask anything: false for a preview and under
    /// tests.
    var canAsk: Bool { source != nil || ground != nil }

    func onNamed(_ apply: @escaping (TrailStopQuestion, String) -> Void) {
        self.apply = apply
    }

    func onMeasured(_ measure: @escaping (TrailStopQuestion, Double) -> Void) {
        self.measure = measure
    }

    /// Asks about every point that has no name or no height and has not been
    /// asked about. Called after each edit to the line, and costs nothing once
    /// every point is settled.
    func nameUnnamed(in waypoints: [TrailWaypoint]) {
        guard canAsk else { return }
        remind(waypoints)
        let wanted = waypoints
            .filter { $0.name.isEmpty || (ground != nil && $0.heightMeters == nil) }
            .map { (question: TrailStopQuestion($0), wantsName: $0.name.isEmpty) }
            .filter { !settled.contains($0.question) && !waiting.contains($0.question) }
        guard !wanted.isEmpty else { return }
        let stream = questions ?? startReading()
        for (question, wantsName) in wanted {
            waiting.insert(question)
            stream.yield(.describe(question, wantsName: wantsName))
        }
    }

    /// Asks again what path the unnamed stops at either end of a leg are on,
    /// once that leg has landed.
    func lookAgainForTrails(in waypoints: [TrailWaypoint], at ends: TrailLegEnds) {
        guard ground != nil, !unnamed.isEmpty else { return }
        let again = waypoints
            .filter { $0.name.isEmpty && ($0.routeCoordinate == ends.start || $0.routeCoordinate == ends.end) }
            .map(TrailStopQuestion.init)
            .filter(unnamed.contains)
        guard !again.isEmpty else { return }
        let stream = questions ?? startReading()
        for question in again {
            guard lookingAgain.insert(question).inserted else {
                landedMeanwhile.insert(question)
                continue
            }
            stream.yield(.trail(question))
        }
    }

    /// Hands a stop what its spot already answered.
    private func remind(_ waypoints: [TrailWaypoint]) {
        for waypoint in waypoints {
            let question = TrailStopQuestion(waypoint)
            guard let answer = known[question] else { continue }
            if waypoint.name.isEmpty, let name = answer.name { apply?(question, name) }
            if waypoint.heightMeters == nil, let height = answer.heightMeters { measure?(question, height) }
        }
    }

    /// Forgets everything in flight and everything asked, when the maker
    /// closes. The record goes too, so that lookups which failed with no signal
    /// get one more try per opening.
    func clear() {
        questions?.finish()
        questions = nil
        reader?.cancel()
        reader = nil
        waiting = []
        settled = []
        unnamed = []
        lookingAgain = []
        landedMeanwhile = []
        known = [:]
    }

    /// A fresh stream and the one task that reads it.
    private func startReading() -> AsyncStream<Ask>.Continuation {
        let (stream, continuation) = AsyncStream.makeStream(of: Ask.self)
        questions = continuation
        reader = Task { [weak self] in
            for await ask in stream {
                guard !Task.isCancelled, let self else { return }
                switch ask {
                case let .describe(question, wantsName):
                    await describe(question, wantsName: wantsName)
                case .trail(let question):
                    await nameByTrail(question)
                }
            }
        }
        return continuation
    }

    /// One spot's name, where it wants one, and its height.
    private func describe(_ question: TrailStopQuestion, wantsName: Bool) async {
        // Settled *before* the answer: a refusal finishes with the point too,
        // and a call arriving mid-request must not queue it again.
        waiting.remove(question)
        settled.insert(question)
        if wantsName {
            let found = await name(for: question)
            guard !Task.isCancelled else { return }
            if let name = found.name {
                known[question, default: Known()].name = name
                apply?(question, name)
            } else {
                Self.logger.info("No name found for a drawn point")
                // A graph that was read has given its answer.
                if found.pathIsUnread { unnamed.insert(question) }
            }
        }
        guard let height = await ground?.height(at: question.clCoordinate), !Task.isCancelled else { return }
        known[question, default: Known()].heightMeters = height
        measure?(question, height)
    }

    /// The first of the three places that has a name for the spot, and, where
    /// none has, whether the graph is still to be read.
    private func name(for question: TrailStopQuestion) async -> (name: String?, pathIsUnread: Bool) {
        let spot = question.clCoordinate
        if let place = Self.bounded(await ground?.placeName(near: spot)) { return (place, false) }
        if let source, let address = TrailStopName.here(await source.mapItem(at: spot), at: spot) {
            return (address, false)
        }
        switch await ground?.trail(at: spot) {
        case .named(let path): return (Self.bounded(path), false)
        case .unread: return (nil, true)
        case .unnamed, nil: return (nil, false)
        }
    }

    /// The second look at a stop's path. A graph that is still not there leaves
    /// the stop waiting for the next leg to land at it.
    private func nameByTrail(_ question: TrailStopQuestion) async {
        let answer = await ground?.trail(at: question.clCoordinate)
        guard !Task.isCancelled else { return }
        lookingAgain.remove(question)
        let landed = landedMeanwhile.remove(question) != nil
        switch answer {
        case .unread:
            // Unless a leg landed at the stop while this was out: its graph is
            // asked about once more, now.
            guard landed, lookingAgain.insert(question).inserted else { return }
            questions?.yield(.trail(question))
        case .unnamed, nil:
            unnamed.remove(question)
        case .named(let path):
            unnamed.remove(question)
            guard let name = Self.bounded(path) else { return }
            known[question, default: Known()].name = name
            apply?(question, name)
        }
    }

    /// Bounded where it enters, as every name is (``HikeTitle``).
    private static func bounded(_ name: String?) -> String? {
        BoundedText.bounded(name, to: .title)
    }
}
