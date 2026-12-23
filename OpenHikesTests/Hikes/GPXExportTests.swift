//
//  GPXExportTests.swift
//  OpenHikesTests
//
//  Most of this suite writes a document, hands it to ``GPXImport`` and asks
//  for it back. The rest guards what a round trip cannot see: the schema's
//  element order, markup that must survive as text, and a file name a file
//  system will accept.
//

import CoreTransferable
import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing
import UniformTypeIdentifiers

@Suite("GPX export")
struct GPXExportTests {
    // MARK: Fixtures

    /// Internal for `GPXExportTests+Photographs.swift`.
    static let date = Date(timeIntervalSince1970: 1_780_000_000)
    private static let gpxIdentifier = "com.topografix.gpx"

    /// ``date`` as the file name spells it, from the calendar and not
    /// ``GPXExport``'s own style, which would agree with the exporter about a
    /// wrong day.
    static func expectedFileDate() throws -> String {
        let day = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            try #require(day.year),
            try #require(day.month),
            try #require(day.day)
        )
    }

    func track(
        name: String = "Thumsee Loop",
        trackDescription: String? = "A lakeside loop.",
        author: String? = "Ada Lovelace",
        keywords: String? = "hiking, bavaria",
        route: [RouteCoordinate] = Fixture.ridgeRoute
    ) -> GPXExport.Track {
        GPXExport.Track(
            name: name,
            trackDescription: trackDescription,
            author: author,
            keywords: keywords,
            date: Self.date,
            route: route
        )
    }

    // MARK: Round trip

    @Test("an exported track re-imports with its metadata intact")
    func roundTripsMetadata() throws {
        let imported = try GPXImport.track(reimporting: track())

        #expect(imported.name == "Thumsee Loop")
        #expect(imported.trackDescription == "A lakeside loop.")
        #expect(imported.author == "Ada Lovelace")
        #expect(imported.keywords == "hiking, bavaria")
        // A line with a clock is dated by its own first stamp. The file's
        // `<time>` dates a line without one, such as a drawn trail's.
        #expect(imported.startTime == Fixture.ridgeRoute.first?.timestamp)
        let untimed = Fixture.ridgeRoute.map { point in
            RouteCoordinate(latitude: point.latitude, longitude: point.longitude, elevation: point.elevation)
        }
        #expect(try GPXImport.track(reimporting: track(route: untimed)).startTime == Self.date)
    }

    @Test("every point comes back with its coordinate, elevation and time")
    func roundTripsPoints() throws {
        let exported = track()
        let imported = try GPXImport.track(reimporting: exported)

        #expect(imported.route.count == exported.route.count)
        for (written, read) in zip(exported.route, imported.route) {
            #expect(read.latitude == written.latitude)
            #expect(read.longitude == written.longitude)
            #expect(read.elevation == written.elevation)
            #expect(read.timestamp == written.timestamp)
        }
    }

    /// `inf` and `nan` are not `xsd:decimal`, and a strict reader rejects the
    /// whole document.
    @Test("a non-finite height is left out rather than written as inf")
    func nonFiniteElevationIsOmitted() throws {
        let broken = [
            RouteCoordinate(latitude: 47.63, longitude: 12.86, elevation: .infinity, timestamp: Self.date),
            RouteCoordinate(latitude: 47.64, longitude: 12.87, elevation: .nan, timestamp: Self.date),
            RouteCoordinate(latitude: 47.65, longitude: 12.88, elevation: 612, timestamp: Self.date),
        ]

        let document = GPXExport.xml(for: track(route: broken))

        #expect(!document.contains("inf"), "an infinity in an <ele> is not a decimal a reader will take")
        #expect(!document.lowercased().contains("<ele>nan"))
        #expect(document.contains("<ele>612.00</ele>"), "and a real height is still written")
        // A fix without a height is still where the hiker was.
        let imported = try GPXImport.track(reimporting: track(route: broken))
        #expect(imported.route.count == broken.count)
        #expect(imported.route.map(\.elevation) == [nil, nil, 612])
    }

    /// Seven decimals is about 1.1 cm.
    @Test("coordinates keep their precision to seven decimal places")
    func keepsCoordinatePrecision() throws {
        let precise = [
            RouteCoordinate(latitude: 47.1234567, longitude: 12.7654321),
            RouteCoordinate(latitude: 47.1234568, longitude: 12.7654322),
        ]
        let imported = try GPXImport.track(reimporting: track(route: precise))

        #expect(imported.route.map(\.latitude) == precise.map(\.latitude))
        #expect(imported.route.map(\.longitude) == precise.map(\.longitude))
    }

    /// `Double`'s own description uses exponent form this close to the origin,
    /// and `xsd:decimal` has none.
    @Test("coordinates are written as fixed-point decimals, never in exponent form")
    func writesFixedPointCoordinates() throws {
        let nearOrigin = [
            RouteCoordinate(latitude: 0.00001, longitude: -0.000002),
            RouteCoordinate(latitude: 0.00002, longitude: -0.000003),
        ]
        let xml = GPXExport.xml(for: track(route: nearOrigin))

        #expect(xml.contains(#"lat="0.0000100" lon="-0.0000020""#))
        let imported = try GPXImport.track(reimporting: track(route: nearOrigin))
        #expect(imported.route.map(\.latitude) == nearOrigin.map(\.latitude))
        #expect(imported.route.map(\.longitude) == nearOrigin.map(\.longitude))
    }

    @Test("sub-second fix times survive the round trip")
    func roundTripsFractionalSeconds() throws {
        let stamped = [
            RouteCoordinate(
                latitude: 47.63,
                longitude: 12.86,
                timestamp: Self.date.addingTimeInterval(0.25)
            ),
            RouteCoordinate(
                latitude: 47.64,
                longitude: 12.86,
                timestamp: Self.date.addingTimeInterval(1.75)
            ),
        ]
        let imported = try GPXImport.track(reimporting: track(route: stamped))

        #expect(imported.route.map(\.timestamp) == stamped.map(\.timestamp))
    }

    // MARK: Document shape

    @Test("the file names OpenHikes as its creator")
    func namesItsCreator() {
        #expect(GPXExport.xml(for: track()).contains(#"creator="OpenHikes""#))
    }

    /// GPX 1.1 fixes the order: name, desc, author, time, keywords. `keywords`
    /// after `time` reads wrong, so it is the one that gets "tidied" back.
    @Test("metadata children are written in the order the schema fixes")
    func writesSchemaOrderedMetadata() throws {
        let xml = GPXExport.xml(for: track())
        let name = try #require(xml.range(of: "<name>"))
        let description = try #require(xml.range(of: "<desc>"))
        let author = try #require(xml.range(of: "<author>"))
        let time = try #require(xml.range(of: "<time>"))
        let keywords = try #require(xml.range(of: "<keywords>"))

        #expect(name.lowerBound < description.lowerBound)
        #expect(description.lowerBound < author.lowerBound)
        #expect(author.lowerBound < time.lowerBound)
        #expect(time.lowerBound < keywords.lowerBound)
    }

    @Test("absent metadata is omitted rather than written as empty elements")
    func omitsAbsentMetadata() throws {
        let bare = track(trackDescription: nil, author: nil, keywords: nil)
        let xml = GPXExport.xml(for: bare)

        #expect(!xml.contains("<desc>"))
        #expect(!xml.contains("<author>"))
        #expect(!xml.contains("<keywords>"))
        #expect(try GPXImport.track(reimporting: bare).name == "Thumsee Loop")
    }

    @Test("a point with no elevation or time closes on its own tag")
    func writesBarePointsCompactly() {
        let bare = [
            RouteCoordinate(latitude: 47.63, longitude: 12.86),
            RouteCoordinate(latitude: 47.64, longitude: 12.86),
        ]
        let xml = GPXExport.xml(for: track(route: bare))

        #expect(xml.contains(#"<trkpt lat="47.6300000" lon="12.8600000"/>"#))
        #expect(!xml.contains("<ele>"))
        #expect(!xml.contains("</trkpt>"))
    }

    /// A recording's draft has no points until Stop.
    @Test("an empty route still produces a well-formed document")
    func writesWellFormedEmptyRoute() {
        let xml = GPXExport.xml(for: track(route: []))

        #expect(xml.contains("<trkseg>"))
        #expect(xml.contains("</trkseg>"))
        #expect(XMLParser(data: Data(xml.utf8)).parse())
    }

    // MARK: Escaping

    @Test("markup in a hike's name survives as text")
    func escapesMarkup() throws {
        let hostile = #"Ben & Jerry's <Ridge> "North""#

        #expect(try GPXImport.track(reimporting: track(name: hostile)).name == hostile)
    }

    /// XML 1.0 cannot carry these at all, not even as numeric references.
    @Test("control characters XML can't represent are dropped, not written")
    func dropsUnrepresentableControlCharacters() throws {
        let name = "Ridge\u{0}Loop\u{7}"

        #expect(try GPXImport.track(reimporting: track(name: name)).name == "RidgeLoop")
    }

    // MARK: Sharing

    @MainActor
    @Test("the payload takes the hike's display title, not its imported one")
    func payloadUsesDisplayTitle() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Imported Track")
        hike.customName = "Sunrise Walk"

        let payload = GPXExport.Track(hike: hike)

        #expect(payload.name == "Sunrise Walk")
        #expect(payload.route == hike.route)
        #expect(payload.date == hike.date)
        #expect(GPXExport.fileName(for: payload).hasPrefix("Sunrise Walk-"))
    }

    /// The exporter asserts that it is off the main thread, so a debug build
    /// traps here the day the `@concurrent` hop stops happening.
    @Test("the export runs off the main thread and agrees with the writer")
    func exportsOffTheMainThread() async throws {
        let payload = track()

        let url = try await GPXExport.writeTemporaryFile(for: payload)
        defer { Self.discardStagedExport(at: url) }

        #expect(try Data(contentsOf: url) == GPXExport.data(for: payload))
    }

    /// Without the declared type a receiving app has nothing to match against.
    @Test("the shared item is offered as the declared GPX type")
    func sharesAsDeclaredGPXType() async throws {
        let payload = track()
        let file = HikeGPXFile(track: payload)

        #expect(UTType.gpx.identifier == Self.gpxIdentifier)
        #expect(!UTType.gpx.isDynamic)
        #expect(file.exportedContentTypes().contains(.gpx))
        #expect(try await file.exported(as: .gpx) == GPXExport.data(for: payload))
    }

    /// The share sheet's "Copy to <App>" row matches a *file* against the
    /// document types installed apps declare. A payload offered only as bytes
    /// reaches Files and Mail and nothing else, and every other test here
    /// still passes.
    @Test("the shared item reaches a receiver as a file, not loose bytes")
    func sharesAFile() async throws {
        let payload = track()
        let provider = NSItemProvider()
        provider.register(HikeGPXFile(track: payload))
        #expect(provider.registeredTypeIdentifiers.contains(Self.gpxIdentifier))

        let delivered = try await Self.receiveFile(
            ofType: Self.gpxIdentifier,
            from: provider
        )

        #expect(delivered.isFile)
        #expect(delivered.name == GPXExport.fileName(for: payload))
        #expect(delivered.contentType == .gpx)
        #expect(delivered.contents == GPXExport.data(for: payload))
    }

    // MARK: Staging

    @Test("a staged export is a named GPX file a reader can open")
    func stagesNamedFile() async throws {
        let payload = track()

        let url = try await GPXExport.writeTemporaryFile(for: payload)
        defer { Self.discardStagedExport(at: url) }

        #expect(url.lastPathComponent == GPXExport.fileName(for: payload))
        #expect(try url.resourceValues(forKeys: [.contentTypeKey]).contentType == .gpx)
        #expect(try GPXImport.load(from: url).route.count == payload.route.count)
    }

    /// The only directory ``StagedFiles/purge(in:before:)`` is pointed at.
    @Test("a staged export sits in the directory the purge sweeps")
    func stagesInsideTheSweptDirectory() async throws {
        let url = try await GPXExport.writeTemporaryFile(for: track())
        defer { Self.discardStagedExport(at: url) }

        let parent = url.deletingLastPathComponent().deletingLastPathComponent()

        #expect(parent.standardizedFileURL == GPXExport.stagingDirectory.standardizedFileURL)
    }

    /// In one directory the second would overwrite the first, or be renamed to
    /// `…-1.gpx`.
    @Test("exporting the same hike twice stages two files under one name")
    func stagesRepeatedExportsSeparately() async throws {
        let payload = track()

        let first = try await GPXExport.writeTemporaryFile(for: payload)
        let second = try await GPXExport.writeTemporaryFile(for: payload)
        defer {
            Self.discardStagedExport(at: first)
            Self.discardStagedExport(at: second)
        }

        #expect(first != second)
        #expect(first.lastPathComponent == second.lastPathComponent)
        // The second export's purge must leave the first one's file, which a
        // share can still be copying.
        #expect(FileManager.default.fileExists(atPath: first.path))
    }

    @Test("the purge takes exports older than the cutoff and leaves the rest")
    func purgesOnlyStaleStagedExports() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "purge-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cutoff = Date.now.addingTimeInterval(-60)
        let stale = try Self.stageDirectory(
            named: "stale",
            in: directory,
            modified: cutoff.addingTimeInterval(-60)
        )
        let fresh = try Self.stageDirectory(named: "fresh", in: directory)

        StagedFiles.purge(in: directory, before: cutoff)

        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path))
    }

    /// The state before the first share, which begins by sweeping.
    @Test("purging a directory that was never created does nothing")
    func purgesMissingDirectoryQuietly() {
        let missing = FileManager.default.temporaryDirectory
            .appending(path: "absent-\(UUID().uuidString)", directoryHint: .isDirectory)

        StagedFiles.purge(in: missing, before: .now)

        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }
}

