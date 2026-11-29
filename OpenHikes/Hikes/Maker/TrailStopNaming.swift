//
//  TrailStopNaming.swift
//  OpenHikes
//
//  What is at a point, in words, for the row that stands for it.
//
//  A tap on the map puts a coordinate down and a coordinate is not something a
//  hiker reads. Through Phase 6 the list said so honestly — "Point 3", and how
//  far along it sat — but once the list became a list of *stops* the row has
//  room for the one thing that makes a route legible away from the map: the
//  name of the place it goes through. A hiker who picks a stop out of the
//  search sheet has already said what it is. This is the other half: what to
//  call the ones they simply tapped.
//
//  ## It is a description, never a choice
//
//  Everything else in this feature that writes to ``TrailDraft`` is a hiker
//  doing something. This is not: the answer arrives a second after a stop goes
//  down, from a request nobody is watching, about a point that is already
//  there. So it goes in through ``TrailDraft/describe(waypointWith:as:)``,
//  which moves no leg and refuses a point that has since been
//  named — and ``TrailDraft/move(waypointAt:to:)`` throws the name away again,
//  because a description of where a point *was* is the one thing on that row
//  that could be false.
//
//  ## One request at a time, and never twice for the same point
//
//  The same shape ``TrailDraftController`` routes legs in, and for the same
//  reason: a hiker putting down five points in five seconds is five questions,
//  and five at once from one phone is the burst that earns a rate limit. They
//  go into an `AsyncStream` that one task reads, one question at a time,
//  oldest first, and a point that has been answered — or refused — is not
//  asked about again. A refusal is not retried by itself, exactly as a refused
//  leg is not: asking again on the next tap would spend a request per point to
//  be told the same thing.
//
//  Closing the maker finishes the stream and cancels its reader, and the next
//  question starts a fresh pair. There is no handle for a finished reader to
//  hand back and no generation to compare: a cancelled reader's late answer is
//  dropped by its own `Task.isCancelled`, and it touches nothing else.
//
//  **A point is its id *and* where it stands.** A stop that is dragged keeps its
//  id and loses its name, so a record kept by id alone would call the dragged
//  stop finished-with and leave its row reading "Stop 2" for the rest of the
//  drawing. Keyed by ``TrailStopQuestion`` instead, the moved stop is a new
//  question, and an answer that lands after the move is about the spot it left
//  — which is why the answer carries the question back and
//  ``TrailDraftController`` refuses it for a stop that has moved since.
//
//  ## MapKit's own geocoder, and Core Location's below iOS 26
//
//  `MKReverseGeocodingRequest` asks on iOS 26 and later; its completion
//  handler is declared on the main actor, and ``TrailStopNaming`` is
//  main-actor isolated to match rather than hopping twice to arrive back
//  where it started. Below 26 there is no such request, and the question goes
//  to `CLGeocoder` instead — through ``ReverseGeocode``, which owns the split.
//  The two answers stand in different places, which is why
//  ``TrailStopName/here(_:at:)`` reads them by different rules.
//

import Algorithms
import CoreLocation
import Foundation
import MapKit
import OpenHikesData
import os

/// What MapKit knows about a coordinate, or `nil` for a lookup that found
/// nothing or could not be made. A stop's name and the place sheet's address
/// are both read off it — see ``TrailStopName``.
///
/// A seam for the reason the tile, transport, elevation and trail-point sources
/// are ones — see *Deliberate test seams* in the repository instructions. The
/// app hands the maker ``MapKitTrailStopNaming``; a suite hands it a stub or
/// nothing at all, and `nil` is the launch that must not ask: a preview, and
/// every launch running tests, which is what keeps a row's text a fact about
/// the code rather than about the network the runner was on.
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
        // Failable, for a location MapKit will not accept — the same refusal
        // `MKLocalSearch` makes of a region that is not a place.
        guard let request = ReverseGeocode(location: location) else {
            return nil
        }
        return try? await request.mapItems.first
    }
}

