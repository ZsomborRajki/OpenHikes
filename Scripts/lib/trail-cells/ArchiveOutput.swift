//
//  ArchiveOutput.swift
//  trail-cells
//
//  What `pack`, `build-elevation` and `build-routing` all do with an archive
//  once they know what goes in it: name it, stage it beside its output, and
//  put it there in place of an earlier one.
//

import Foundation

/// An archive on its way into its output directory. It is written in a
/// directory of its own beside the output, where `pack` and `build-elevation`
/// read it back too, so one that fails leaves an earlier archive as it was.
struct ArchiveOutput {
    /// Where the archive is written before ``replace(with:)``.
    let staged: URL
    private let directory: URL
    private let staging: URL

    /// - Parameters:
    ///   - directory: The output, which ``isReplaceable(_:)`` has allowed.
    ///   - name: The archive's name, without `.pmtiles`.
    init(replacing directory: URL, name: String) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Made here and so never one that was there before: a name taken from
        // the output alone could be the very build being packed, which
        // clearing it would delete.
        staging = directory.appendingPathExtension("staging-\(UUID().uuidString)")
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        staged = staging.appendingPathComponent("\(name).pmtiles")
        self.directory = directory
    }

    /// Whether an archive may go in `directory`: none there yet, an empty
    /// one, or an earlier archive's, which its record marks.
    static func isReplaceable(_ directory: URL) throws -> Bool {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return true }
        let entries = try manager.contentsOfDirectory(atPath: directory.path).filter { !$0.hasPrefix(".") }
        return entries.isEmpty || entries.contains(SquarePack.recordFileName)
    }

    /// Moves the staged archive into the output with `record` beside it, in
    /// place of what an earlier one left. Returns where the archive now is.
    ///
    /// The order is what an interrupted run depends on. The record is what
    /// `upload-archive` goes by, so the earlier one is deleted before its
    /// archive is, and the new one comes last, after the archive it names:
    /// stopped anywhere between, the output holds no record at all, and never
    /// one without its archive.
    func replace(with record: SquarePack.Record) throws -> URL {
        let manager = FileManager.default
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let stagedRecord = staging.appendingPathComponent(SquarePack.recordFileName)
        try encoder.encode(record).write(to: stagedRecord, options: .atomic)

        let outputRecord = directory.appendingPathComponent(SquarePack.recordFileName)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        if manager.fileExists(atPath: outputRecord.path) { try manager.removeItem(at: outputRecord) }
        for file in try manager.contentsOfDirectory(atPath: directory.path) where file.hasSuffix(".pmtiles") {
            try manager.removeItem(at: directory.appendingPathComponent(file))
        }
        let archive = directory.appendingPathComponent(staged.lastPathComponent)
        try manager.moveItem(at: staged, to: archive)
        try manager.moveItem(at: stagedRecord, to: outputRecord)
        return archive
    }

    /// Deletes the staging directory, whatever is left in it.
    func discardStaging() {
        try? FileManager.default.removeItem(at: staging)
    }
}

extension SquareArchive {
    /// `trails-20261122-00`: the set's list name, then the day and the hour
    /// of `date`, in UTC. The hour, so a second build on one day goes up under
    /// a name of its own.
    func archiveName(forHourOf date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HH"
        return "\(listName)-\(formatter.string(from: date))"
    }
}
