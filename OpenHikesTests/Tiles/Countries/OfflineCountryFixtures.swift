//
//  OfflineCountryFixtures.swift
//  OpenHikesTests
//
//  What the downloaded-country suites build on: a country as the manifest
//  lists it, a real PMTiles archive written the way the cutting tool writes
//  one, a directory of the suite's own for the store, and stand-ins for the
//  tile server and the background session, so no suite reaches either.
//

import CoreLocation
import CryptoKit
import Foundation
@testable import OpenHikes
import OpenHikesData
import Synchronization
import Testing

// swiftlint:disable no_magic_numbers

nonisolated enum OfflineCountryFixture {
    /// A square of Slovenia's size around Ljubljana, as its outline too.
    static let bounds = OfflineCountryManifest.Bounds(west: 13.3, south: 45.4, east: 16.6, north: 46.9)
    /// A square north of it, sharing its northern edge, standing for Austria.
    static let northernBounds = OfflineCountryManifest.Bounds(west: 9.5, south: 46.9, east: 17.2, north: 49.0)

    /// `bounds` as an outline: one ring, closed.
    static func outline(of bounds: OfflineCountryManifest.Bounds) -> [[[Double]]] {
        [
            [
                [bounds.west, bounds.south], [bounds.east, bounds.south],
                [bounds.east, bounds.north], [bounds.west, bounds.north],
                [bounds.west, bounds.south],
            ],
        ]
    }

    /// An area whose basemap is `bytes`, and its other files the others
    /// given, named and summed as the manifest would name and sum them. A
    /// region when `group` names its country.
    static func country(
        bytes: Data,
        id: String = "SI",
        build: String = "20261117",
        extras: Data? = nil,
        detail: Data? = nil,
        detailExtras: Data? = nil,
        trails: Data? = nil,
        elevation: Data? = nil,
        routing: Data? = nil,
        places: Data? = nil,
        group: String? = nil,
        names: [String: String] = [:],
        schema: Int = OfflineCountryManifest.readableSchema
    ) -> OfflineCountryManifest.Country {
        var files = [file(.basemap, name: "\(id)-\(build).pmtiles", bytes: bytes)]
        for (role, infix, data) in [
            (OfflineCountryManifest.Role.extras, "extras-", extras),
            (.detail, "detail-", detail),
            (.detailExtras, "detail-extras-", detailExtras),
            (.trails, "trails-", trails),
            (.elevation, "elevation-", elevation),
            (.routing, "routing-", routing),
            (.places, "places-", places),
        ] {
            if let data { files.append(file(role, name: "\(id)-\(infix)\(build).pmtiles", bytes: data)) }
        }
        return OfflineCountryManifest.Country(
            id: id,
            group: group,
            names: names,
            build: build,
            schema: schema,
            bounds: bounds,
            outline: outline(of: bounds),
            files: files
        )
    }

    /// A second country, Austria, filling ``northernBounds``.
    static func northernCountry(bytes: Data) -> OfflineCountryManifest.Country {
        var country = country(bytes: bytes, id: "AT")
        country.bounds = northernBounds
        country.outline = outline(of: northernBounds)
        return country
    }

    /// A country shaped like a U inside ``bounds``: two arms joined across
    /// the south, with a bay between them open to the north, which a
    /// straight leg from one arm to the other crosses.
    static func concaveCountry(bytes: Data) -> OfflineCountryManifest.Country {
        var country = country(bytes: bytes)
        country.bounds = OfflineCountryManifest.Bounds(west: 13.5, south: 45.6, east: 14.4, north: 46.5)
        country.outline = [
            [
                [13.5, 45.6], [14.4, 45.6], [14.4, 46.5], [14.1, 46.5],
                [14.1, 45.9], [13.8, 45.9], [13.8, 46.5], [13.5, 46.5],
                [13.5, 45.6],
            ],
        ]
        return country
    }

    /// Fiji as the list has it: an island either side of the antimeridian,
    /// each ring cut at it, and bounds from -180° to 180°. The islands run
    /// from 177° E to 178.5° W, 4.5° across the date line, with their
    /// middle at 179.25° E.
    static func dateLineCountry(bytes: Data) -> OfflineCountryManifest.Country {
        var country = country(bytes: bytes, id: "FJ")
        country.bounds = OfflineCountryManifest.Bounds(west: -180, south: -19, east: 180, north: -16)
        country.outline = outline(of: OfflineCountryManifest.Bounds(west: 177, south: -19, east: 180, north: -17))
            + outline(of: OfflineCountryManifest.Bounds(west: -180, south: -18.5, east: -178.5, north: -16))
        return country
    }

    /// In the concave country's western arm, its eastern one, and in the
    /// bay between them, where a leg from one arm to the other passes.
    static let westernArm = RouteCoordinate(latitude: 46.3, longitude: 13.65)
    static let easternArm = RouteCoordinate(latitude: 46.3, longitude: 14.25)
    static let bay = RouteCoordinate(latitude: 46.3, longitude: 13.95)

    static func file(_ role: OfflineCountryManifest.Role, name: String, bytes: Data) -> OfflineCountryManifest.File {
        OfflineCountryManifest.File(
            role: role,
            path: "countries/\(name)",
            byteCount: Int64(bytes.count),
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            minimumZoom: squares(of: role)?.zoom ?? (role.isDetail ? 15 : 0),
            maximumZoom: squares(of: role)?.zoom ?? (role.isDetail ? 15 : 14)
        )
    }

    /// The roles whose files hold squares, one a set.
    static let squareRoles = OfflineCountryManifest.Role.allCases.filter { squares(of: $0) != nil }

    /// The set of squares a file of `role` holds, or `nil` for a map's.
    static func squares(of role: OfflineCountryManifest.Role) -> SquareArchive? {
        switch role {
        case .trails: .trails
        case .elevation: .elevation
        case .routing: .routing
        case .places: .places
        case .basemap, .extras, .detail, .detailExtras: nil
        }
    }

    static func manifest(_ countries: [OfflineCountryManifest.Country]) -> OfflineCountryManifest {
        OfflineCountryManifest(version: OfflineCountryManifest.currentVersion, countries: countries)
    }

    /// An archive holding `tiles`, each its own bytes, laid out as the tool
    /// lays one out: leaf directories once the root would pass its 16 KiB.
    /// `tileCompression` is only what the header says: the bytes go in as
    /// they are given.
    static func archive(
        _ tiles: [VectorTileAddress: Data],
        maximumZoom: Int,
        minimumZoom: Int = 0,
        tileCompression: PMTilesCompression = .uncompressed
    ) -> Data {
        let sorted = tiles.map { (id: PMTilesTileID.id(z: $0.key.z, x: $0.key.x, y: $0.key.y), bytes: $0.value) }
            .sorted { $0.id < $1.id }
        var data = Data()
        var entries: [PMTilesEntry] = []
        for tile in sorted {
            let length = UInt64(tile.bytes.count)
            entries.append(PMTilesEntry(tileID: tile.id, offset: UInt64(data.count), length: length, runLength: 1))
            data.append(tile.bytes)
        }
        var header = PMTilesHeader()
        header.minimumZoom = UInt8(minimumZoom)
        header.maximumZoom = UInt8(maximumZoom)
        header.tileType = 1
        header.tileCompression = tileCompression.rawValue
        let prefix = PMTilesLayout.prefix(
            header: header,
            entries: entries,
            metadata: Array("{}".utf8),
            tileDataLength: UInt64(data.count)
        )
        return Data(prefix) + data
    }

    /// The name of the square of `set` a point is in, as the set's library
    /// asks for it. Empty for the hiking routes, which no area has.
    static func squareName(in set: SquareArchive, at latitude: Double, _ longitude: Double) -> String {
        switch set {
        case .trails:
            return TrailCellFixture.name(at: latitude, longitude)
        case .elevation:
            return ElevationSquareGrid.posts(aroundLatitude: latitude, longitude: longitude)
                .map { ElevationSquareGrid.recordName(for: ElevationSquareGrid.place(of: $0.northWest).square) } ?? ""
        case .routing:
            let region = TrailGraphRegion(
                containing: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                zoom: RoutingGraphArchive.zoom
            )
            return RoutingGraphArchive.squareName(for: TrailGraphSquare(x: region.x, y: region.y))
        case .places:
            let point = TrailCellBounds(south: latitude, west: longitude, north: latitude, east: longitude)
            return PlaceSquareGrid.squares(covering: point).map(PlaceSquareGrid.recordName(for:)).first ?? ""
        case .routes:
            return ""
        }
    }

    /// An area's file of `set`, holding `bytes` for the square named `name`
    /// and nothing else.
    static func squareFile(of set: SquareArchive, named name: String, holding bytes: Data) -> Data {
        guard let tile = set.tile(named: name) else {
            Issue.record("\(name) is no square of \(set.rawValue)")
            return Data()
        }
        return archive(
            [VectorTileAddress(z: tile.zoom, x: tile.x, y: tile.y): bytes],
            maximumZoom: tile.zoom,
            minimumZoom: tile.zoom
        )
    }

    /// `country` as the archives hold it once it is open: installed at
    /// `installedAt`, and holding `files`, each written to `directory` under
    /// a name of its own, so one opened earlier is not written over.
    static func opened(
        _ country: OfflineCountryManifest.Country,
        holding files: [OfflineCountryManifest.Role: Data],
        in directory: URL,
        installedAt: Date = .now
    ) throws -> OfflineCountryArchives.Country {
        let archives = try files.mapValues { bytes in
            let file = directory.appending(path: "\(UUID().uuidString).pmtiles")
            try bytes.write(to: file)
            return try PMTilesArchive(contentsOf: file)
        }
        return OfflineCountryArchives.Country(
            record: OfflineCountryStore.Record(country: country, installedAt: installedAt),
            archives: archives
        )
    }

    /// ``country(bytes:)`` opened from an archive in `directory` that holds
    /// `tile`, all land, and nothing else.
    static func slovenia(in directory: URL, tile: VectorTileAddress) throws -> OfflineCountryArchives.Country {
        let bytes = archive([tile: VectorTileFixture.landTile], maximumZoom: tile.z)
        return try opened(country(bytes: bytes), holding: [.basemap: bytes], in: directory)
    }

    /// A directory of the calling suite's own, gone when `body` returns.
    static func withDirectory<Result>(_ body: (URL) async throws -> Result) async throws -> Result {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "offline-countries-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        return try await body(directory)
    }
}

