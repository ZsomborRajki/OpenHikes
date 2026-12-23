//
//  CuratedTrailFactsTests.swift
//  OpenHikesTests
//
//  Every tag is free text in a database anybody may edit, so most cases are
//  about the *bad* shape of one.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Curated trail facts")
struct CuratedTrailFactsTests {
    // MARK: - Fixtures

    private static let startLatitude = 47.63
    private static let startLongitude = 12.98

    /// Meters in one degree of latitude on ``RouteGeometry``'s sphere, so that
    /// ``line(endGapMeters:)`` takes the unit of
    /// ``RouteShape/closingToleranceMeters``.
    private static let metersPerDegreeLatitude = 111_194.9

    /// How far either side of the tolerance the two boundary cases are: too
    /// far for the approximation above to decide them.
    private static let toleranceMargin = 40.0

    /// One Alpine relation's tags. `name`, `network` and `distance` are there
    /// because real ones carry them, and reach no field of the facts.
    private static let hochkalterTags = [
        "name": "Wimbachgries — Hochkalter",
        "route": "hiking",
        "network": "lwn",
        "osmc:symbol": "red:red:white_bar:411:black",
        "ref": "411",
        "from": "Ramsau bei Berchtesgaden",
        "to": "Hintersee",
        "via": "Wimbachklamm",
        "operator": "Deutscher Alpenverein, Sektion Berchtesgaden",
        "website": "https://www.alpenverein-berchtesgaden.de/touren/411",
        "distance": "11.4",
    ]

    private static func facts(
        _ tags: [String: String] = [:],
        route: [RouteCoordinate] = []
    ) -> CuratedTrailFacts {
        CuratedTrailFacts(tags: tags, route: route)
    }

    private static func waymark(
        symbol: String? = nil,
        color: String? = nil,
        reference: String? = nil
    ) -> TrailWaymark? {
        TrailWaymark(osmcSymbol: symbol, color: color, reference: reference)
    }

    /// A line running north whose two ends are `endGapMeters` apart.
    private static func line(endGapMeters: Double) -> [RouteCoordinate] {
        let ridgeDegrees = 1000.0 / metersPerDegreeLatitude
        let endDegrees = endGapMeters / metersPerDegreeLatitude
        return [
            RouteCoordinate(latitude: startLatitude, longitude: startLongitude),
            RouteCoordinate(latitude: startLatitude + ridgeDegrees, longitude: startLongitude),
            RouteCoordinate(latitude: startLatitude + endDegrees, longitude: startLongitude),
        ]
    }

    // MARK: - The colour vocabulary

    /// The raw value is the parser, so a case renamed for the screen would
    /// silently stop matching its tag.
    @Test("every colour is reachable from the word OSM writes it as", arguments: WaymarkColor.allCases)
    func everyColorRoundTripsThroughItsTag(color: WaymarkColor) {
        #expect(WaymarkColor(osmColor: color.rawValue) == color)
        #expect(!color.displayName.isEmpty)
    }

    @Test("a colour survives the casing and the padding it was typed with")
    func colorIsTrimmedAndLowercased() {
        #expect(WaymarkColor(osmColor: "  RED\n") == .red)
        #expect(WaymarkColor(osmColor: "Yellow") == .yellow)
    }

    /// `rot` and `vert` because mappers write their own language, and
    /// `#c41e3a` because a `colour` tag may be a hex triplet.
    @Test(
        "a colour outside the vocabulary is no colour rather than a default one",
        arguments: ["turquoise", "pink", "rot", "vert", "#c41e3a", "", "   ", nil] as [String?]
    )
    func unknownColorIsNoColor(raw: String?) {
        #expect(WaymarkColor(osmColor: raw) == nil)
    }

    // MARK: - What is painted on the rock

    @Test("the first component of osmc:symbol is the colour")
    func firstSymbolComponentIsTheColor() throws {
        let waymark = try #require(Self.waymark(symbol: "red:red:white_bar:411:black", reference: "411"))

        #expect(waymark.color == .red)
        #expect(waymark.reference == "411")
    }

    /// The split has to keep empty parts, or a symbol whose first one is empty
    /// would give the next one as its color.
    @Test("an osmc:symbol with an empty background still names its colour")
    func emptyBackgroundComponentStillParses() {
        #expect(Self.waymark(symbol: "yellow::yellow_diamond")?.color == .yellow)
    }

    /// The background is a word the vocabulary knows too, so a parser that
    /// read it would answer white.
    @Test("a later component that looks like a colour is not the colour")
    func laterComponentsAreNotRead() {
        #expect(Self.waymark(symbol: "blue:white:blue_bar")?.color == .blue)
    }

    @Test("a route with no osmc:symbol falls back to its colour tag")
    func colorTagIsTheFallback() {
        #expect(Self.waymark(color: " Green ")?.color == .green)
    }

    @Test("osmc:symbol wins over a colour tag that disagrees with it")
    func symbolOutranksTheColorTag() {
        #expect(Self.waymark(symbol: "red:red:white_bar", color: "blue")?.color == .red)
    }

