//
//  OfflineCountryStore.swift
//  OpenHikes
//
//  Where the downloaded countries are kept: their archives in one directory
//  under Application Support, out of the backup, beside the index that owns
//  them. ``sweep(keeping:pending:)`` deletes every archive the index does not
//  name and every half-download nothing is waiting for.
//
//  A download is staged first and moved into place only once its SHA-256
//  matches the manifest's, so an archive under the directory's own names is
//  always a whole one. An install that fails, or that the index cannot be
//  written for, puts its files back in staging for the next try.
//
//  **A list that is there and cannot be read is not an empty one.** Before the
//  device's first unlock, a launch the system makes can list and delete files
//  and read none; or the list may be a later build's, with a file of a role
//  this one does not know. So reading says which (``List``), and a launch that
//  cannot read sweeps nothing and writes over neither.
//

import Foundation

nonisolated struct OfflineCountryStore: Sendable {
    static let directoryName = "OfflineCountries"

    /// A downloaded area: the manifest's entry it came down from, so it is
    /// listed and drawn with no network, and which of the switches' parts it
    /// has.
    struct Record: Codable, Equatable, Sendable {
        var country: OfflineCountryManifest.Country
        var installedAt: Date
        var hasDetail = false
        var hasElevation = false

        var files: [OfflineCountryManifest.File] {
            country.files(with: OfflineCountryExtras(detail: hasDetail, elevation: hasElevation))
        }
        var byteCount: Int64 { files.reduce(0) { $0 + $1.byteCount } }
    }

    /// A download started and not finished, and which files it asked for.
    struct Pending: Codable, Equatable, Sendable {
        var country: OfflineCountryManifest.Country
        var roles: [OfflineCountryManifest.Role]

        var files: [OfflineCountryManifest.File] { country.files.filter { roles.contains($0.role) } }
    }

    enum List<Element: Sendable>: Sendable {
        /// What it names: nothing, where none was kept.
        case holding([Element])
        /// One is kept, and it cannot be read.
        case unreadable
    }

    let directory: URL

    var stagingDirectory: URL { directory.appending(path: "Staging", directoryHint: .isDirectory) }
    private var indexURL: URL { directory.appending(path: "index.json") }
    private var pendingURL: URL { directory.appending(path: "pending.json") }
    private var manifestURL: URL { directory.appending(path: "manifest.json") }

    static func applicationSupport() -> Self {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(directory: root.appending(path: directoryName, directoryHint: .isDirectory))
    }

    /// Kept out of the backup: the server will give a country again.
    func prepare() throws {
        for url in [directory, stagingDirectory] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try url.excludeFromBackup()
        }
    }

    // MARK: - What is kept

    /// The areas downloaded. One of whose files has gone is still listed, so
    /// the sweep keeps the rest, and the map's opening finds the gap.
    func index() -> List<Record> {
        list(Record.self, at: indexURL)
    }

    func write(installed records: [Record]) throws {
        try write(records, to: indexURL)
    }

    /// The downloads started and not finished.
    func downloadsUnderWay() -> List<Pending> {
        list(Pending.self, at: pendingURL)
    }

    /// The same, as far as can be read.
    func pending() -> [Pending] {
        guard case let .holding(downloads) = downloadsUnderWay() else { return [] }
        return downloads
    }

    func write(pending downloads: [Pending]) throws {
        try write(downloads, to: pendingURL)
    }

    /// The manifest last fetched, so the list is there with no signal.
    func cachedManifest() -> OfflineCountryManifest? {
        guard let data = try? Data(contentsOf: manifestURL) else { return nil }
        return try? OfflineCountryManifest.catalog(from: data)
    }

    func cache(_ manifest: OfflineCountryManifest) throws {
        try write(manifest, to: manifestURL)
    }

    func fileURL(for file: OfflineCountryManifest.File) -> URL {
        directory.appending(path: file.fileName)
    }

    func stagedURL(for file: OfflineCountryManifest.File) -> URL {
        stagingDirectory.appending(path: file.fileName)
    }

    /// Whether `file` has landed whole in staging, still to be checked.
    func isStaged(_ file: OfflineCountryManifest.File) -> Bool {
        FileManager.default.fileExists(atPath: stagedURL(for: file).path)
    }

    // MARK: - Changes

    /// Moves staged files into place, all or none. Call only once every one has
    /// been checked with ``isWhole(_:at:)``.
    func install(_ files: [OfflineCountryManifest.File]) throws {
        var moved: [OfflineCountryManifest.File] = []
        do {
            for file in files {
                let destination = fileURL(for: file)
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: stagedURL(for: file), to: destination)
                moved.append(file)
            }
        } catch {
            unstage(moved)
            throw error
        }
    }

    /// Moves installed files the index could not be written to name back to
    /// staging, except any a record in `keeping` still holds. One that cannot
    /// be moved back is deleted, because nothing names it.
    func unstage(_ files: [OfflineCountryManifest.File], keeping: [Record] = []) {
        let kept = Set(keeping.flatMap(\.files).map(\.fileName))
        for file in files where !kept.contains(file.fileName) {
            let installed = fileURL(for: file)
            let staged = stagedURL(for: file)
            do {
                if FileManager.default.fileExists(atPath: staged.path) {
                    try FileManager.default.removeItem(at: staged)
                }
                try FileManager.default.moveItem(at: installed, to: staged)
            } catch {
                try? FileManager.default.removeItem(at: installed)
            }
        }
    }

    /// Puts back in staging the files of `pending` that are in place with no
    /// record to name them: an install was interrupted before the index was
    /// written. They are checked and installed from there, not brought again.
    func restage(_ pending: [Pending], keeping records: [Record]) {
        unstage(
            pending.flatMap(\.files).filter { FileManager.default.fileExists(atPath: fileURL(for: $0).path) },
            keeping: records
        )
    }

    /// Deletes `files`, except any that a record in `keeping` still holds.
    func remove(_ files: [OfflineCountryManifest.File], keeping: [Record] = []) {
        let kept = Set(keeping.flatMap(\.files).map(\.fileName))
        for file in files where !kept.contains(file.fileName) {
            try? FileManager.default.removeItem(at: fileURL(for: file))
        }
    }

    /// Deletes every archive no record holds, and every staged file no pending
    /// download is for. A pending download's file is kept in place too: one that
    /// ends while this runs installs it after `records` were read.
    func sweep(keeping records: [Record], pending: [Pending]) {
        let kept = Set(records.flatMap(\.files).map(\.fileName))
        let staged = Set(pending.flatMap(\.files).map(\.fileName))
        for (folder, keep) in [(directory, kept.union(staged)), (stagingDirectory, staged)] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name.hasSuffix(OfflineCountryManifest.File.fileExtension) && !keep.contains(name) {
                try? FileManager.default.removeItem(at: folder.appending(path: name))
            }
        }
    }

    func availableBytes() -> Int64? {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// Whether the file at `url` is `file`, to the byte: its size, then its
    /// SHA-256. A gigabyte takes a few seconds.
    @concurrent
    static func isWhole(_ file: OfflineCountryManifest.File, at url: URL) async -> Bool {
        assertOffMainThread("Hashing a downloaded country must stay off the main thread")
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(size) == file.byteCount
        else { return false }
        return (try? OfflineCountryDigest.sha256(of: url)) == file.sha256
    }

    /// What the files at `urls` take on the disk now: nothing for one that is
    /// not there, and `nil` if one is there and its size cannot be read. Never
    /// the index's sum, which says what each file *should* be.
    @concurrent
    static func byteCount(ofFilesAt urls: [URL]) async -> Int64? {
        assertOffMainThread("Measuring the downloaded countries must stay off the main thread")
        var total: Int64 = 0
        for url in Set(urls) {
            do {
                total += Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                continue
            } catch {
                return nil
            }
        }
        return total
    }

    // MARK: - Files

    private func read<Value: Decodable>(_ type: Value.Type, from url: URL) -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// The list kept at `url`: empty where no file is there, and unreadable
    /// where one is and it cannot be read or is not such a list.
    private func list<Element: Decodable>(_ type: Element.Type, at url: URL) -> List<Element> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .holding([]) }
        return read([Element].self, from: url).map { .holding($0) } ?? .unreadable
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}

nonisolated extension OfflineCountryStore.Record {
    /// Reads an area as any build wrote it. A build before *Elevation Data*
    /// wrote nothing of the heights, and took them where the area's entry lists
    /// them, which none does: each left a file of a role it did not know off
    /// its list.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        country = try container.decode(OfflineCountryManifest.Country.self, forKey: .country)
        installedAt = try container.decode(Date.self, forKey: .installedAt)
        hasDetail = try container.decode(Bool.self, forKey: .hasDetail)
        hasElevation = try container.decodeIfPresent(Bool.self, forKey: .hasElevation)
            ?? country.files.contains(where: \.role.isElevation)
    }
}