// swiftlint:enable no_magic_numbers

/// The tile server, answering with a manifest the suite gives it.
nonisolated final class StubCountryServer: OfflineCountryServing {
    struct Unreachable: Error {}

    /// Whether it keeps requests waiting, and those it keeps.
    private struct Hold {
        var isOn = false
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let answer: Mutex<OfflineCountryManifest?>
    private let held = Mutex(Hold())

    init(_ manifest: OfflineCountryManifest?) {
        answer = Mutex(manifest)
    }

    func serve(_ manifest: OfflineCountryManifest?) {
        answer.withLock { $0 = manifest }
    }

    /// Keeps every request waiting until ``release()``: a read still out.
    func hold() {
        held.withLock { $0.isOn = true }
    }

    /// Answers every request waiting, with what it serves now.
    func release() {
        let waiting = held.withLock { hold in
            defer { hold = Hold() }
            return hold.waiting
        }
        for request in waiting { request.resume() }
    }

    @concurrent
    func manifest() async throws -> OfflineCountryManifest {
        await withCheckedContinuation { request in
            let isHeld = held.withLock { hold in
                if hold.isOn { hold.waiting.append(request) }
                return hold.isOn
            }
            if !isHeld { request.resume() }
        }
        guard let manifest = answer.withLock({ $0 }) else { throw Unreachable() }
        return manifest
    }

    func url(of file: OfflineCountryManifest.File) -> URL {
        URL(filePath: "/countries").appending(path: file.fileName)
    }
}

/// The background session: records what was asked of it, and delivers what
/// the suite says came down.
@MainActor
final class StubCountryDownloader: OfflineCountryDownloading {
    struct Request {
        let key: OfflineCountryDownloadKey
        let resumeData: Data?
        /// The task identifier ``start(_:from:resumeData:)``
        /// answered, one more than the last.
        let task: Int

        var transfer: OfflineCountryTransfer { OfflineCountryTransfer(key: key, task: task) }
    }

    /// A file came down with no store to stage it in.
    struct NowhereToStage: Error {}

    var onEvent: ((OfflineCountryDownloadEvent) -> Void)?
    /// Where a file that lands is staged: the store the model looks in.
    private let store: OfflineCountryStore?
    private(set) var requests: [Request] = []
    private(set) var cancelled: [String] = []
    /// The files stopped on their own, their areas' others left running.
    private(set) var cancelledFiles: [OfflineCountryDownloadKey] = []
    /// What a relaunch finds still coming down.
    var stillRunning: [OfflineCountryDownloadKey: Int64] = [:]
    /// Whether ``running()`` keeps its caller waiting until
    /// ``releaseListing()``: a session still listing its tasks.
    var holdsListing = false
    /// The callers ``running()`` keeps waiting.
    private(set) var waitingForListing: [CheckedContinuation<Void, Never>] = []

    init(stagingIn store: OfflineCountryStore? = nil) {
        self.store = store
    }

    @discardableResult func start(_ key: OfflineCountryDownloadKey, from url: URL, resumeData: Data?) -> Int {
        let task = requests.count + 1
        requests.append(Request(key: key, resumeData: resumeData, task: task))
        return task
    }

    func cancel(country: String) {
        cancelled.append(country)
    }

    func cancel(_ key: OfflineCountryDownloadKey) {
        cancelledFiles.append(key)
    }

    func running() async -> [OfflineCountryDownloadKey: Int64] {
        if holdsListing {
            await withCheckedContinuation { waitingForListing.append($0) }
        }
        return stillRunning
    }

    /// Answers every caller ``running()`` kept waiting, with what is
    /// still running now.
    func releaseListing() {
        holdsListing = false
        let waiting = waitingForListing
        waitingForListing = []
        for caller in waiting { caller.resume() }
    }

    /// The last request for `role`'s file came down as `bytes`.
    func land(_ role: OfflineCountryManifest.Role, as bytes: Data) throws {
        guard let request = requests.last(where: { $0.key.role == role }) else { return }
        try land(request, as: bytes)
    }

    /// `request` came down as `bytes`, whichever request is the file's last.
    func land(_ request: Request, as bytes: Data) throws {
        try land(request.transfer, as: bytes)
    }

    /// `transfer` came down as `bytes`, staged as the session stages it.
    func land(_ transfer: OfflineCountryTransfer, as bytes: Data) throws {
        guard let staging = store?.stagingDirectory else { throw NowhereToStage() }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try bytes.write(to: staging.appending(path: transfer.key.fileName))
        onEvent?(.finished(transfer))
    }

    func progress(_ role: OfflineCountryManifest.Role, _ bytes: Int64) {
        guard let request = requests.last(where: { $0.key.role == role }) else { return }
        onEvent?(.wrote(request.transfer, bytes))
    }

    func fail(_ role: OfflineCountryManifest.Role, resumeData: Data?) {
        guard let request = requests.last(where: { $0.key.role == role }) else { return }
        fail(request, resumeData: resumeData)
    }

    /// `request` stopped, as a cancel or a failed connection reports it.
    func fail(_ request: Request, resumeData: Data?, cancelled: Bool = false) {
        onEvent?(.failed(request.transfer, resumeData: resumeData, cancelled: cancelled))
    }
}

/// A model over a store of the suite's own, a stand-in server offering
/// `offered`, and a stand-in session, started and with its list loaded.
@MainActor
struct OfflineCountryHarness {
    let countries: OfflineCountries
    let downloader: StubCountryDownloader
    let archives: OfflineCountryArchives
    let server: StubCountryServer
    let store: OfflineCountryStore

    static func make(
        in directory: URL,
        offering offered: [OfflineCountryManifest.Country],
        defaults: UserDefaults? = nil,
        checksFile: (@Sendable (OfflineCountryManifest.File, URL) async -> Bool)? = nil,
        measuresFiles: (@Sendable ([URL]) async -> Int64?)? = nil,
        stillRunning: [OfflineCountryDownloadKey: Int64] = [:],
        networkDecision: @escaping () -> TileNetworkDecision = { .allowed },
        freeSpace: @escaping () -> Int64? = { 1 << 40 }
    ) async -> Self {
        let madeStore = OfflineCountryStore(directory: directory)
        let madeServer = StubCountryServer(OfflineCountryFixture.manifest(offered))
        let madeDownloader = StubCountryDownloader(stagingIn: madeStore)
        madeDownloader.stillRunning = stillRunning
        let madeArchives = OfflineCountryArchives()
        let model = OfflineCountries(
            store: madeStore,
            server: madeServer,
            downloader: madeDownloader,
            archives: madeArchives,
            defaults: defaults,
            networkDecision: networkDecision,
            freeSpace: freeSpace,
            checksFile: checksFile ?? { file, url in await OfflineCountryStore.isWhole(file, at: url) },
            measuresFiles: measuresFiles ?? { urls in await OfflineCountryStore.byteCount(ofFilesAt: urls) }
        )
        await model.start()
        await model.refreshList()
        return Self(
            countries: model,
            downloader: madeDownloader,
            archives: madeArchives,
            server: madeServer,
            store: madeStore
        )
    }

    /// Lands every file the last requests asked for, with the bytes given.
    func land(_ bytes: [OfflineCountryManifest.Role: Data]) throws {
        for (role, data) in bytes.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            try downloader.land(role, as: data)
        }
    }

    func fileExists(_ file: OfflineCountryManifest.File) -> Bool {
        FileManager.default.fileExists(atPath: store.fileURL(for: file).path)
    }
}

nonisolated extension OfflineCountryStore {
    /// An index that is kept and cannot be read, which is not an empty one.
    struct UnreadableIndex: Error {}

    /// The areas the index names. Throws where it cannot be read, so a test
    /// that expects no areas fails on it rather than passing.
    func indexedRecords() throws -> [Record] {
        switch index() {
        case .holding(let records): return records
        case .unreadable: throw UnreadableIndex()
        }
    }
}