    @Test("an unusable osmc:symbol still falls back to the colour tag")
    func unknownSymbolColorFallsBack() {
        #expect(Self.waymark(symbol: "turquoise::bar", color: "blue")?.color == .blue)
    }

    @Test("a relation with nothing painted on it has no waymark")
    func nothingPaintedIsNoWaymark() {
        #expect(Self.waymark() == nil)
        #expect(Self.waymark(symbol: "", color: "", reference: "") == nil)
        #expect(Self.waymark(symbol: "::white_bar", reference: "  ") == nil)
        #expect(Self.waymark(symbol: "turquoise::bar", color: "rot") == nil)
    }

    @Test("the waymark reads as a signpost whichever halves it has")
    func displayNameCoversEveryCombination() {
        let both = Self.waymark(symbol: "red:red:white_bar:411:black", reference: "411")

        #expect(both?.displayName == "Red waymark 411")
        #expect(Self.waymark(color: "red")?.displayName == "Red waymark")
        #expect(Self.waymark(reference: "411")?.displayName == "Waymark 411")
    }

    /// The initializer refuses an empty waymark, so the second half clears the
    /// fields of a real one.
    @Test("an empty waymark is refused, and renders as nothing if one is made")
    func emptyWaymarkIsRefusedAndRendersAsNothing() throws {
        #expect(Self.waymark() == nil)

        var waymark = try #require(Self.waymark(color: "red", reference: "411"))
        waymark.color = nil
        waymark.reference = nil

        #expect(waymark.displayName.isEmpty)
    }

    /// Cut and not refused: cut text still says which waymark this is.
    @Test("an over-long ref is bounded rather than drawn")
    func referenceIsBounded() throws {
        let sent = String(repeating: "4", count: TextBound.credit.characters * 10)

        let waymark = try #require(Self.waymark(reference: sent))

        #expect(waymark.reference?.count == TextBound.credit.characters)
    }

    // MARK: - Loop or not

    @Test("roundtrip=yes is believed over ends that are a valley apart")
    func roundtripTagBeatsDistantEnds() {
        let shape = CuratedTrailFacts.trailShape(roundtrip: "yes", route: Self.line(endGapMeters: 4000))

        #expect(shape == .loop)
    }

    /// An out-and-back from one car park.
    @Test("roundtrip=no is believed over ends in the same car park")
    func roundtripTagBeatsCloseEnds() {
        let shape = CuratedTrailFacts.trailShape(roundtrip: "no", route: Self.line(endGapMeters: 20))

        #expect(shape == .pointToPoint)
    }

    @Test("the roundtrip tag survives the casing and padding it was typed with")
    func roundtripTagIsTrimmedAndLowercased() {
        #expect(CuratedTrailFacts.trailShape(roundtrip: " YES\n", route: []) == .loop)
        #expect(CuratedTrailFacts.trailShape(roundtrip: "No ", route: []) == .pointToPoint)
    }

    @Test(
        "a roundtrip value nobody documented falls through to the line",
        arguments: ["circular", "1", "true", "ja", "unknown"]
    )
    func undocumentedRoundtripValueFallsThrough(raw: String) {
        let shape = CuratedTrailFacts.trailShape(roundtrip: raw, route: Self.line(endGapMeters: 20))

        #expect(shape == .loop)
    }

    @Test("two ends inside the tolerance are one place")
    func endsInsideToleranceAreALoop() {
        let gap = RouteShape.closingToleranceMeters - Self.toleranceMargin
        let shape = CuratedTrailFacts.trailShape(roundtrip: nil, route: Self.line(endGapMeters: gap))

        #expect(shape == .loop)
    }

    @Test("two ends beyond the tolerance are two places")
    func endsBeyondToleranceArePointToPoint() {
        let gap = RouteShape.closingToleranceMeters + Self.toleranceMargin
        let shape = CuratedTrailFacts.trailShape(roundtrip: nil, route: Self.line(endGapMeters: gap))

        #expect(shape == .pointToPoint)
    }

    /// The listing pass brings tags and no line. A guess here would change on
    /// screen when the line lands.
    @Test("no tag and no line is no answer")
    func nothingToGoOnIsNil() {
        #expect(CuratedTrailFacts.trailShape(roundtrip: nil, route: []) == nil)
        #expect(Self.facts().shape == nil)
    }

    /// A relation that is one unbroken way can arrive as two points.
    @Test("a line of two points has a shape, because two ends are all this reads")
    func aTwoPointLineIsAShape() {
        let gapDegrees = (RouteShape.closingToleranceMeters + Self.toleranceMargin)
            / Self.metersPerDegreeLatitude
        let open = [
            RouteCoordinate(latitude: Self.startLatitude, longitude: Self.startLongitude),
            RouteCoordinate(
                latitude: Self.startLatitude + gapDegrees,
                longitude: Self.startLongitude
            ),
        ]

        #expect(CuratedTrailFacts.trailShape(roundtrip: nil, route: open) == .pointToPoint)
    }

