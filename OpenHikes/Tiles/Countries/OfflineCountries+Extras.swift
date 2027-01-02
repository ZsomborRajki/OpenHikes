//
//  OfflineCountries+Extras.swift
//  OpenHikes
//
//  What *Extra Detail* and *Elevation Data* mean for an area already down: an
//  offer on its row, and nothing until the hiker takes it.
//
//  The two switches say what a download takes as it starts. By the owner's
//  decision, flipping one changes nothing on the device, because either way it
//  is gigabytes. An area that holds less than the switches ask for offers the
//  rest, at its size (``OfflineCountries/addition(to:)``), and one that holds
//  what they no longer ask for offers to delete it
//  (``OfflineCountries/removal(from:)``). A tap on the offer is the whole of
//  the asking, with no alert between, and nothing else may bring a switch's
//  files to an area or take them from it.
//
//  One offer each way, for everything the switches differ by.
//

import Foundation

/// What a downloaded area's row offers to add to it, or to delete from it.
nonisolated struct OfflineCountryOffer: Equatable, Sendable {
    /// The parts it adds or deletes.
    let extras: OfflineCountryExtras
    /// The files it brings down or deletes.
    let files: [OfflineCountryManifest.File]

    /// What it takes to bring, or what deleting it frees.
    var byteCount: Int64 { files.reduce(0) { $0 + $1.byteCount } }
}

nonisolated extension OfflineCountryManifest.Role {
    /// Whether a switch decides if an area has a file of this role. Every
    /// download takes a file of any other.
    var isOptional: Bool { isDetail || isElevation }
}

extension OfflineCountries {
    /// The parts of an area the switches ask for.
    var wantedExtras: OfflineCountryExtras {
        OfflineCountryExtras(detail: includesDetail, elevation: includesElevation)
    }

    /// The area `record` is of, as the list offers it now, where that is the
    /// same build. What it names may have grown since the area came down.
    func offeredBuild(of record: Record) -> Country? {
        offered.first { $0.id == record.country.id && $0.build == record.country.build }
    }

    /// The files `listed` names that every download takes and `record`, an area
    /// down as the same build, does not hold.
    nonisolated static func gained(by listed: Country, since record: Record) -> [OfflineCountryManifest.File] {
        let held = Set(record.files.map(\.fileName))
        return listed.files.filter { !$0.role.isOptional && !held.contains($0.fileName) }
    }

    /// What the switches ask for that the area `id` lacks, for ``extend(_:)``
    /// to bring.
    ///
    /// `nil` where it lacks none of it, and where it cannot be brought on its
    /// own: while the area has a download or may yet have one
    /// (``isSettled(_:)``), while a file of it will not open, which is mended
    /// first, and where the list does not offer the build that is down. A newer
    /// build is an update, and the server deletes the one it moved past.
    func addition(to id: String) -> OfflineCountryOffer? {
        guard let record = installed[id], isSettled(id), !needsRepair(id),
              let listed = offeredBuild(of: record)
        else { return nil }
        let held = Set(record.files.map(\.fileName))
        let asked = listed.files(with: wantedExtras).filter { $0.role.isOptional && !held.contains($0.fileName) }
        guard !asked.isEmpty else { return nil }
        // With what the build gained that every download takes: see
        // ``begin(_:bringing:isAsked:)``.
        let files = Self.gained(by: listed, since: record) + asked
        return OfflineCountryOffer(extras: Self.extras(of: asked), files: files)
    }

    /// What the area `id` holds that the switches no longer ask for, for
    /// ``trim(_:)`` to delete. `nil` where it holds none, and while the area
    /// has a download or may yet have one. Offered whatever the list says,
    /// since deleting needs no server.
    func removal(from id: String) -> OfflineCountryOffer? {
        guard let record = installed[id], isSettled(id) else { return nil }
        let unasked = record.files.filter { !wantedExtras.includes($0.role) }
        guard !unasked.isEmpty else { return nil }
        return OfflineCountryOffer(extras: Self.extras(of: unasked), files: unasked)
    }

    /// Brings the area `id` what ``addition(to:)`` offers: the hiker's tap.
    func extend(_ id: String) {
        guard let record = installed[id], let listed = offeredBuild(of: record), let offer = addition(to: id)
        else { return }
        begin(listed, bringing: offer.files)
    }

    /// Deletes from the area `id` what ``removal(from:)`` offers: the hiker's
    /// tap.
    func trim(_ id: String) {
        guard let record = installed[id], let offer = removal(from: id) else { return }
        strip(offer.files, from: record)
    }

    /// Whether the area `id` has no download, and the launch is not still to
    /// pick one up for it (``recovering``).
    private func isSettled(_ id: String) -> Bool {
        downloads[id] == nil && !recovering.contains(id)
    }

    nonisolated private static func extras(of files: [OfflineCountryManifest.File]) -> OfflineCountryExtras {
        files.reduce(into: []) { $0.formUnion(.part(of: $1.role)) }
    }
}
