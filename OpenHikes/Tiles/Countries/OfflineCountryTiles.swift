//
//  OfflineCountryTiles.swift
//  OpenHikes
//
//  The downloaded countries, as the map draws from them: their archives,
//  opened, and the drawing of a tile out of them. ``TileCache`` asks here
//  before the network policy and the tile server, so a country draws with no
//  signal and costs the server nothing. The squares each area holds are read
//  here too (``DownloadedSquares``).
//
//  The drawing is the one ``VectorTileClient`` does for a tile off the server,
//  in the archives' language and the provider's palette, so a tile drawn from a
//  country is the tile the server's bytes would have drawn.
//
//  The cache files a drawn tile under the provider's key, which says nothing of
//  the build it was drawn from. ``OfflineCountryArchives/redraws(_:drawnAt:)``
//  has a tile drawn before a build came drawn again; it compares outlines and
//  dates and never opens a file, so the map's draw pass may ask it.
//

import Foundation
import OpenHikesShared
import os
import Synchronization

/// The archives of every downloaded country, readable from any thread.
nonisolated final class OfflineCountryArchives: Sendable {
    static let shared = OfflineCountryArchives()

    struct Country: Sendable {
        let record: OfflineCountryStore.Record
        /// Its files that opened, the basemap always among them.
        let archives: [OfflineCountryManifest.Role: PMTilesArchive]
        /// When what is drawn from it now arrived: its install, or the moment
        /// this launch put it in place of another build, whichever is later. A
        /// file the same build gained since is newer than that moment.
        let arrivedAt: Date

        var id: String { record.country.id }

        init(
            record: OfflineCountryStore.Record,
            archives: [OfflineCountryManifest.Role: PMTilesArchive],
            replacedAt: Date? = nil
        ) {
            self.record = record
            self.archives = archives
            arrivedAt = max(record.installedAt, replacedAt ?? record.installedAt)
        }

        /// Whether its record lists a file of `role` that reaches `zoom` and did
        /// not open.
        func lacks(_ role: OfflineCountryManifest.Role, at zoom: Int) -> Bool {
            archives[role] == nil && record.files.contains { file in
                file.role == role && file.minimumZoom <= zoom && zoom <= file.maximumZoom
            }
        }
    }

    struct Found: Sendable {
        let dataTile: VectorTileAddress
        let basemap: Data
        let extras: Data?
        /// `false` where the area has a file of extras for the tile that did
        /// not open or could not be read, so what they hold is not known.
        let hasItsExtras: Bool
    }

    /// Behind one lock, so that no reader sees a build with another's date.
    private struct State {
        /// The newest build first, and one build's areas by code, so that which
        /// of two areas answers for ground they share is the same at every
        /// launch.
        var countries: [Country] = []
        /// When each area's build took the place of another one here, this
        /// launch: later than its install by as long as opening it took, and a
        /// tile drawn in between came out of the old build. Kept for an area no
        /// longer among ``countries``, whose map may open again.
        var replacedAt: [String: Date] = [:]
    }

    private static let logger = Logger(subsystem: "OpenHikes", category: "OfflineCountries")
    private let state = Mutex(State())

    /// A reader takes them and lets the lock go before it reads a file.
    private var countries: [Country] { state.withLock { $0.countries } }

    var isEmpty: Bool { state.withLock { $0.countries.isEmpty } }

    func replace(with countries: [Country]) {
        let now = Date()
        let newestFirst = countries.sorted { first, second in
            let builds = (first.record.country.build, second.record.country.build)
            return builds.0 == builds.1 ? first.id < second.id : builds.0 > builds.1
        }
        state.withLock { state in
            let builds = Dictionary(
                state.countries.map { ($0.id, $0.record.country.build) },
                uniquingKeysWith: { first, _ in first }
            )
            state.countries = newestFirst.map { country in
                if let previous = builds[country.id], previous != country.record.country.build {
                    state.replacedAt[country.id] = now
                }
                return Country(
                    record: country.record,
                    archives: country.archives,
                    replacedAt: state.replacedAt[country.id]
                )
            }
        }
    }

    /// Whether a tile drawn at `storedAt` is to be drawn again: a country whose
    /// outline holds the middle of `target` came after it. The middle, because
    /// a country is cut along its outline grown by a margin, so it has every
    /// tile whose middle the outline holds.
    func redraws(_ target: VectorTileAddress, drawnAt storedAt: Date) -> Bool {
        let newer = countries.filter { $0.arrivedAt > storedAt }
        guard !newer.isEmpty else { return false }
        let middle = Self.middle(of: target)
        return newer.contains { $0.record.country.contains(longitude: middle.longitude, latitude: middle.latitude) }
    }

    /// Whether a downloaded country draws `target` with no signal: its outline
    /// holds the tile's middle, and its files have the tile it would be drawn
    /// from, to `deepest`. Read from the archives' directories, never a tile's
    /// bytes.
    ///
    /// What asks this keeps a tile too many and never one too few, so every
    /// doubt answers no: a tile held only by the margin, a zoom the files do
    /// not reach, a gap in the archive, a directory that could not be read.
    func holds(_ target: VectorTileAddress, deepest: Int) -> Bool {
        let held = countries
        guard !held.isEmpty else { return false }
        let middle = Self.middle(of: target)
        return held.contains { country in
            guard country.record.country.contains(longitude: middle.longitude, latitude: middle.latitude)
            else { return false }
            return [country.archives[.detail], country.archives[.basemap]].contains { basemap in
                guard let basemap, let dataTile = Self.dataTile(of: target, deepest: deepest, in: basemap) else {
                    return false
                }
                return (try? basemap.contains(z: dataTile.z, x: dataTile.x, y: dataTile.y)) == true
            }
        }
    }

    /// When the trail graph's region named `name` came onto this device in a
    /// download that holds it, the latest where two areas do, or `nil` where
    /// none does.
    ///
    /// Whether an area holds the region is its trail graph file's to say, never
    /// the area's bounds, which are its map's: the trail graph is cut with a
    /// wider margin. Read from the file's directories, never a tile's bytes, so
    /// a provider may ask it each time it reads a region it keeps.
    func trailGraphSquareArrival(named name: String) -> Date? {
        guard let tile = SquareArchive.routing.tile(named: name) else { return nil }
        let arrivals = countries.compactMap { country -> Date? in
            guard let routing = country.archives[.routing],
                  (try? routing.contains(z: tile.zoom, x: tile.x, y: tile.y)) == true
            else { return nil }
            return country.arrivedAt
        }
        return arrivals.max()
    }

    /// The squares of `set` among `names` that a downloaded area covers, by
    /// name, each its file's bytes. A name missing from the answer is a square
    /// no area here covers, or whose file could not be read. A set's file is
    /// the role of the set's own name, and no area has one of the hiking
    /// routes.
    ///
    /// Of two areas that cover a square, the newer build's answers.
    func squares(named names: [String], of set: SquareArchive) -> [String: Data] {
        guard let role = OfflineCountryManifest.Role(rawValue: set.rawValue) else { return [:] }
        let held = countries.filter { $0.archives[role] != nil }
        guard !held.isEmpty else { return [:] }
        var found: [String: Data] = [:]
        for name in names {
            guard let tile = set.tile(named: name) else { continue }
            for country in held {
                guard let archive = country.archives[role] else { continue }
                do {
                    guard let bytes = try archive.tile(z: tile.zoom, x: tile.x, y: tile.y) else { continue }
                    found[name] = bytes
                    break
                } catch {
                    let reason = String(describing: error)
                    Self.logger.error(
                        """
                        Country \(country.id, privacy: .public)'s \(set.rawValue, privacy: .public) \
                        unreadable: \(reason, privacy: .public)
                        """
                    )
                }
            }
        }
        return found
    }

    private static func middle(of tile: VectorTileAddress) -> (longitude: Double, latitude: Double) {
        let size = Double(1 << tile.z)
        return (
            Mercator.longitude(unitX: (Double(tile.x) + 0.5) / size),
            Mercator.latitude(unitY: (Double(tile.y) + 0.5) / size)
        )
    }

    /// The bytes the downloaded areas have for `target`, from the tile at the
    /// deepest zoom both the files and `deepest` reach, or `nil` where no area
    /// holds it. A zoom-14 tile answers for zoom 15 and closer only where no
    /// area has the zoom-15 one. Of two areas that hold it alike, the newer
    /// build's answers.
    ///
    /// The extras come from the same area's files, from `extrasFrom` down, so a
    /// tile drawn offline is drawn from one build. A basemap that cannot be
    /// read is passed over, and extras that cannot are left out
    /// (``Found/hasItsExtras``).
    func tile(for target: VectorTileAddress, deepest: Int, extrasFrom extrasZoom: Int?) -> Found? {
        let held = countries.filter { Self.box(of: target, meets: $0.record.country.bounds) }
        let layers: [(basemap: PMTilesArchive?, extras: OfflineCountryManifest.Role, country: Country)] =
            held.map { ($0.archives[.detail], .detailExtras, $0) }
            + held.map { ($0.archives[.basemap], .extras, $0) }
        for case let (basemap?, extras, country) in layers where target.z >= Int(basemap.header.minimumZoom) {
            if let found = Self.tile(
                for: target, deepest: deepest, extrasFrom: extrasZoom, in: basemap, extras, of: country
            ) {
                return found
            }
        }
        return nil
    }

    private static func tile(
        for target: VectorTileAddress,
        deepest: Int,
        extrasFrom extrasZoom: Int?,
        in basemap: PMTilesArchive,
        _ extras: OfflineCountryManifest.Role,
        of country: Country
    ) -> Found? {
        guard let dataTile = dataTile(of: target, deepest: deepest, in: basemap) else { return nil }
        do {
            guard let bytes = try basemap.tile(z: dataTile.z, x: dataTile.x, y: dataTile.y) else { return nil }
            var added: Data?
            var hasItsExtras = true
            if let extrasZoom, dataTile.z >= extrasZoom {
                hasItsExtras = !country.lacks(extras, at: dataTile.z)
                do {
                    added = try country.archives[extras]?.tile(z: dataTile.z, x: dataTile.x, y: dataTile.y)
                } catch {
                    hasItsExtras = false
                    let reason = String(describing: error)
                    let id = country.id
                    logger.error("Country \(id, privacy: .public) extras unreadable: \(reason, privacy: .public)")
                }
            }
            return Found(dataTile: dataTile, basemap: bytes, extras: added, hasItsExtras: hasItsExtras)
        } catch {
            let reason = String(describing: error)
            logger.error("Country \(country.id, privacy: .public) unreadable: \(reason, privacy: .public)")
            return nil
        }
    }

    /// The archive tile `target` is drawn from: itself, or the one around it at
    /// the deepest zoom both `basemap` and `deepest` reach. `nil` where that
    /// zoom is above the archive's first.
    private static func dataTile(
        of target: VectorTileAddress,
        deepest: Int,
        in basemap: PMTilesArchive
    ) -> VectorTileAddress? {
        let zoom = min(target.z, deepest, Int(basemap.header.maximumZoom))
        guard zoom >= Int(basemap.header.minimumZoom) else { return nil }
        let shift = target.z - zoom
        return VectorTileAddress(z: zoom, x: target.x >> shift, y: target.y >> shift)
    }

    static func box(of tile: VectorTileAddress, meets bounds: OfflineCountryManifest.Bounds) -> Bool {
        let west = SlippyTileMath.lon(x: tile.x, z: tile.z)
        let east = SlippyTileMath.lon(x: tile.x + 1, z: tile.z)
        let north = SlippyTileMath.lat(y: tile.y, z: tile.z)
        let south = SlippyTileMath.lat(y: tile.y + 1, z: tile.z)
        return west <= bounds.east && east >= bounds.west && south <= bounds.north && north >= bounds.south
    }
}