/// Which of the things MapKit says about a place is the one a row reads.
///
/// Its own type, and free of everything but `MKMapItem`, because this is the
/// half worth asserting on: an `MKMapItem` can be built by hand since iOS 26
/// (`init(location:address:)`), so a suite can hand this every shape a response
/// takes without a network call — which is the whole of what
/// ``MapKitTrailStopNaming`` cannot be asked. The answer below 26 is read
/// through ``EarlierAnswer``, which a suite can build on any release.
///
/// ## Two questions, two orders, and `name` is not a reliable answer to either
///
/// **`MKMapItem.name` is never empty.** Assign `nil` to it and it hands back a
/// localized placeholder — "Unknown Location" on this SDK — which is neither a
/// name nor detectable by asking whether there is one. So a rule that simply
/// preferred the name would put that placeholder in a row for every spot MapKit
/// has nothing to call, which on a hillside is most of them.
///
/// The split that removes the problem is not a workaround, it is the two
/// questions being genuinely different:
///
/// - ``chosen(_:)`` answers *what did the hiker pick*, and the hiker picked a
///   row that said a name. A search result always carries a real one.
/// - ``here(_:at:)`` answers *what is at this coordinate*, which is what an
///   address is for — the same answer Apple Maps gives a dropped pin. It never
///   falls back to the name, so the placeholder has nowhere to get in.
///
/// ## An answer can be about somewhere else
///
/// Where MapKit has no address near a point it does not say so. It answers
/// with the whole area the point is in, placed at the area's middle: a pin
/// dropped in the forest above the Traunsee comes back as "4810 Gmunden", the
/// postcode, standing 1.8 km from the pin — and so does every other pin in
/// that forest, which is how two rows of one route came to read the same.
/// That is not rare on a hillside, it is usual. Of fifty random spots across
/// five Alpine regions, measured on 2026-10-20, thirty came back as a postcode
/// and six as a park or a municipality, placed 0.4–25 km from the spot and
/// all but two of them more than ``farthestAnswerMeters`` away; the nine
/// street addresses stood within 70 m, and the five named things — a summit,
/// a cable-car station, a valley — within 570 m. So ``here(_:at:)`` asks how
/// far the answer stands from the spot before it calls the spot by it, which
/// keeps every one of the latter and nearly none of the former. The place
/// sheet's ``address(of:)`` does not, because it answers a different
/// question: *where* a spot is, which "4810 Gmunden" truthfully says.
nonisolated enum TrailStopName {
    /// How far MapKit's answer may stand from a spot and still name it — see
    /// *An answer can be about somewhere else*, above.
    static let farthestAnswerMeters: CLLocationDistance = 1000

    /// The best line for a place the hiker chose out of the search: its name,
    /// and its address only if MapKit declines to name it.
    static func chosen(_ item: MKMapItem?) -> String? {
        guard let item else { return nil }
        return first(of: [item.name, shortAddress(of: item), item.fullAddressLine])
    }

    /// The whole address, for the place sheet, where there is room for it.
    static func address(of item: MKMapItem) -> String? {
        first(of: [item.fullAddressLine, shortAddress(of: item)])
    }

    /// The best line for a coordinate nobody named — a tap on the map.
    ///
    /// The address and nothing else. `nil` for an item with no address at all,
    /// which is an item MapKit could not place: its `name` in that state is the
    /// placeholder described above, and a row reading "Unknown Location" says
    /// strictly less than one reading "Stop 2". And `nil` for an answer
    /// standing further than ``farthestAnswerMeters`` from `coordinate`, which
    /// is the area the spot is in rather than anything at it: "Stop 2" is the
    /// honest answer there too, and unlike the area it is never also the name
    /// of the row above.
    ///
    /// Below iOS 26 the answer is Core Location's, which stands at the spot
    /// whatever it describes, so its distance says nothing and ``here(_:)``
    /// reads the answer itself instead.
    static func here(_ item: MKMapItem?, at coordinate: CLLocationCoordinate2D) -> String? {
        guard let item else { return nil }
        guard #available(iOS 26.0, *) else {
            return here(EarlierAnswer(item.placemark))
        }
        let spot = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard item.location.distance(from: spot) <= farthestAnswerMeters else { return nil }
        return first(of: [shortAddress(of: item), item.fullAddressLine])
    }

    /// What Core Location says about a spot, in the four fields ``here(_:)``
    /// reads: its own type, so a suite can hand it the answers measured on
    /// 2026-10-25 without a network or a release below 26.
    nonisolated struct EarlierAnswer: Equatable {
        var name: String?
        var thoroughfare: String?
        var areaOfInterest: String?
        var locality: String?
    }

    /// The line for a tapped spot below iOS 26.
    ///
    /// Core Location places every answer at the spot it was asked about, so
    /// how far the answer stands — the rule above 26 — says nothing. What it
    /// *is* says it all. A thing with a name of its own, a summit or a
    /// station, is what stands there, and so is a street address. An answer
    /// with neither is the postcode or the municipality the spot is in: the
    /// forest above the Traunsee came back as "4810", with no street and
    /// nothing of interest — the same "4810 Gmunden" the distance refuses
    /// above 26.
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

    /// MapKit's short address, without the empty part it carries for a place
    /// with no street: "Traunstein,, Gmunden" for the summit, measured on
    /// 2026-10-20, where the same answer's full address has no gap.
    private static func shortAddress(of item: MKMapItem) -> String? {
        item.shortAddressLine.map { address in
            address
                .split(separator: ",", omittingEmptySubsequences: false)
                .filter { !$0.allSatisfy(\.isWhitespace) }
                .joined(separator: ",")
        }
    }

    /// The first candidate with anything in it, bounded.
    ///
    /// Bounded where it enters, like every other name in this app that did not
    /// come from a keyboard — see ``HikeTitle``. This one arrives from a
    /// service, which is precisely the unattended input that bound exists for.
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

