//
//  OfflineCountryTiles.swift
//  OpenHikes
//
//  The downloaded countries, as the map draws from them: their archives,
//  opened, and the drawing of a tile out of them. ``TileCache`` asks here
//  before it asks the network policy, so a country draws with no signal, and
//  before it asks the tile server, so a country costs the server nothing once
//  it is down. A tile no country holds goes on to the server as it always
//  did.
//
//  The drawing is the one ``VectorTileClient`` does for a tile off the
//  server — the same rasterizer, heights and language, the archives', and
//  the provider's palette — so a tile drawn from a country is the tile the
//  server's bytes would have drawn, and is kept current by the same rule when
//  the language changes (``VectorTileArchives/language``).
//
//  An area's day hikes are here too, for the Community tab's search to read
//  before it asks the tile server (``trailCells(named:)``), its heights, for
//  a line with none (``elevationSquares(_:)``), its trail graph, for a
//  recording, a walk's junctions and the trail maker
//  (``trailGraphSquare(named:)``), and its places, for a place search to
//  read before the tile server and Overpass (``placeSquares(named:)``).
//
//  The cache files a drawn tile under the provider's key, which says nothing
//  of the build it was drawn from, so a tile drawn before a country's build
//  was installed would otherwise answer for a week in place of the new one.
//  ``OfflineCountryArchives/redraws(_:drawnAt:)`` is what has the cache draw
//  it again; it reads outlines and dates, never a file, so the map's draw
//  pass may ask it.
//

import Foundation
import OpenHikesShared
import os
import Synchronization