    @Test("each shape is worded for the decision it decides")
    func shapesAreWordedForTheDecisionTheyDecide() {
        #expect(TrailShape.loop.displayName == "Loop")
        #expect(TrailShape.pointToPoint.displayName == "Point to point")
    }

    // MARK: - The website row

    /// The uppercase scheme is there because the tag is typed by hand.
    @Test(
        "an ordinary web address is kept",
        arguments: [
            "https://www.alpenverein-berchtesgaden.de/touren/411",
            "http://www.wanderwege.ch/route/411",
            "HTTPS://www.wandern.de/tour/hochkalter",
        ]
    )
    func webAddressesAreKept(raw: String) {
        #expect(CuratedTrailFacts.link(raw) != nil)
    }

    @Test("a padded address is trimmed rather than refused")
    func paddedAddressIsTrimmed() throws {
        let url = try #require(CuratedTrailFacts.link("  https://www.wanderwege.ch/route/411\n"))

        #expect(url.absoluteString == "https://www.wanderwege.ch/route/411")
    }

    /// `mailto:` and `ftp:` are harmless, but the row says *website*. A bare
    /// hostname is refused because a guessed scheme is a guess about what the
    /// app opens.
    @Test(
        "an address that is not a web page is refused",
        arguments: [
            "javascript:alert(document.cookie)",
            "file:///etc/passwd",
            "ftp://example.org/trail.gpx",
            "mailto:info@alpenverein-berchtesgaden.de",
            "www.wanderwege.ch",
            "   ",
            "",
            nil,
        ] as [String?]
    )
    func nonWebAddressIsRefused(raw: String?) {
        #expect(CuratedTrailFacts.link(raw) == nil)
    }

    // MARK: - The journey row

    @Test("both ends read as one journey")
    func journeyReadsAsOneSentence() {
        #expect(Self.facts(Self.hochkalterTags).journey == "Ramsau bei Berchtesgaden to Hintersee")
    }

    @Test("one end alone still reads as a sentence")
    func oneEndedJourneysAreWorded() {
        #expect(Self.facts(["from": "Ramsau bei Berchtesgaden"]).journey == "From Ramsau bei Berchtesgaden")
        #expect(Self.facts(["to": "Hintersee"]).journey == "To Hintersee")
    }

    /// Taken as it came, the blank end would read "Ramsau to ".
    @Test("a blank end is an absent end")
    func blankEndDegradesToTheOneSidedSentence() {
        let facts = Self.facts(["from": "Ramsau", "to": "  \n "])

        #expect(facts.destination == nil)
        #expect(facts.journey == "From Ramsau")
    }

    @Test("a route that says neither end has no journey")
    func neitherEndIsNoJourney() {
        #expect(Self.facts().journey == nil)
    }

    // MARK: - Whether the section appears at all

    @Test("a relation with nothing to say has no section")
    func nothingToSayIsEmpty() {
        #expect(Self.facts().isEmpty)
    }

    /// Each field alone, because one left out of `isEmpty` would hide the
    /// section for the relations that carry only that one.
    @Test(
        "any single fact is enough to draw the section",
        arguments: [
            ["osmc:symbol": "red:red:white_bar:411:black"],
            ["colour": "blue"],
            ["ref": "411"],
            ["roundtrip": "yes"],
            ["from": "Ramsau bei Berchtesgaden"],
            ["to": "Hintersee"],
            ["via": "Wimbachklamm"],
            ["operator": "Deutscher Alpenverein, Sektion Berchtesgaden"],
            ["website": "https://www.alpenverein-berchtesgaden.de/touren/411"],
        ]
    )
    func anySingleFactFillsTheSection(tags: [String: String]) {
        #expect(!Self.facts(tags).isEmpty)
    }

    /// Every tag here is present and every one is dropped: a section drawn by
    /// counting tags would be empty.
    @Test("tags that are present and say nothing leave the section absent")
    func tagsThatSayNothingLeaveTheSectionAbsent() {
        let facts = Self.facts([
            "osmc:symbol": "turquoise::bar",
            "colour": "  ",
            "ref": " ",
            "roundtrip": "circular",
            "from": "\n",
            "to": "",
            "via": "   ",
            "operator": " ",
            "website": "javascript:alert(document.cookie)",
        ])

        #expect(facts.isEmpty)
    }

    /// `operator` is the maintainer and `via` is not the journey: swapped, no
    /// case above would notice. The shape is the line's, because the relation
    /// has no `roundtrip`.
    @Test("a fully tagged relation fills every row")
    func fullyTaggedRelationFillsEveryRow() {
        let facts = Self.facts(Self.hochkalterTags, route: Self.line(endGapMeters: 20))

        #expect(facts.waymark?.displayName == "Red waymark 411")
        #expect(facts.shape == .loop)
        #expect(facts.journey == "Ramsau bei Berchtesgaden to Hintersee")
        #expect(facts.via == "Wimbachklamm")
        #expect(facts.maintainer == "Deutscher Alpenverein, Sektion Berchtesgaden")
        #expect(facts.website?.absoluteString == Self.hochkalterTags["website"])
        #expect(!facts.isEmpty)
    }
}
