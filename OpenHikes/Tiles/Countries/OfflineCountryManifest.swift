//
//  OfflineCountryManifest.swift
//  OpenHikes
//
//  What the tile server offers to download, at `countries/manifest.json` beside
//  the files: one entry an area, with the outline its files were cut along.
//  `Scripts/offline-countries.sh` writes it, and ``Role`` says what each file
//  is.
//
//  Every installed build reads this list, so it is read to leave the server
//  room to move (``catalog(from:)``). A file of a role a build does not know is
//  left out, and so is an area it would draw wrong, by its schema or the
//  generation of its extras. An area may be listed more than once, an older
//  build of it for older apps, and each app takes the newest it draws.
//
//  The device's index and the tool read strictly: a file left out of what owns
//  it would be swept, and one left out of a list the tool writes back would be
//  gone from it.
//
//  Compiled by `Scripts/offline-countries.sh` too: Foundation only,
//  `nonisolated` on every declaration.
//

import Foundation

nonisolated struct OfflineCountryManifest: Codable, Equatable, Sendable {
    /// The manifest format this reader takes. No other is read at all.
    static let currentVersion = 1
    /// The generation of the Protomaps basemap's layers that
    /// ``VectorTileRasterizer`` draws.
    static let readableSchema = 4
    /// The newest layout of the extras' layers that ``VectorTileRasterizer``
    /// draws, as `VectorTileArchiveManifest` counts them. It draws every
    /// earlier one too.
    static let readableExtrasGeneration = 2

    var version: Int
    var countries: [Country]

    /// The areas this app can draw and keep (``Country/isReadable``). Of an
    /// area listed more than once, the newest build, where the first of them
    /// stands.
    var readableCountries: [Country] {
        guard version == Self.currentVersion else { return [] }
        var readable: [Country] = []
        var places: [String: Int] = [:]
        for country in countries where country.isReadable {
            if let place = places[country.id] {
                if country.build > readable[place].build { readable[place] = country }
            } else {
                places[country.id] = readable.count
                readable.append(country)
            }
        }
        return readable
    }

    struct Country: Codable, Equatable, Hashable, Sendable, Identifiable {
        /// ISO 3166-1 alpha-2 for a country (`SI`), ISO 3166-2 for a region
        /// (`US-CO`), upper case.
        var id: String
        /// The country a region is part of, by its ISO 3166-1 code; `nil` for a
        /// country downloaded whole.
        var group: String?
        /// A region's name by language code, `en` among them. A country's is
        /// empty: the device names it from its code.
        var names: [String: String]
        /// The planet build the files were cut from, as `yyyymmdd`. A newer one
        /// is an update.
        var build: String
        var schema: Int
        /// `nil` for an area listed before the list said, which every build
        /// draws.
        var extrasGeneration: Int?
        var bounds: Bounds
        /// The outline the files were cut along: each polygon's outer ring, as
        /// longitude and latitude pairs.
        var outline: [[[Double]]]
        var files: [File]

        /// The files a download takes with `extras`.
        func files(with extras: OfflineCountryExtras) -> [File] {
            files.filter { extras.includes($0.role) }
        }

        func byteCount(with extras: OfflineCountryExtras) -> Int64 {
            files(with: extras).reduce(0) { $0 + $1.byteCount }
        }
    }

    struct File: Codable, Equatable, Hashable, Sendable {
        var role: Role
        /// Where it is, from the server's root.
        var path: String
        var byteCount: Int64
        /// In lower-case hex. A download that does not match is thrown away.
        var sha256: String
        var minimumZoom: Int
        var maximumZoom: Int

        enum CodingKeys: String, CodingKey {
            case byteCount = "bytes"
            case maximumZoom = "maximumZoom"
            case minimumZoom = "minimumZoom"
            case path = "path"
            case role = "role"
            case sha256 = "sha256"
        }
    }

    enum Role: String, Codable, Sendable, CaseIterable {
        /// The Protomaps basemap's tiles, to zoom 14.
        case basemap = "basemap"
        /// The extras drawn into them (``VectorTileSource/Extras``).
        case extras = "extras"
        /// The basemap's zoom 15, which *Extra Detail* adds.
        case detail = "detail"
        case detailExtras = "detail-extras"
        /// The four below are squares of the tile server's archives, of the
        /// area and a margin round it. Every square a file covers is a tile of
        /// it, one with nothing in it included, so a square that is no tile of
        /// it is one it says nothing about
        /// (``OfflineCountryArchives/squares(named:of:)``). Each was added to
        /// builds already listed.
        ///
        /// The day hikes' squares (``TrailCellGrid``), which every download
        /// takes.
        case trails = "trails"
        /// The heights' squares (``ElevationSquareGrid``), which *Elevation
        /// Data* adds.
        case elevation = "elevation"
        /// The trail graph's regions (``RoutingGraphArchive``), which every
        /// download takes.
        case routing = "routing"
        /// The places' squares (``PlaceSquareGrid``), which every download
        /// takes.
        case places = "places"

        var isDetail: Bool { self == .detail || self == .detailExtras }
        var isElevation: Bool { self == .elevation }
    }

    struct Bounds: Codable, Equatable, Hashable, Sendable {
        var west: Double
        var south: Double
        var east: Double
        var north: Double

        /// Plain comparisons, never a range: a closed range whose lower bound
        /// is above its upper one, or is NaN, traps, and bounds kept in the
        /// device's index were never checked by ``isOrdered``.
        func contains(longitude: Double, latitude: Double) -> Bool {
            west <= longitude && longitude <= east && south <= latitude && latitude <= north
        }

        /// Whether every edge is a finite number and lies on its own side of
        /// the opposite one. The list arrives off the network, and an area this
        /// app cannot place is left off.
        var isOrdered: Bool {
            [west, south, east, north].allSatisfy(\.isFinite) && west <= east && south <= north
        }
    }
}