/// The archives of every downloaded country, readable from any thread.
nonisolated final class OfflineCountryArchives: Sendable {
    /// The one the app's tile cache reads, which the countries' model fills.
    static let shared = OfflineCountryArchives()

    /// A downloaded area, opened.
    struct Country: Sendable {
        /// What it was installed from: the outline, the build and when.
        let record: OfflineCountryStore.Record
        /// Its files that opened, the basemap always among them.
        let archives: [OfflineCountryManifest.Role: PMTilesArchive]
        /// When what is drawn from it now arrived: its install, or the
        /// moment this launch put it in place of another build, whichever is
        /// later: a file the same build gained since is newer than the
        /// moment that build was put in place.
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
    }

    /// What a country holds for a tile: the archive tile it is drawn from,
    /// and that tile's bytes.
    struct Found: Sendable {
        let dataTile: VectorTileAddress
        let basemap: Data
        let extras: Data?
    }

    /// The areas, and what their dates are worked out from, behind one lock
    /// so that no reader sees a build with another's date.
    private struct State {
        /// The newest build first, and one build's areas by code, so that
        /// which of two areas answers for ground they share is the same at
        /// every launch.
        var countries: [Country] = []
        /// When each area's build took the place of another one here, this
        /// launch. Later than its install by as long as opening it took, and
        /// a tile drawn in between came out of the build it replaced. Kept
        /// for an area no longer among ``countries``: one whose map would not
        /// open for a while comes back with the date it had.
        var replacedAt: [String: Date] = [:]
    }

    private static let logger = Logger(subsystem: "OpenHikes", category: "OfflineCountries")
    private let state = Mutex(State())

    /// The areas as they are now. A reader takes them and lets the lock go
    /// before it reads a file.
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

    /// Whether a tile drawn at `storedAt` is to be drawn again: a country
    /// whose outline holds the middle of `target` was installed after it, so
    /// the tile came from an older build or from the server. The middle,
    /// because a country is cut along its outline grown by a margin, so a
    /// tile whose middle the outline holds is one the country has.
    func redraws(_ target: VectorTileAddress, drawnAt storedAt: Date) -> Bool {
        let newer = countries.filter { $0.arrivedAt > storedAt }
        guard !newer.isEmpty else { return false }
        let middle = Self.middle(of: target)
        return newer.contains { $0.record.country.contains(longitude: middle.longitude, latitude: middle.latitude) }
    }

    /// Whether a downloaded country draws `target` with no signal: its
    /// outline holds the tile's middle, by the rule ``redraws(_:drawnAt:)``
    /// reads, and the files ``tile(for:deepest:extrasFrom:)`` would draw it
    /// from, to `deepest`, have the tile it would be drawn from. Read from
    /// the archives' directories, never a tile's bytes.
    ///
    /// What asks this keeps a tile too many and never one too few, so every
    /// doubt answers no: a tile on a country's edge, held only by the margin
    /// it was cut with; a zoom its files do not reach; a gap in its archive,
    /// where the map fell back to the server; and a directory that could not
    /// be read.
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

    /// The day hikes' squares of `names` that a downloaded area covers, by
    /// name, each its ``TrailCellFile``'s bytes: an empty square's too,
    /// which its file holds as a square with no routes. A name missing from
    /// the answer is a square no area here covers, or whose file could not
    /// be read.
    ///
    /// Of two areas that cover a square, the newer build's answers, so the
    /// seam between two areas downloaded a refresh apart is read as the
    /// newer one has it; the squares the device keeps from the tile server
    /// mix builds the same way (``TrailCellStore``).
    func trailCells(named names: [String]) -> [String: Data] {
        squares(named: names, of: .trails)
    }

    /// The heights' squares of `squares` that a downloaded area covers, each
    /// its ``ElevationSquareFile``'s bytes: a square at sea level too, which
    /// its file holds as posts at 0 m where the tile server has no tile. A
    /// square missing from the answer is one no area here covers, or whose
    /// file could not be read. Of two areas that cover a square, the newer
    /// build's answers, as for the day hikes.
    func elevationSquares(_ squares: [ElevationSquare]) -> [ElevationSquare: Data] {
        let names = squares.map(ElevationSquareGrid.recordName(for:))
        let found = self.squares(named: names, of: .elevation)
        guard !found.isEmpty else { return [:] }
        return Dictionary(
            zip(squares, names).compactMap { square, name in found[name].map { (square, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// The trail graph's region named `name`
    /// (``RoutingGraphArchive/squareName(for:)``) where a downloaded area
    /// covers it: its ``TrailGraphSquareFile``'s bytes, an empty region's
    /// too, which its file holds as a region with no ways. `nil` for a
    /// region no area here covers, or whose file could not be read. Of two
    /// areas that cover a region, the newer build's answers, as for the day
    /// hikes.
    func trailGraphSquare(named name: String) -> Data? {
        squares(named: [name], of: .routing)[name]
    }

    /// The places' squares of `names` that a downloaded area covers, by
    /// name, each its ``PlaceSquareFile``'s bytes: an empty square's too,
    /// which its file holds as a square with no places. A name missing from
    /// the answer is a square no area here covers, or whose file could not
    /// be read. Of two areas that cover a square, the newer build's answers,
    /// as for the day hikes.
    func placeSquares(named names: [String]) -> [String: Data] {
        squares(named: names, of: .places)
    }

    /// When the trail graph's region named `name` came onto this device in a
    /// download that holds it: the area's ``Country/arrivedAt``, which
    /// ``redraws(_:drawnAt:)`` reads too, and the latest of them where two
    /// areas hold it. `nil` where no download holds the region.
    ///
    /// Whether an area holds the region is its trail graph file's to say,
    /// the file ``trailGraphSquare(named:)`` reads the region out of, and
    /// never the area's bounds: those are its map's, and the trail graph is
    /// cut with a wider margin round the outline than the map
    /// (`Scripts/offline-countries.sh`), so a region past the map's edge is
    /// the download's too, and a copy kept from before it came is not.
    /// Read from the file's directories, never a tile's bytes, so a provider
    /// may ask it each time it reads a region it keeps.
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

    /// The tiles of `set`'s squares named `names`, read out of each area's
    /// file of them, the newest build's first. A set's file is the role of
    /// the set's own name, and no area has one of the hiking routes.
    private func squares(named names: [String], of set: SquareArchive) -> [String: Data] {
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
    /// deepest zoom both the files and `deepest` reach, or `nil` where no
    /// area holds it. Zoom 15 and closer come from the zoom-15 files of any
    /// area that has the tile there, and from a zoom-14 tile around it only
    /// where none does. Of two areas that hold it alike, the newer build's
    /// answers, as for the day hikes.
    ///
    /// The extras come from the same area's files, from `extrasFrom` down, so
    /// a tile drawn offline is drawn from one build. A file that cannot be
    /// read is passed over, as an area that does not hold the tile is.
    func tile(for target: VectorTileAddress, deepest: Int, extrasFrom extrasZoom: Int?) -> Found? {
        let held = countries.filter { Self.box(of: target, meets: $0.record.country.bounds) }
        let layers: [(basemap: PMTilesArchive?, extras: PMTilesArchive?, country: Country)] =
            held.map { ($0.archives[.detail], $0.archives[.detailExtras], $0) }
            + held.map { ($0.archives[.basemap], $0.archives[.extras], $0) }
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
        _ extras: PMTilesArchive?,
        of country: Country
    ) -> Found? {
        guard let dataTile = dataTile(of: target, deepest: deepest, in: basemap) else { return nil }
        do {
            guard let bytes = try basemap.tile(z: dataTile.z, x: dataTile.x, y: dataTile.y) else { return nil }
            var added: Data?
            if let extrasZoom, dataTile.z >= extrasZoom {
                do {
                    added = try extras?.tile(z: dataTile.z, x: dataTile.x, y: dataTile.y)
                } catch {
                    // The basemap is drawn without them, as where they hold nothing.
                    let reason = String(describing: error)
                    let id = country.id
                    logger.error("Country \(id, privacy: .public) extras unreadable: \(reason, privacy: .public)")
                }
            }
            return Found(dataTile: dataTile, basemap: bytes, extras: added)
        } catch {
            let reason = String(describing: error)
            logger.error("Country \(country.id, privacy: .public) unreadable: \(reason, privacy: .public)")
            return nil
        }
    }

    /// The archive tile `target` is drawn from: itself, or the one around it
    /// at the deepest zoom both `basemap` and `deepest` reach. `nil` where
    /// that zoom is above the archive's first.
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

    /// Whether the tile's ground meets `bounds` at all.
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
    /// Where the heights of a tile's ground are read, for the providers
    /// that draw their relief, or `nil` to draw none.
    private let relief: ReliefSquares?
    private let language: String

    /// What the countries make of a tile.
    enum Answer: Sendable, Equatable {
        /// The tile, drawn, as PNG bytes.
        case png(Data)
        /// The tile drawn without all of the relief its provider draws,
        /// because some of the heights are not on this device and may not
        /// be fetched, or could not be: shown, and not kept as the tile.
        case provisional(Data)
        /// A country holds the tile, and the heights its relief is drawn
        /// from are to be fetched first: ``fetched(forKey:)`` draws it.
        case awaitsHeights
    }

    init(sources: VectorTileArchives, archives: OfflineCountryArchives, relief: ReliefSquares? = nil) {
        self.sources = sources
        self.archives = archives
        self.relief = relief
        language = sources.language
    }

    /// Whether the cache's copy of the tile `key` names, drawn at `storedAt`,
    /// is to be drawn again out of a country installed since. See
    /// ``OfflineCountryArchives/redraws(_:drawnAt:)``.
    func redraws(_ key: String, drawnAt storedAt: Date) -> Bool {
        guard !archives.isEmpty,
              let named = TileCacheKey.named(key),
              sources.source(for: named.providerID) != nil
        else { return false }
        return archives.redraws(VectorTileAddress(z: named.z, x: named.x, y: named.y), drawnAt: storedAt)
    }

    /// Whether a downloaded country draws the tile `key` names, for a
    /// provider drawn from vector tiles: any other provider's tile of the
    /// same ground is no country's. See
    /// ``OfflineCountryArchives/holds(_:deepest:)``.
    func holds(_ key: String) -> Bool {
        guard !archives.isEmpty,
              let named = TileCacheKey.named(key),
              let source = sources.source(for: named.providerID)
        else { return false }
        return archives.holds(VectorTileAddress(z: named.z, x: named.x, y: named.y), deepest: source.maximumZ)
    }

    /// The tile `key` names, drawn out of a downloaded country, or `nil`
    /// when the provider draws no vector tiles, no country holds the tile,
    /// or it could not be drawn.
    ///
    /// A provider that draws its relief is drawn with the heights this
    /// device holds, which a country downloaded with its elevation mostly
    /// are. Where it holds too few, the tile waits for the rest
    /// (``Answer/awaitsHeights``) if `mayFetch`, and is otherwise drawn
    /// with the relief of the squares there are and not kept: with no
    /// signal a country still draws its map, and its own side of a tile on
    /// its edge keeps its relief, though the tile's ground reaches past the
    /// heights the country brought.
    func answer(forKey key: String, mayFetch: Bool) -> Answer? {
        guard let held = held(forKey: key) else { return nil }
        guard let relief, shadesRelief(of: held) else { return png(of: held, heights: nil).map(Answer.png) }
        // Asked before anything is sampled: a tile that waits is drawn by
        // ``fetched(forKey:)``, and its ground would be sampled twice.
        guard relief.holdsSquares(under: held.target) || !mayFetch else { return .awaitsHeights }
        return drawn(held, with: relief.heldHeights(under: held.target))
    }

    /// The tile `key` names, drawn out of a downloaded country once the
    /// heights its relief is drawn from have been fetched; with the relief
    /// of the squares that came, and not to be kept, where some could not
    /// be. `nil` for a tile no country holds and for a provider that draws
    /// no relief, which ``answer(forKey:mayFetch:)`` has already drawn.
    @concurrent
    func fetched(forKey key: String) async -> Answer? {
        guard let relief, let held = shaded(forKey: key) else { return nil }
        return drawn(held, with: await relief.heights(under: held.target))
    }

    /// The tile `key` names, drawn out of a downloaded country ahead of the
    /// heights ``fetched(forKey:)`` is still to fetch for it: the country's
    /// map, with the relief of the squares the device holds, to be shown
    /// until the rest arrive. `nil` unless a country holds the tile, its
    /// map draws relief, and a square of its ground is not on the device.
    func aheadOfItsHeights(forKey key: String) -> Data? {
        guard let relief, let held = shaded(forKey: key), !relief.holdsSquares(under: held.target)
        else { return nil }
        guard case let .unavailable(partial) = relief.heldHeights(under: held.target) else { return nil }
        return png(of: held, heights: partial)
    }

    /// `held` drawn with what became of its heights: the tile where they
    /// are whole or it has none to draw, and otherwise a tile not to be
    /// kept, with the relief of the squares there are.
    private func drawn(_ held: Held, with heights: ReliefSquares.Answer) -> Answer? {
        switch heights {
        case let .heights(whole): png(of: held, heights: whole).map(Answer.png)
        case .unshaded: png(of: held, heights: nil).map(Answer.png)
        case let .unavailable(partial): png(of: held, heights: partial).map(Answer.provisional)
        }
    }

    /// The tile `key` names where a country holds it and its provider
    /// shades its relief: asked of the key before any archive is read, so
    /// a tile of a map with no relief costs a lookup.
    private func shaded(forKey key: String) -> Held? {
        guard let providerID = TileCacheKey.named(key)?.providerID,
              TileProvider.relief(forProviderID: providerID) != nil,
              let held = held(forKey: key),
              shadesRelief(of: held)
        else { return nil }
        return held
    }

    /// A tile a country holds: what it is drawn as, and from.
    private struct Held {
        let providerID: String
        let target: VectorTileAddress
        let found: OfflineCountryArchives.Found
    }

    private func held(forKey key: String) -> Held? {
        guard !archives.isEmpty,
              let named = TileCacheKey.named(key),
              let source = sources.source(for: named.providerID)
        else { return nil }
        let target = VectorTileAddress(z: named.z, x: named.x, y: named.y)
        return archives.tile(for: target, deepest: source.maximumZ, extrasFrom: source.extras?.minimumZ)
            .map { Held(providerID: named.providerID, target: target, found: $0) }
    }

    /// Whether `held` is a tile its provider shades the relief of.
    private func shadesRelief(of held: Held) -> Bool {
        TileProvider.relief(forProviderID: held.providerID) != nil && ReliefSquares.shades(held.target)
    }

    private func png(of held: Held, heights: ReliefHeights?) -> Data? {
        let found = held.found
        let origin = "country tile \(found.dataTile.z)/\(found.dataTile.x)/\(found.dataTile.y)"
        return VectorTileRasterizer.png(
            basemap: .init(data: found.basemap, origin: origin),
            extras: found.extras.map { .init(data: $0, origin: origin) },
            from: found.dataTile,
            drawing: held.target,
            language: language,
            providerID: held.providerID,
            heights: heights
        ).png
    }
}
