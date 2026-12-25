//
//  TrailStopNaming.swift
//  OpenHikes
//
//  What a stop nobody named is called.
//
//  **A description, never a choice.** It goes in through
//  ``TrailDraft/describe(waypointWith:as:)``, which moves no leg and never
//  overwrites a name, and ``TrailDraft/move(waypointAt:to:)`` drops it,
//  because it was about the old spot.
//
//  **One request at a time, and once per spot.** Five questions at once from
//  one phone earn a rate limit. A spot is the stop's id *and* where it stands
//  (``TrailStopQuestion``), because a dragged stop keeps its id and has to be
//  asked about again. What a spot answered, a refusal too, is kept until the
//  maker closes: a stop moved away and back has lost its name and height.
//

import Algorithms
import CoreLocation
import Foundation
import MapKit
import OpenHikesData
import OrderedCollections
import os

/// What MapKit knows about a coordinate, or `nil` for a lookup that found
/// nothing.
@MainActor
protocol TrailStopNaming {
    func mapItem(at coordinate: CLLocationCoordinate2D) async -> MKMapItem?
}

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

    /// Its name, and its address only if MapKit does not name it.
    static func chosen(_ item: MKMapItem?) -> String? {
        guard let item else { return nil }
        return first(of: [item.name, shortAddress(of: item), item.fullAddressLine])
    }

    static func address(of item: MKMapItem) -> String? {
        first(of: [item.fullAddressLine, shortAddress(of: item)])
    }

    /// The address, and never the name. `nil` for an item with no address, and
    /// for one standing further than ``farthestAnswerMeters`` away: "Stop 2"
    /// says more than a placeholder.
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

    /// An area of interest or a street address is what stands at the spot. An
    /// answer with neither is only the postcode or the municipality the spot is
    /// in.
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

/// Looks for a stop's name, in this order:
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
/// stops at its ends, until the graph has answered.
@MainActor
final class TrailStopNamer {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    private struct Spot {
        var isAsked = false
        /// Whether a name is still to be looked for. No longer once there is
        /// one, or once the graph under the spot was read and had none.
        var wantsName: Bool
        var name: String?
        var heightMeters: Double?
    }

    private let source: (any TrailStopNaming)?
    private let ground: (any TrailStopGroundReading)?

    private var spots: [TrailStopQuestion: Spot] = [:]

    /// The spots to ask about, in turn. Each leaves as its question goes out,
    /// so a leg that lands meanwhile, with a graph the question may have come
    /// too early for, queues it again.
    private var queue: OrderedSet<TrailStopQuestion> = []

    private var reader: Task<Void, Never>?

    private var apply: ((TrailStopQuestion, String) -> Void)?

    private var measure: ((TrailStopQuestion, Double) -> Void)?

    init(source: (any TrailStopNaming)?, ground: (any TrailStopGroundReading)? = nil) {
        self.source = source
        self.ground = ground
    }

    /// False for a preview and under tests.
    var canAsk: Bool { source != nil || ground != nil }

    func onNamed(_ apply: @escaping (TrailStopQuestion, String) -> Void) {
        self.apply = apply
    }

    func onMeasured(_ measure: @escaping (TrailStopQuestion, Double) -> Void) {
        self.measure = measure
    }

    /// Asks about every point that has no name or no height, or hands it what
    /// its spot already answered.
    func nameUnnamed(in waypoints: [TrailWaypoint]) {
        guard canAsk else { return }
        for waypoint in waypoints {
            let question = TrailStopQuestion(waypoint)
            let wantsName = waypoint.name.isEmpty
            let wantsHeight = waypoint.heightMeters == nil
            if let spot = spots[question] {
                if wantsName, let name = spot.name { apply?(question, name) }
                if wantsHeight, let height = spot.heightMeters { measure?(question, height) }
            } else if wantsName || (wantsHeight && ground != nil) {
                spots[question] = Spot(wantsName: wantsName)
                queue.append(question)
            }
        }
        readQueue()
    }

    func lookAgainForTrails(in waypoints: [TrailWaypoint], at ends: TrailLegEnds) {
        for waypoint in waypoints where waypoint.name.isEmpty {
            guard waypoint.routeCoordinate == ends.start || waypoint.routeCoordinate == ends.end else { continue }
            let question = TrailStopQuestion(waypoint)
            if spots[question]?.wantsName == true { queue.append(question) }
        }
        readQueue()
    }

    /// The record of what was asked goes too, so that lookups which failed with
    /// no signal get one more try per opening.
    func clear() {
        reader?.cancel()
        reader = nil
        queue = []
        spots = [:]
    }

    private func readQueue() {
        guard reader == nil, !queue.isEmpty else { return }
        reader = Task { [weak self] in
            while !Task.isCancelled, let self, !queue.isEmpty {
                await ask(about: queue.removeFirst())
            }
            // Cancelled, it may already have been replaced.
            if !Task.isCancelled { self?.reader = nil }
        }
    }

    /// Everything the first time, and after that only what path the spot is on.
    private func ask(about question: TrailStopQuestion) async {
        guard let spot = spots[question] else { return }
        spots[question]?.isAsked = true
        if spot.wantsName {
            let answer = await name(for: question, byPathAlone: spot.isAsked)
            guard !Task.isCancelled else { return }
            spots[question]?.wantsName = answer == .unread
            if case .named(let found) = answer, let name = Self.bounded(found) {
                spots[question]?.name = name
                apply?(question, name)
            } else {
                Self.logger.info("No name found for a drawn point")
            }
        }
        guard !spot.isAsked,
              let height = await ground?.height(at: question.clCoordinate),
              !Task.isCancelled else { return }
        spots[question]?.heightMeters = height
        measure?(question, height)
    }

    /// The first name the three places have, or what the graph, the last of
    /// them, said instead.
    private func name(for question: TrailStopQuestion, byPathAlone: Bool) async -> TrailStopTrail {
        let spot = question.clCoordinate
        if !byPathAlone {
            if let place = Self.bounded(await ground?.placeName(near: spot)) { return .named(place) }
            if let source, let address = TrailStopName.here(await source.mapItem(at: spot), at: spot) {
                return .named(address)
            }
        }
        return await ground?.trail(at: spot) ?? .unnamed
    }

    private static func bounded(_ name: String?) -> String? {
        BoundedText.bounded(name, to: .title)
    }
}