/// One lookup: which point, and where it stood when it was asked about.
///
/// The key the namer keeps its record by, rather than the bare id — see the
/// file header for the dragged stop that made the difference.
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

/// The queue in front of the places a stop's description is looked for, and
/// the record of what has already been asked.
///
/// Owned by ``TrailDraftController``, like ``TrailDraftElevation`` and
/// ``TrailPointFinder``, and it keeps the same bargain those two do: nothing it
/// holds is part of the drawing, and closing the maker forgets all of it. What
/// it *writes* is part of the drawing, which is why the controller hands it a
/// way to write rather than the draft itself — the name has to be persisted in
/// the same turn it lands, and persisting is the controller's job.
///
/// ## Four places a name is looked for, in this order
///
/// 1. **A named place within reach**, from the app's own place squares — the
///    hut, the saddle, the spring. A neighbour names a spot on a hillside
///    better than the address a kilometre down the valley.
/// 2. **Apple's address**, which is good in a village and on a road — see
///    ``TrailStopName/here(_:at:)`` for the answers it refuses.
/// 3. **The path or hiking route the spot is on**, from the trail graph the
///    leg under it is routed over.
/// 4. Nothing — and the row reads the stop's height instead, which is asked
///    for every stop, named or not. See ``TrailStopLine``.
///
/// The first and third are ``TrailStopGroundReading``'s, and so is the
/// height.
///
/// ## The path is asked about again, once its graph has come
///
/// The trail graph is read only where the device already has it, and a stop
/// usually goes down *before* the leg that fetches its region — the start
/// always does. So a stop nothing named, whose graph was not there to read,
/// is asked about its path again when a leg that ends at it lands —
/// ``lookAgainForTrails(in:at:)``. The ask is kept until the graph answers:
/// a leg can land in one region while a stop further along is still waiting
/// for its own, and a miss there is not the stop's answer.
///
/// ## What was learnt about a spot is kept
///
/// A stop that moves loses its name and its height, because they describe
/// where it stood. Moved back — the same search result picked again — it is
/// the spot already asked about, and asking is refused. So what each spot
/// answered is kept beside the record of having asked, and handed over again
/// to a stop that stands there without it.
@MainActor
final class TrailStopNamer {
    private static let logger = Logger(subsystem: "OpenHikes", category: "TrailDraft")

    /// One thing to ask of the reader.
    private enum Ask {
        /// Everything about a spot: its name, unless it has one, and its
        /// height.
        case describe(TrailStopQuestion, wantsName: Bool)
        /// Only the path it is on — the second look, after a leg landed.
        case trail(TrailStopQuestion)
    }

    /// Finishing the questions ends the task that reads them, which would
    /// otherwise wait for a question that can no longer come.
    nonisolated deinit { questions?.finish() }

    private let source: (any TrailStopNaming)?
    private let ground: (any TrailStopGroundReading)?

    /// Every point this namer is finished with, where it stood: answered, or
    /// asked and refused. Kept so a spot is asked about exactly once — see the
    /// file header for why a refusal is not retried by itself, and for why a
    /// stop that moves is asked about again.
    private var settled: Set<TrailStopQuestion> = []

    /// What has been handed to the reader and not yet asked, so a second call
    /// before it gets there does not queue the same point twice.
    private var waiting: Set<TrailStopQuestion> = []

    /// The points nothing named whose graph was not there to read, which the
    /// path may still name once it arrives. Each leaves when the graph has
    /// answered, with a name or without.
    private var unnamed: Set<TrailStopQuestion> = []

