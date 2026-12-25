//
//  TrailPointFinderTests.swift
//  OpenHikesTests
//
//  What a search hands the trail, and what a refusal does. One Alpine box
//  answers with hundreds of places and forty are added, so they are ranked
//  against the line being drawn and not the middle of the screen. Overpass
//  refuses ordinarily, so what this device already knows of the area stands in,
//  with the refusal as a sentence beside it.
//

import CoreLocation
import Foundation
import MapKit
@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Trail point finder")
struct TrailPointFinderTests {
    private struct StubPointSource: TrailPointSourcing {
        let answer: @Sendable () async throws -> [TrailPlace]

        func places(near _: CommunitySearchArea, showing _: Set<TrailPlaceSymbol>) async throws -> [TrailPlace] {
            try await answer()
        }
    }

    private static let center = CLLocationCoordinate2D(latitude: 47.60, longitude: 12.90)

    private static func finder(answering places: [TrailPlace]) -> TrailPointFinder {
        TrailPointFinder(source: StubPointSource { places })
    }

    private static func finder(refusing error: any Error) -> TrailPointFinder {
        TrailPointFinder(source: StubPointSource { throw error })
    }

    /// A region small enough to be searchable, centered where the fixtures are.
    private static func settled(
        _ finder: TrailPointFinder,
        at coordinate: CLLocationCoordinate2D = center,
        spanDegrees: Double = 0.05
    ) {
        finder.regionDidSettle(
            MKCoordinateRegion(
                center: coordinate,
                span: MKCoordinateSpan(latitudeDelta: spanDegrees, longitudeDelta: spanDegrees)
            )
        )
    }

    private static func place(
        _ latitude: Double,
        _ longitude: Double,
        name: String = "",
        symbol: TrailPlaceSymbol? = .water
    ) -> TrailPlace {
        TrailPlace(latitude: latitude, longitude: longitude, name: name, symbol: symbol)
    }

    /// Runs east along 47.60. Everything below is ranked against it.
    private static let line = [
        RouteCoordinate(latitude: 47.60, longitude: 12.90),
        RouteCoordinate(latitude: 47.60, longitude: 12.94),
    ]

    /// What the finder handed over, one batch per answer.
    private final class Delivered {
        var answers: [TrailPointAnswer] = []
        var batches: [[TrailPlace]] { answers.map(\.places) }
        var names: [String] { batches.last?.map(\.name) ?? [] }
    }

    private static func delivering(_ finder: TrailPointFinder) -> Delivered {
        let delivered = Delivered()
        finder.onFound { delivered.answers.append($0) }
        return delivered
    }

    private static func search(
        _ finder: TrailPointFinder,
        along route: [RouteCoordinate] = [],
        avoiding placed: [TrailPlace] = []
    ) async {
        finder.search(along: route, avoiding: placed)
        await settleDelegateHop(until: "the search to land") { !finder.isSearching }
    }

    // MARK: - What a tap would ask

    @Test("a map zoomed past the ceiling has nothing to ask about")
    func aWideMapHasNothingToAsk() {
        let finder = Self.finder(answering: [])

        Self.settled(finder)
        #expect(finder.searchableArea != nil)
        #expect(finder.canSearch)

        Self.settled(finder, spanDegrees: 2)
        #expect(finder.searchableArea == nil, "a map this wide asks nothing")
        #expect(!finder.canSearch)
    }

    @Test("a launch with no source is not available")
    func aLaunchWithNoSourceIsNotAvailable() async {
        let finder = TrailPointFinder()
        let delivered = Self.delivering(finder)

        Self.settled(finder)
        await Self.search(finder)

        #expect(!finder.isAvailable)
        #expect(delivered.batches.isEmpty, "and nothing was asked")
    }

    // MARK: - Which ones are added

    /// Asked of the ranking itself, because it only shows where there is more
    /// to offer than room. The far places are two kilometers off the line and
    /// nearer the map's center, so a ranking against the screen would leave out
    /// exactly the one to keep.
    @Test("what is added is what is nearest the line, not nearest the map")
    func placesAreRankedAgainstTheLine() {
        let near = Self.place(47.6005, 12.92, name: "Near the path")
        let far = (0..<TrailPointQuery.maximumResults).map { index in
            Self.place(47.62 + Double(index) / 100_000, 12.90, name: "Off in the woods")
        }

        let chosen = TrailPointRanking.chosen(
            from: far + [near],
            along: Self.line,
            around: CLLocationCoordinate2D(latitude: 47.615, longitude: 12.90)
        )

        #expect(chosen.count == TrailPointQuery.maximumResults)
        #expect(chosen.first?.name == "Near the path")
    }