/// The parts of an area a switch decides: *Extra Detail*'s zoom 15, and
/// *Elevation Data*'s heights.
nonisolated struct OfflineCountryExtras: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let detail = Self(rawValue: 1 << 0)
    static let elevation = Self(rawValue: 1 << 1)

    /// The part a file of `role` belongs to: none, for a file every download
    /// takes.
    static func part(of role: OfflineCountryManifest.Role) -> Self {
        if role.isDetail { return .detail }
        return role.isElevation ? .elevation : []
    }

    /// Whether an area with these parts has a file of `role`.
    func includes(_ role: OfflineCountryManifest.Role) -> Bool {
        isSuperset(of: .part(of: role))
    }
}

nonisolated extension OfflineCountryExtras {
    init(detail: Bool, elevation: Bool) {
        self = []
        if detail { insert(.detail) }
        if elevation { insert(.elevation) }
    }
}

nonisolated extension OfflineCountryManifest.File {
    static let fileExtension = ".pmtiles"

    /// The name of a file on the server and on the device alike: a download
    /// from an earlier launch is staged under it and looked for under the
    /// manifest's.
    static func name(area: String, build: String, role: OfflineCountryManifest.Role) -> String {
        let infix = role == .basemap ? "" : role.rawValue + "-"
        return "\(area)-\(infix)\(build)" + fileExtension
    }

    var fileName: String { path.split(separator: "/").last.map(String.init) ?? "" }

    /// Whether the file is named for its role in `area` and `build`, so that no
    /// name off the network can reach outside the directory it is kept in. The
    /// build's digits are checked here, and the area's code by
    /// ``OfflineCountryManifest/Country/hasAreaCode``.
    func hasSafeName(area: String, build: String) -> Bool {
        build.count == 8 && build.allSatisfy { $0.isASCII && $0.isNumber }
            && fileName == Self.name(area: area, build: build, role: role)
    }
}

nonisolated extension OfflineCountryManifest {
    /// Two capitals, as an ISO 3166-1 alpha-2 code is, then for a region a
    /// hyphen and one to three capitals or digits, as ISO 3166-2's are.
    static func isAreaCode(_ code: String) -> Bool {
        let parts = code.split(separator: "-", omittingEmptySubsequences: false)
        guard let country = parts.first, country.count == 2, country.allSatisfy(isCapital),
              parts.count <= 2
        else { return false }
        guard parts.count == 2 else { return true }
        let region = parts[1]
        return (1...3).contains(region.count) && region.allSatisfy { isCapital($0) || ($0.isASCII && $0.isNumber) }
    }

    private static func isCapital(_ character: Character) -> Bool {
        character.isASCII && character.isUppercase
    }
}

