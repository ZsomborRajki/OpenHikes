//
//  OfflineCountryDirectory.swift
//  OpenHikes
//
//  What *Offline Maps* orders and finds its areas by: each area's name in the
//  app's language, the letter it is filed under, and how far the area is from
//  the hiker. Worked out once for a list, because the body runs again at every
//  keystroke, and off the main actor (``Measured``), because the outlines each
//  area is measured to are some 180,000 points. Only the letters are filed on
//  the main actor: their collation is UIKit's.
//
//  Whatever the order (``OfflineCountrySort``), the areas the hiker has asked
//  for come first: those not yet downloaded, then those downloaded, apart
//  because only the second draw with no signal. An area downloaded stays one
//  while an update or its zoom 15 comes down.
//
//  - **By name** the rest is a directory: every country under its letter, and a
//    country split by region as one line that holds its regions.
//  - **Nearest first** and **largest first** are flat: a region is a line of
//    its own, because under its country it could not stand where its distance
//    or its size puts it.
//

import Algorithms
import CoreLocation
import Foundation
#if canImport(UIKit)
import UIKit
#endif

nonisolated struct OfflineCountryDirectory: Sendable {
    typealias Country = OfflineCountryManifest.Country

    struct Entry: Sendable {
        let country: Country
        /// Its name, with its country's after a region's.
        let fullName: String
        /// How far it is from the hiker, where their position is known.
        let kilometers: Double?
    }

    private struct Line: Sendable {
        let letter: OfflineCountryLetter
        let listing: OfflineCountryListing
    }

    /// How far *Nearby* reaches.
    static let nearbyKilometers = 250.0

    let entries: [Entry]
    /// Whether the hiker's position is known, and with it each area's
    /// distance.
    let hasPosition: Bool
    private let lines: [Line]
    /// ``entries``' indices, nearest first.
    private let nearestFirst: [Int]

    var isEmpty: Bool { entries.isEmpty }

    /// - Parameters:
    ///   - listed: Every area to list, by name: ``OfflineCountries/listed``.
    ///   - near: Where the hiker is.
    init(listed: [Country], near: CLLocationCoordinate2D?, letter: (String) -> OfflineCountryLetter) {
        self.init(Measured(listed: listed, near: near), letter: letter)
    }

    /// What was `measured`, filed under the letters `letter` gives.
    init(_ measured: Measured, letter: (String) -> OfflineCountryLetter) {
        entries = measured.entries
        hasPosition = measured.hasPosition
        nearestFirst = measured.nearestFirst
        // In their names' order already, and each letter's group keeps it.
        let byLetter = measured.named
            .map { Line(letter: letter($0.name), listing: $0.listing) }
            .grouped(by: \.letter.order)
        lines = byLetter.keys.sorted().flatMap { byLetter[$0] ?? [] }
    }
}