    @Test("no more than the ceiling of results is ever added")
    func onlyTheNearestFewAreAdded() async {
        let many = (0..<(TrailPointQuery.maximumResults + 20)).map { index in
            Self.place(47.60 + Double(index) / 10_000, 12.92)
        }
        let finder = Self.finder(answering: many)
        let delivered = Self.delivering(finder)

        Self.settled(finder)
        await Self.search(finder, along: Self.line)

        #expect(delivered.batches.last?.count == TrailPointQuery.maximumResults)
        #expect(delivered.answers.last?.isCut == true, "and says that there are more")
    }

    @Test("a place already on the trail is not added again")
    func aPlaceAlreadyOnTheTrailIsNotAdded() async {
        let placed = Self.place(47.6005, 12.92, name: "The spring")
        // The same spring a few meters off, as a second mapping has it.
        let same = Self.place(47.6006, 12.9201)
        let elsewhere = Self.place(47.6005, 12.93, name: "Elsewhere")
        let finder = Self.finder(answering: [same, elsewhere])
        let delivered = Self.delivering(finder)

        Self.settled(finder)
        await Self.search(finder, along: Self.line, avoiding: [placed])

        #expect(delivered.names == ["Elsewhere"])
        #expect(delivered.answers.last?.held == [same], "but is handed over apart, for a screen to offer once removed")
        #expect(delivered.answers.last?.isCut == false)
    }

    /// The caption must not send the hiker elsewhere for pins already on the
    /// screen.
    @Test("an answer of places already on the trail does not say nothing is here")
    func anAnswerOfHeldPlacesIsNotNothingHere() async {
        let placed = Self.place(47.6005, 12.92, name: "The spring")
        let same = Self.place(47.6006, 12.9201)
        let finder = Self.finder(answering: [same])
        let delivered = Self.delivering(finder)

        Self.settled(finder)
        await Self.search(finder, along: Self.line, avoiding: [placed])

        #expect(delivered.names.isEmpty)
        #expect(finder.notice == .everythingHeld)
        #expect(finder.notice?.caption.isWarning == false)
    }

    // MARK: - The maker's switches

    @Test("a search asks only for the kinds switched on")
    func aSearchAsksForTheKindsSwitchedOn() async {
        let source = StubRecordingSource()
        let filter = TrailPlaceFilter(defaults: nil)
        filter.setShows(false, .shelter)
        filter.setShows(false, .parking)
        let finder = TrailPointFinder(source: source, filter: filter)

        Self.settled(finder)
        await Self.search(finder, along: Self.line)

        #expect(source.askedFor == [[.summit, .water, .viewpoint, .camp]])
    }

    /// A mirror can answer with more than was asked, and the disk keeps what it
    /// had from before the switch.
    @Test("a kind switched off is never added, from an answer or from the disk")
    func aSwitchedOffKindIsNeverAdded() async {
        let hut = Self.place(47.6005, 12.92, name: "Hut", symbol: .shelter)
        let spring = Self.place(47.6005, 12.93, name: "Spring", symbol: .water)

        let answering = TrailPointFinder(source: StubPointSource { [hut, spring] })
        answering.filter.setShows(false, .shelter)
        let fromAnswer = Self.delivering(answering)
        Self.settled(answering)
        await Self.search(answering, along: Self.line)

        let refusing = TrailPointFinder(source: StubStoringSource(stored: [hut, spring]))
        refusing.filter.setShows(false, .shelter)
        let fromDisk = Self.delivering(refusing)
        Self.settled(refusing)
        await Self.search(refusing, along: Self.line)

        #expect(fromAnswer.names == ["Spring"])
        #expect(fromDisk.names == ["Spring"])
    }