nonisolated extension OfflineCountryManifest {
    // swiftlint:disable force_unwrapping
    /// Set on a decoder's `userInfo` to leave out every file of a role this
    /// build does not know.
    static let readsCatalog = CodingUserInfoKey(rawValue: "OfflineCountryManifest.readsCatalog")!
    // swiftlint:enable force_unwrapping

    /// The server's list as a build chooses a download from it. A list read any
    /// other way refuses a file of a later role, because it is a list of what
    /// is kept.
    static func catalog(from data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.userInfo[readsCatalog] = true
        return try decoder.decode(Self.self, from: data)
    }
}

nonisolated extension OfflineCountryManifest.Country {
    /// Written out for the files: as the compiler would write it, one of a role
    /// this build does not know refuses the whole list.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        group = try container.decodeIfPresent(String.self, forKey: .group)
        names = try container.decode([String: String].self, forKey: .names)
        build = try container.decode(String.self, forKey: .build)
        schema = try container.decode(Int.self, forKey: .schema)
        extrasGeneration = try container.decodeIfPresent(Int.self, forKey: .extrasGeneration)
        bounds = try container.decode(OfflineCountryManifest.Bounds.self, forKey: .bounds)
        outline = try container.decode([[[Double]]].self, forKey: .outline)
        files = try container.decode([ListedFile].self, forKey: .files).compactMap(\.file)
    }

    /// A file as the list gives it, or, in a catalog, nothing for one of a role
    /// this build does not know.
    private struct ListedFile: Decodable {
        let file: OfflineCountryManifest.File?

        init(from decoder: any Decoder) throws {
            let role = try decoder.container(keyedBy: RoleKey.self).decode(String.self, forKey: .role)
            let isCatalog = decoder.userInfo[OfflineCountryManifest.readsCatalog] as? Bool == true
            file = isCatalog && OfflineCountryManifest.Role(rawValue: role) == nil
                ? nil
                : try OfflineCountryManifest.File(from: decoder)
        }

        private enum RoleKey: String, CodingKey {
            case role = "role"
        }
    }

    /// Whether this app can draw the area and keep its files.
    var isReadable: Bool {
        schema == OfflineCountryManifest.readableSchema
            && (1...OfflineCountryManifest.readableExtrasGeneration).contains(extrasGeneration ?? 1)
            && hasAreaCode
            && bounds.isOrdered
            && files.contains { $0.role == .basemap }
            && files.allSatisfy { $0.hasSafeName(area: id, build: build) }
    }

    /// Whether the id is a country's code with no group, or a region's under
    /// the group its code starts with.
    var hasAreaCode: Bool {
        guard OfflineCountryManifest.isAreaCode(id) else { return false }
        guard let group else { return !id.contains("-") }
        return id.hasPrefix(group + "-") && OfflineCountryManifest.isAreaCode(group) && !group.contains("-")
    }

    /// Whether the point is inside the outline: an even-odd test against each
    /// polygon's ring, after the cheap test against the bounds.
    func contains(longitude: Double, latitude: Double) -> Bool {
        guard bounds.contains(longitude: longitude, latitude: latitude) else { return false }
        return outline.contains { ring in Self.ring(ring, contains: (longitude, latitude)) }
    }

    private static func ring(_ ring: [[Double]], contains point: (x: Double, y: Double)) -> Bool {
        var inside = false
        var previous = ring.last
        for vertex in ring {
            guard vertex.count >= 2, let last = previous, last.count >= 2 else {
                previous = vertex
                continue
            }
            let (x1, y1, x2, y2) = (last[0], last[1], vertex[0], vertex[1])
            if (y1 > point.y) != (y2 > point.y), point.x < (x2 - x1) * (point.y - y1) / (y2 - y1) + x1 {
                inside.toggle()
            }
            previous = vertex
        }
        return inside
    }
}