    /// Those of them asked about again and not yet answered, so two legs
    /// landing at one stop queue one question.
    private var lookingAgain: Set<TrailStopQuestion> = []

    /// Those of *them* a leg landed at while the question was out. The graph
    /// that leg brought may have come after the question read none, so one
    /// that comes back empty-handed is put again rather than dropped.
    private var landedMeanwhile: Set<TrailStopQuestion> = []

    /// What each spot answered — see *What was learnt about a spot is kept*.
    private var known: [TrailStopQuestion: Known] = [:]

    private struct Known {
        var name: String?
        var heightMeters: Double?
    }

    /// Where questions go, or `nil` when no reader is running.
    private var questions: AsyncStream<Ask>.Continuation?

    /// The one reader, asking the questions in order.
    private var reader: Task<Void, Never>?

    /// How a name reaches the drawing. Set by the controller, because writing
    /// one also means writing the draft down.
    private var apply: ((TrailStopQuestion, String) -> Void)?

    /// How a height reaches the drawing.
    private var measure: ((TrailStopQuestion, Double) -> Void)?

    init(source: (any TrailStopNaming)?, ground: (any TrailStopGroundReading)? = nil) {
        self.source = source
        self.ground = ground
    }

    /// Whether this namer can ask anything at all — false for a preview and for
    /// every launch running tests.
    var canAsk: Bool { source != nil || ground != nil }

    func onNamed(_ apply: @escaping (TrailStopQuestion, String) -> Void) {
        self.apply = apply
    }

    func onMeasured(_ measure: @escaping (TrailStopQuestion, Double) -> Void) {
        self.measure = measure
    }

    /// Asks about every point that has no name or no height and has not been
    /// asked about.
    ///
    /// Called after each edit to the line rather than per point put down, so
    /// one call covers the tap that added a point, the restore that brought
    /// twenty back and the reorder that changed which of them is the start.
    /// It costs nothing at all once every point is settled, which is the state
    /// a drawing spends nearly all of its life in.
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

    /// Asks again what path the unnamed stops at either end of a leg are on.
    /// What that leg landing does: its graph is the one that has just come.
    /// See *The path is asked about again*, above.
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

    /// Hands a stop what its spot already answered, where it stands there
    /// without it — a stop moved away and back.
    private func remind(_ waypoints: [TrailWaypoint]) {
        for waypoint in waypoints {
            let question = TrailStopQuestion(waypoint)
            guard let answer = known[question] else { continue }
            if waypoint.name.isEmpty, let name = answer.name { apply?(question, name) }
            if waypoint.heightMeters == nil, let height = answer.heightMeters { measure?(question, height) }
        }
    }

    /// Forgets everything in flight and everything asked. What the maker
    /// closing does.
    ///
    /// The record of what has been asked goes too, deliberately: reopening a
    /// drawing whose lookups failed while the phone was in a tunnel is a hiker
    /// who has plausibly moved, and one more attempt per point per opening is a
    /// bound a hiker sets with their thumb.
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
        // Settled *before* the answer, not after: a refusal must leave the
        // point as finished-with as an answer does, and a call arriving
        // mid-request must not queue the same point again.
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
                // Worth another look only where the graph was not there to
                // read: one that was read has given its answer.
                if found.pathIsUnread { unnamed.insert(question) }
            }
        }
        guard let height = await ground?.height(at: question.clCoordinate), !Task.isCancelled else { return }
        known[question, default: Known()].heightMeters = height
        measure?(question, height)
    }

    /// The first of the three places that has a name for the spot — see the
    /// type's header — and, where none has, whether the last of them could
    /// be asked at all.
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

    /// The second look at a stop's path. A graph that is still not there
    /// leaves the stop waiting for the next leg to land at it.
    private func nameByTrail(_ question: TrailStopQuestion) async {
        let answer = await ground?.trail(at: question.clCoordinate)
        guard !Task.isCancelled else { return }
        lookingAgain.remove(question)
        let landed = landedMeanwhile.remove(question) != nil
        switch answer {
        case .unread:
            // Still waiting, unless a leg landed at the stop while this was
            // out: its graph is asked about once more, now.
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

    /// Bounded where it enters, like every name that did not come from a
    /// keyboard — see ``HikeTitle``. OpenStreetMap's are unattended too.
    private static func bounded(_ name: String?) -> String? {
        BoundedText.bounded(name, to: .title)
    }
}