    @Test("a kind switched off while a search is out is not added when it lands")
    func aKindSwitchedOffMidSearchIsNotAdded() async {
        let gate = TestGate()
        let hut = Self.place(47.6005, 12.92, name: "Hut", symbol: .shelter)
        let spring = Self.place(47.6005, 12.93, name: "Spring", symbol: .water)
        let finder = TrailPointFinder(source: StubPointSource {
            await gate.wait()
            return [hut, spring]
        })
        let delivered = Self.delivering(finder)
        Self.settled(finder)

        finder.search(along: Self.line, avoiding: [])
        #expect(finder.isSearching)
        await settleDelegateHop(until: "the question to be out") { gate.isHolding }
        finder.filter.setShows(false, .shelter)
        gate.open()
        await settleDelegateHop(until: "the search to land") { !finder.isSearching }

        #expect(delivered.names == ["Spring"])
    }

    /// The hut is there, and did not fit among the nearest places.
    @Test("an answer cut to a kind since switched off does not say nothing is here")
    func aCutAnswerIsNotNothingHere() async {
        let gate = TestGate()
        let carParks = (0..<TrailPointQuery.maximumResults).map { index in
            Self.place(47.6, 12.9 + Double(index) * 0.0001, name: "Car Park", symbol: .parking)
        }
        let hut = Self.place(47.6, 12.95, name: "Hut", symbol: .shelter)
        let finder = TrailPointFinder(source: StubPointSource {
            await gate.wait()
            return carParks + [hut]
        })
        let delivered = Self.delivering(finder)
        Self.settled(finder)

        finder.search(along: [], avoiding: [])
        await settleDelegateHop(until: "the question to be out") { gate.isHolding }
        finder.filter.setShows(false, .parking)
        gate.open()
        await settleDelegateHop(until: "the search to land") { !finder.isSearching }

        #expect(delivered.names.isEmpty)
        #expect(delivered.answers.last?.isCut == true)
        #expect(finder.notice == nil)
    }

    @Test("with every kind switched off the pill cannot be tapped")
    func everyKindOffDisablesThePill() {
        let finder = Self.finder(answering: [])
        Self.settled(finder)

        for symbol in TrailPointQuery.searchableSymbols {
            finder.filter.setShows(false, symbol)
        }
        #expect(!finder.canSearch)

        finder.filter.setShows(true, .water)
        #expect(finder.canSearch)
    }

    // MARK: - What it says for itself

    @Test("an empty area says empty rather than unavailable")
    func anEmptyAreaSaysEmpty() async {
        let finder = Self.finder(answering: [])

        Self.settled(finder)
        await Self.search(finder)

        #expect(finder.notice == .nothingHere)
        #expect(finder.notice?.caption.isWarning == false)
    }

    @Test("places arriving say nothing at all")
    func placesArrivingSayNothing() async {
        let finder = Self.finder(answering: [Self.place(47.6005, 12.92)])
        let delivered = Self.delivering(finder)

        Self.settled(finder)
        await Self.search(finder, along: Self.line)

        #expect(finder.notice == nil)
        #expect(delivered.batches.count == 1)
    }

    /// Common: three of five first attempts came back `504` the day this was
    /// measured.
    @Test("a refused search adds what is already on this device, and still says it failed")
    func aRefusalAddsWhatIsStored() async {
        let stored = Self.place(47.6005, 12.92, name: "Kalte Quelle")
        let finder = TrailPointFinder(source: StubStoringSource(stored: [stored]))
        let delivered = Self.delivering(finder)

        Self.settled(finder)
        await Self.search(finder, along: Self.line)

        #expect(delivered.names == ["Kalte Quelle"])
        #expect(delivered.answers.last?.outage == .busy)
        #expect(finder.notice == .outage(.busy), "it is still a refusal and still says so")
        #expect(finder.notice?.caption.isWarning == true)
    }

    /// Nothing here may ever block drawing: what the first search added is on
    /// the trail, not in the finder.
    @Test("a refusal after an answer only reports")
    func aRefusalAfterAnAnswerOnlyReports() async {
        let stub = StubRefusingAfterOneAnswer(place: Self.place(47.6005, 12.92, name: "Spring"))
        let finder = TrailPointFinder(source: stub)
        let delivered = Self.delivering(finder)

        Self.settled(finder)
        await Self.search(finder, along: Self.line)
        #expect(delivered.names == ["Spring"])

        await Self.search(finder, along: Self.line)

        #expect(delivered.batches.last?.isEmpty == true, "nothing on this device to add")
        #expect(finder.notice == .outage(.busy))
    }