// MARK: - Delivery

private extension GPXExportTests {
    struct DeliveredFile: Sendable {
        var name: String
        var contentType: UTType?
        var contents: Data
        /// Whether a file arrived, and not bytes the system spooled to disk.
        var isFile: Bool
    }

    struct NothingDelivered: Error {}

    /// Takes delivery the way a receiving app does. Everything asserted on is
    /// read inside the callback, because `NSItemProvider` deletes the file
    /// when it returns.
    ///
    /// `loadItem` is asked first, because it tells the two apart: a file comes
    /// back as a `URL` and bytes as `Data`, where `loadFileRepresentation`
    /// spools the bytes to a file and hides the difference. It is deprecated
    /// in iOS 27 for `loadObject(ofClass:)`, which cannot tell them apart
    /// either, so the warning is ignored here and nowhere else.
    @diagnose(DeprecatedDeclaration, as: ignored)
    static func receiveFile(
        ofType identifier: String,
        from provider: NSItemProvider
    ) async throws -> DeliveredFile {
        let item = try? await provider.loadItem(forTypeIdentifier: identifier)
        let isFile = item is URL
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(
                forTypeIdentifier: identifier
            ) { url, error in
                continuation.resume(with: Result {
                    if let error { throw error }
                    guard let url else { throw NothingDelivered() }
                    return DeliveredFile(
                        name: url.lastPathComponent,
                        contentType: try url.resourceValues(
                            forKeys: [.contentTypeKey]
                        ).contentType,
                        contents: try Data(contentsOf: url),
                        isFile: isFile
                    )
                })
            }
        }
    }

    /// A staged export as the purge sees one. Dated after it is filled,
    /// because the write would reset the date.
    static func stageDirectory(
        named name: String,
        in parent: URL,
        modified: Date? = nil
    ) throws -> URL {
        let directory = parent.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        try Data("<gpx/>".utf8).write(
            to: directory.appending(path: "Hike.gpx", directoryHint: .notDirectory)
        )
        guard let modified else { return directory }
        try FileManager.default.setAttributes(
            [.modificationDate: modified],
            ofItemAtPath: directory.path
        )
        return directory
    }
}

/// Shared with `GPXExportTests+FileName.swift`, which stages files of its own.
extension GPXExportTests {
    static func discardStagedExport(at url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}