/// Draws a provider's tile out of the downloaded countries.
nonisolated final class OfflineCountryDrawing: Sendable {
    private let sources: VectorTileArchives
    private let archives: OfflineCountryArchives
    /// Where the heights of a tile's ground are read, or `nil` to draw no
    /// relief.
    private let relief: ReliefSquares?

    enum Answer: Sendable, Equatable {
        case png(Data)
        /// The tile drawn without extras that could not be read, or without all
        /// of its relief, because some of the heights are not on this device:
        /// shown, and not kept as the tile.
        case provisional(Data)
        /// A country holds the tile, and its heights are to be fetched first:
        /// ``fetched(forKey:)`` draws it.
        case awaitsHeights
    }

    init(sources: VectorTileArchives, archives: OfflineCountryArchives, relief: ReliefSquares? = nil) {
        self.sources = sources
        self.archives = archives
        self.relief = relief
    }

    /// See ``OfflineCountryArchives/redraws(_:drawnAt:)``.
    func redraws(_ key: String, drawnAt storedAt: Date) -> Bool {
        guard !archives.isEmpty,
              let named = TileCacheKey.named(key),
              sources.source(for: named.providerID) != nil
        else { return false }
        return archives.redraws(VectorTileAddress(z: named.z, x: named.x, y: named.y), drawnAt: storedAt)
    }

    /// Whether a downloaded country draws the tile `key` names, which it does
    /// only for a provider drawn from vector tiles. See
    /// ``OfflineCountryArchives/holds(_:deepest:)``.
    func holds(_ key: String) -> Bool {
        guard !archives.isEmpty,
              let named = TileCacheKey.named(key),
              let source = sources.source(for: named.providerID)
        else { return false }
        return archives.holds(VectorTileAddress(z: named.z, x: named.x, y: named.y), deepest: source.maximumZ)
    }

    /// The tile `key` names, drawn out of a downloaded country, or `nil` when
    /// the provider draws no vector tiles, no country holds the tile, or it
    /// could not be drawn.
    ///
    /// Where the provider draws relief and the device lacks some of the
    /// heights, the tile waits for them if `mayFetch`, and is otherwise drawn
    /// with the relief of the squares there are and not kept.
    func answer(forKey key: String, mayFetch: Bool) -> Answer? {
        guard let held = held(forKey: key) else { return nil }
        guard let relief, shadesRelief(of: held) else { return drawn(held, with: .unshaded) }
        // Asked before anything is sampled: a tile that waits would have its
        // ground sampled twice.
        guard relief.holdsSquares(under: held.target) || !mayFetch else { return .awaitsHeights }
        return drawn(held, with: relief.heldHeights(under: held.target))
    }

    /// The tile `key` names, drawn once the heights its relief is drawn from
    /// have been fetched. `nil` for a tile no country holds and for a provider
    /// that draws no relief, which ``answer(forKey:mayFetch:)`` has already
    /// drawn.
    @concurrent
    func fetched(forKey key: String) async -> Answer? {
        guard let relief, let held = shaded(forKey: key) else { return nil }
        return drawn(held, with: await relief.heights(under: held.target))
    }

    /// The tile `key` names, drawn ahead of the heights ``fetched(forKey:)`` is
    /// still to fetch for it, to be shown until they arrive. `nil` unless a
    /// country holds the tile, its map draws relief, and a square of its ground
    /// is not on the device.
    func aheadOfItsHeights(forKey key: String) -> Data? {
        guard let relief, let held = shaded(forKey: key), !relief.holdsSquares(under: held.target)
        else { return nil }
        guard case let .unavailable(partial) = relief.heldHeights(under: held.target) else { return nil }
        return drawing(of: held, heights: partial).png
    }

    /// `held` drawn with what became of its heights.
    private func drawn(_ held: Held, with heights: ReliefSquares.Answer) -> Answer? {
        let (ground, hasItsRelief): (ReliefHeights?, Bool) = switch heights {
        case let .heights(whole): (whole, true)
        case .unshaded: (nil, true)
        case let .unavailable(partial): (partial, false)
        }
        let drawing = drawing(of: held, heights: ground)
        guard let png = drawing.png else { return nil }
        let hasItsExtras = held.found.hasItsExtras && !drawing.extrasUnreadable
        return hasItsExtras && hasItsRelief ? .png(png) : .provisional(png)
    }

    /// The tile `key` names where a country holds it and its provider shades
    /// its relief: asked of the key before any archive is read, so a tile of a
    /// map with no relief costs a lookup.
    private func shaded(forKey key: String) -> Held? {
        guard let providerID = TileCacheKey.named(key)?.providerID,
              TileProvider.relief(forProviderID: providerID) != nil,
              let held = held(forKey: key),
              shadesRelief(of: held)
        else { return nil }
        return held
    }

    private struct Held {
        let providerID: String
        let target: VectorTileAddress
        let reader: VectorTileRasterizer.Reader
        let found: OfflineCountryArchives.Found
    }

    private func held(forKey key: String) -> Held? {
        guard !archives.isEmpty,
              let named = TileCacheKey.named(key),
              let source = sources.source(for: named.providerID)
        else { return nil }
        let target = VectorTileAddress(z: named.z, x: named.x, y: named.y)
        let reader = sources.reader
        return archives.tile(for: target, deepest: source.maximumZ, extrasFrom: source.extras?.minimumZ)
            .map { Held(providerID: named.providerID, target: target, reader: reader, found: $0) }
    }

    private func shadesRelief(of held: Held) -> Bool {
        TileProvider.relief(forProviderID: held.providerID) != nil && ReliefSquares.shades(held.target)
    }

    private func drawing(of held: Held, heights: ReliefHeights?) -> VectorTileRasterizer.ArchiveDrawing {
        let found = held.found
        let origin = "country tile \(found.dataTile.z)/\(found.dataTile.x)/\(found.dataTile.y)"
        return VectorTileRasterizer.png(
            basemap: .init(data: found.basemap, origin: origin),
            extras: found.extras.map { .init(data: $0, origin: origin) },
            from: found.dataTile,
            drawing: held.target,
            reader: held.reader,
            providerID: held.providerID,
            heights: heights
        )
    }
}