    @Test("a search that answered never reads the disk")
    func anAnsweredSearchIgnoresTheDisk() async {
        let stored = Self.place(47.6005, 12.93, name: "From the disk")
        let found = Self.place(47.6005, 12.92, name: "From Overpass")
        let source = StubStoringSource(stored: [stored], answeringFirst: [found], alwaysAnswers: true)
        let finder = TrailPointFinder(source: source)
        let delivered = Self.delivering(finder)

        Self.settled(finder)
        await Self.search(finder, along: Self.line)

        #expect(delivered.names == ["From Overpass"])
        #expect(source.diskReads == 0)
    }

    /// As when the hiker closes the maker.
    @Test("a cancelled search reports and adds nothing")
    func aCancelledSearchReportsNothing() async {
        let finder = Self.finder(refusing: CancellationError())
        let delivered = Self.delivering(finder)

        Self.settled(finder)
        await Self.search(finder)

        #expect(finder.notice == nil)
        #expect(delivered.batches.isEmpty)
    }

    @Test("closing the maker forgets the caption")
    func clearingForgetsTheCaption() async {
        let finder = Self.finder(answering: [])

        Self.settled(finder)
        await Self.search(finder)
        #expect(finder.notice != nil)

        finder.clear()

        #expect(finder.notice == nil)
        #expect(!finder.isSearching)
    }
}

/// Refuses over the wire with something on disk, and counts which of the two
/// the finder reached.
private struct StubStoringSource: TrailPointSourcing {
    let stored: [TrailPlace]
    /// What the first search answers with. An empty list refuses straight away.
    var answeringFirst: [TrailPlace] = []
    /// Whether every search answers, rather than only the first.
    var alwaysAnswers = false

    private let calls = Calls()

    /// What a gateway in front of a busy Overpass answers with, measured.
    private static let gatewayTimeout = 504

    var diskReads: Int { calls.diskReads }

    /// A reference box, because the stub is a `Sendable` struct.
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var searches = 0
        private var reads = 0

        var diskReads: Int { lock.withLock { reads } }

        func search() -> Int { lock.withLock { searches += 1; return searches } }
        func read() { lock.withLock { reads += 1 } }
    }

    func places(near _: CommunitySearchArea, showing _: Set<TrailPlaceSymbol>) throws -> [TrailPlace] {
        let call = calls.search()
        guard alwaysAnswers || (call == 1 && !answeringFirst.isEmpty) else {
            throw TrailGraphProviderError.server(statusCode: Self.gatewayTimeout)
        }
        return answeringFirst
    }

    func cachedPlaces(
        near _: CommunitySearchArea,
        showing _: Set<TrailPlaceSymbol>,
        limit _: Int
    ) -> [TrailPlace] {
        calls.read()
        return stored
    }
}

/// Answers once and refuses afterwards.
private struct StubRefusingAfterOneAnswer: TrailPointSourcing {
    let place: TrailPlace
    private let answered = Answered()

    private final class Answered: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false

        func takeFirst() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !value else { return false }
            value = true
            return true
        }
    }

    /// What a gateway in front of a busy Overpass answers with, measured.
    private static let gatewayTimeout = 504

    func places(near _: CommunitySearchArea, showing _: Set<TrailPlaceSymbol>) throws -> [TrailPlace] {
        guard answered.takeFirst() else {
            throw TrailGraphProviderError.server(statusCode: Self.gatewayTimeout)
        }
        return [place]
    }
}

/// Answers nothing and remembers which kinds each search asked for.
private struct StubRecordingSource: TrailPointSourcing {
    private let calls = Calls()

    var askedFor: [[TrailPlaceSymbol]] { calls.asked }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [[TrailPlaceSymbol]] = []

        var asked: [[TrailPlaceSymbol]] { lock.withLock { value } }

        func record(_ symbols: Set<TrailPlaceSymbol>) {
            // In the order the switches are drawn, so the assertion can be a
            // literal rather than a set.
            lock.withLock { value.append(TrailPointQuery.searchableSymbols.filter(symbols.contains)) }
        }
    }

    func places(near _: CommunitySearchArea, showing symbols: Set<TrailPlaceSymbol>) -> [TrailPlace] {
        calls.record(symbols)
        return []
    }
}