nonisolated extension OfflineCountryDirectory {
    /// What a directory is made from.
    struct Source: Sendable {
        let offered: [Country]
        let installed: [String: OfflineCountryStore.Record]
        let latitude: Double?
        let longitude: Double?

        init(offered: [Country], installed: [String: OfflineCountryStore.Record], near: CLLocationCoordinate2D?) {
            self.offered = offered
            self.installed = installed
            latitude = near?.latitude
            longitude = near?.longitude
        }

        var near: CLLocationCoordinate2D? {
            guard let latitude, let longitude else { return nil }
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }

    /// A directory but for its letters: all it costs, and nothing of the main
    /// actor's.
    struct Measured: Sendable {
        let entries: [Entry]
        let hasPosition: Bool
        /// ``entries``' indices, nearest first.
        let nearestFirst: [Int]
        /// Every country, and every country split by region, by name.
        let named: [(name: String, listing: OfflineCountryListing)]

        init(from source: Source) {
            self.init(
                listed: OfflineCountries.listed(offered: source.offered, installed: source.installed),
                near: source.near
            )
        }

        init(listed: [Country], near: CLLocationCoordinate2D?) {
            let measured = listed.map { country in
                Entry(
                    country: country,
                    fullName: OfflineCountries.fullName(of: country),
                    kilometers: near.map { country.kilometers(from: $0) }
                )
            }
            entries = measured
            hasPosition = near != nil
            nearestFirst = measured.indices.sorted { first, second in
                let (one, other) = (measured[first].kilometers ?? .infinity, measured[second].kilometers ?? .infinity)
                return one == other ? first < second : one < other
            }
            named = Self.byName(listed)
        }

        private static func byName(_ listed: [Country]) -> [(name: String, listing: OfflineCountryListing)] {
            var lines: [(name: String, listing: OfflineCountryListing)] = []
            var regions: [String: [Country]] = [:]
            for country in listed {
                if let group = country.group {
                    regions[group, default: []].append(country)
                } else {
                    lines.append((OfflineCountries.name(of: country), .area(country)))
                }
            }
            lines += regions.map { (OfflineCountries.name(ofCountry: $0.key), .group(id: $0.key, regions: $0.value)) }
            return lines.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
}

/// The orders and the search, on the main actor, where the list reads them.
extension OfflineCountryDirectory {
    // MARK: - The orders

    /// The areas asked for, and the rest under the order's headings.
    private typealias Ordered = (held: [Country], parts: [OfflineCountrySections.Part])

    /// The list in `sort`'s order. By name where the order is nearest first and
    /// no position is known.
    ///
    /// - Parameters:
    ///   - holding: Where an area the hiker has asked for stands, and `nil`
    ///     for every other.
    ///   - byteCount: What an area takes or costs, for largest first.
    func sections(
        by sort: OfflineCountrySort,
        holding: (Country) -> OfflineCountrySections.Holding?,
        byteCount: (Country) -> Int64
    ) -> OfflineCountrySections {
        let isHeld = { holding($0) != nil }
        let ordered: Ordered = switch sort {
        case .nearest where hasPosition: nearest(isHeld: isHeld)
        case .name, .nearest: named(isHeld: isHeld)
        case .largest: largest(isHeld: isHeld, byteCount: byteCount)
        }
        // `partitioned(by:)` answers (does not satisfy, satisfies), and each
        // half keeps the order's order.
        let (downloaded, unfinished) = ordered.held.partitioned { holding($0) == .unfinished }
        return OfflineCountrySections(unfinished: unfinished, downloaded: downloaded, parts: ordered.parts)
    }

    private func largest(isHeld: (Country) -> Bool, byteCount: (Country) -> Int64) -> Ordered {
        // The name's order is kept among equals.
        let sized: [(bytes: Int64, index: Int)] = entries.indices.map { (byteCount(entries[$0].country), $0) }
        let largestFirst = sized
            .sorted { first, second in
                first.bytes == second.bytes ? first.index < second.index : first.bytes > second.bytes
            }
            .map { entries[$0.index].country }
        let (rest, held) = largestFirst.partitioned(by: isHeld)
        return (held, Self.parts([(.all, rest)]))
    }

    private func named(isHeld: (Country) -> Bool) -> Ordered {
        let listed = lines.filter { line in
            // A country asked for is listed above. A split country is never
            // one, and keeps every region under it.
            guard case let .area(country) = line.listing else { return true }
            return !isHeld(country)
        }
        let parts = listed.chunked(on: \.letter.title).map { title, run in
            OfflineCountrySections.Part(heading: .letter(title), lines: run.map(\.listing))
        }
        return (entries.map(\.country).filter(isHeld), parts)
    }

    private func nearest(isHeld: (Country) -> Bool) -> Ordered {
        var held: [Country] = []
        var nearby: [Country] = []
        var rest: [Country] = []
        for entry in nearestFirst.map({ entries[$0] }) {
            if isHeld(entry.country) {
                held.append(entry.country)
            } else if let kilometers = entry.kilometers, kilometers <= Self.nearbyKilometers {
                nearby.append(entry.country)
            } else {
                rest.append(entry.country)
            }
        }
        return (held, Self.parts([(.nearby, nearby), (.all, rest)]))
    }

    /// Flat parts, without the empty ones.
    private static func parts(
        _ headed: [(heading: OfflineCountrySections.Part.Heading, areas: [Country])]
    ) -> [OfflineCountrySections.Part] {
        headed.filter { !$0.areas.isEmpty }
            .map { OfflineCountrySections.Part(heading: $0.heading, lines: $0.areas.map { .area($0) }) }
    }

    // MARK: - A search

    /// The areas whose names answer `query`, best first. A region answers to
    /// its country's name too.
    func areas(matching query: String) -> [Country] {
        HikeNameMatch.rankedIndices(of: entries.map(\.fullName), matching: query).map { entries[$0].country }
    }
}

/// The letter a name is filed under, and where it stands among the others.
nonisolated struct OfflineCountryLetter: Sendable {
    let order: Int
    /// What the section it heads, and the list's index, call it.
    let title: String

    /// The letters of the app's language, as the system files a name under
    /// them: `É` under `E` in French, `Ł` after `L` in Polish, and a name that
    /// starts with no letter under `#`, last.
    @MainActor
    static func ofTheAppLanguage() -> (String) -> Self {
        #if canImport(UIKit)
        let collation = UILocalizedIndexedCollation.current()
        let titles = collation.sectionTitles
        return { name in
            let section = collation.section(for: name, collationStringSelector: #selector(NSObject.description))
            return Self(order: section, title: titles.indices.contains(section) ? titles[section] : "#")
        }
        #else
        return { name in
            let initial = name.prefix(1).uppercased()
            return Self(order: Int(initial.unicodeScalars.first?.value ?? 0), title: initial)
        }
        #endif
    }
}

/// What *Offline Maps* lists, in the order it lists it.
struct OfflineCountrySections: Equatable {
    /// Where an area the hiker has asked for stands.
    enum Holding {
        /// It is on the device, even while an update or its zoom 15 is coming
        /// down.
        case downloaded
        /// Its download is waiting for Wi-Fi, coming down, being checked or
        /// stopped short.
        case unfinished
    }

    struct Part: Equatable, Identifiable {
        enum Heading: Hashable {
            /// Every area not listed above it.
            case all
            /// The countries filed under a letter.
            case letter(String)
            /// The areas within reach of the hiker.
            case nearby
        }

        var heading: Heading
        var lines: [OfflineCountryListing]

        var id: Heading { heading }
    }

    /// What *Not Yet Downloaded* lists.
    var unfinished: [OfflineCountryManifest.Country] = []
    /// What *Downloaded* lists.
    var downloaded: [OfflineCountryManifest.Country] = []
    /// Everything else, under the order's headings.
    var parts: [Part]

    /// Where the list goes to show `id`: its row at the head of the list if it
    /// has one there, else its line further down, opening the country a region
    /// is under. `nil` where the list has no line for it.
    func scrollTarget(for id: String) -> (rowID: String, opening: String?)? {
        let isID = { (country: OfflineCountryManifest.Country) in country.id == id }
        if unfinished.contains(where: isID) || downloaded.contains(where: isID) { return (id, nil) }
        for line in parts.lazy.flatMap(\.lines) {
            switch line {
            case let .area(country) where isID(country):
                return (id, nil)
            case let .group(group, regions) where regions.contains(where: isID):
                return (Self.groupRowID(id), group)
            case .area, .group:
                continue
            }
        }
        return nil
    }

    /// A region's row under its country, apart from the same region's row at
    /// the head of the list.
    static func groupRowID(_ id: String) -> String { "group-\(id)" }

    enum Reveal: Equatable {
        /// Open the country the area is under, and scroll once its regions have
        /// joined the list: before then there is no row to go to.
        case open(String)
        /// Go to the row.
        case scroll(to: String)
        /// Wait: the list has no line for the area. The map draws the server's
        /// list as it is now, and the list the directory last prepared, so a
        /// scroll would find no row and be spent.
        case wait
    }

    /// What the list does next to show `id`, with the split countries in
    /// `expanded` already open.
    func reveal(_ id: String, expanded: Set<String>) -> Reveal {
        guard let target = scrollTarget(for: id) else { return .wait }
        if let group = target.opening, !expanded.contains(group) { return .open(group) }
        return .scroll(to: target.rowID)
    }
}

/// A line of the list: an area, or a country split by region.
nonisolated enum OfflineCountryListing: Equatable, Identifiable, Sendable {
    case area(OfflineCountryManifest.Country)
    case group(id: String, regions: [OfflineCountryManifest.Country])

    var id: String {
        switch self {
        case let .area(country): country.id
        case let .group(id, _): id
        }
    }
}

/// Prepares the directory off the main actor, and keeps it across the list's
/// body passes. The one last prepared stays on screen until the next is ready,
/// and one is put on screen only while the model's list is still the one it was
/// measured from.
///
/// Keyed on ``OfflineCountries/catalogRevision`` and never on the areas
/// themselves, whose outlines the body would then compare after every refresh.
/// The directory is still made from the areas, not their ids and builds: the
/// server can correct a region's name at the same build, and the revision moves
/// for it.
@Observable
final class OfflineCountryDirectoryCache {
    typealias Source = OfflineCountryDirectory.Source
    typealias Measure = @Sendable (Source) async -> OfflineCountryDirectory.Measured

    /// What a directory is asked for by.
    struct Key: Hashable {
        let catalog: Int
        let latitude: Double?
        let longitude: Double?

        init(catalog: Int, near: CLLocationCoordinate2D?) {
            self.catalog = catalog
            latitude = near?.latitude
            longitude = near?.longitude
        }
    }

    private(set) var directory: OfflineCountryDirectory?
    /// The key ``directory`` was prepared for.
    private(set) var shown: Key?
    /// Directories put on screen, for a suite to hold the keeping to.
    @ObservationIgnored private(set) var builds = 0

    /// The key last asked for. A turn of the phone has two hosts of the list
    /// ask for their own, and only the later one's is drawn.
    @ObservationIgnored private var asked: Key?
    @ObservationIgnored private let measure: Measure

    /// - Parameter measure: A suite's own, to hold a measuring back.
    init(measure: @escaping Measure = { OfflineCountryDirectory.Measured(from: $0) }) {
        self.measure = measure
    }

    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// Prepares the directory of `key` from `source`, and puts it on screen
    /// unless the task was cancelled, a later key was asked for, or `isCurrent`
    /// says the model's list has moved on since.
    func prepare(_ key: Key, from source: Source, isCurrent: () -> Bool) async {
        asked = key
        guard key != shown else { return }
        let measured = await Self.measuring(source, with: measure)
        guard !Task.isCancelled, key == asked, isCurrent() else { return }
        directory = OfflineCountryDirectory(measured, letter: OfflineCountryLetter.ofTheAppLanguage())
        shown = key
        builds += 1
    }

    @concurrent
    private static func measuring(_ source: Source, with measure: Measure) async -> OfflineCountryDirectory.Measured {
        await measure(source)
    }
}
