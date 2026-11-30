//
//  AutoPauseEvidenceFileTests.swift
//  OpenHikesTests
//

#if DEBUG
import Foundation
@testable import OpenHikes
import OpenHikesShared
import Testing

@Suite("Auto-pause evidence file")
struct AutoPauseEvidenceFileTests {
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("auto-pause-evidence-\(UUID().uuidString)", isDirectory: true)

    private var directory: URL {
        root.appendingPathComponent("AutoPauseEvidence", isDirectory: true)
    }

    private func names() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    }

    private func records(in file: URL) throws -> [AutoPauseEvidence.Record] {
        let text = try String(contentsOf: file, encoding: .utf8)
        return text.split(separator: "\n").compactMap { AutoPauseEvidence.record(from: String($0)) }
    }

    private func fix(at seconds: Int, kept: Bool) -> AutoPauseEvidence.Record {
        .fix(
            AutoPauseWatch.Fix(
                latitude: 47.5 + Double(seconds % 1000) / 100_000,
                longitude: 19.04,
                timestamp: Date(timeIntervalSince1970: TimeInterval(seconds)),
                horizontalAccuracy: 8,
                elevation: seconds.isMultiple(of: 2) ? 120 : nil,
                speed: 1.2,
                motion: .onFoot
            ),
            kept: kept
        )
    }

    @Test("a launch keeps only the newest earlier files, and leaves other files alone")
    func prunesAllButTheNewest() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Nine digits and ten, so an order by text would keep the wrong ones.
        let times = [
            999_999_999, 1_700_000_000, 1_700_000_100, 1_700_000_200,
            1_700_000_300, 1_700_000_400, 1_700_000_500,
        ]
        for time in times {
            try Data("old\n".utf8).write(to: directory.appendingPathComponent("evidence-\(time).csv"))
        }
        try Data().write(to: directory.appendingPathComponent("notes.txt"))

        let file = try #require(
            AutoPauseEvidenceFile(applicationSupport: root, now: Date(timeIntervalSince1970: 1_800_000_000))
        )
        await file.flush()

        let kept = times.suffix(AutoPauseEvidenceFile.keptEarlierFiles).map { "evidence-\($0).csv" }
        #expect(try names() == Set(kept + ["notes.txt"]))
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }

    @Test("a directory named like an evidence file is neither kept in a file's place nor deleted")
    func pruneSkipsDirectories() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let times = [1_700_000_000, 1_700_000_100, 1_700_000_200, 1_700_000_300, 1_700_000_400]
        for time in times {
            try Data("old\n".utf8).write(to: directory.appendingPathComponent("evidence-\(time).csv"))
        }
        // One newer than every file, one older, each holding a file of its own.
        let folders = ["evidence-1750000000.csv", "evidence-100.csv"]
        for folder in folders {
            let url = directory.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data().write(to: url.appendingPathComponent("inside.txt"))
        }

        let file = try #require(
            AutoPauseEvidenceFile(applicationSupport: root, now: Date(timeIntervalSince1970: 1_800_000_000))
        )
        await file.flush()

        let kept = times.suffix(AutoPauseEvidenceFile.keptEarlierFiles).map { "evidence-\($0).csv" }
        #expect(try names() == Set(kept + folders))
        for folder in folders {
            #expect(FileManager.default.fileExists(
                atPath: directory.appendingPathComponent(folder).appendingPathComponent("inside.txt").path
            ))
        }
    }

    @Test("records are read back in the order they were handed over")
    func appendsInOrder() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try #require(
            AutoPauseEvidenceFile(applicationSupport: root, now: Date(timeIntervalSince1970: 1_800_000_000))
        )
        var handed: [AutoPauseEvidence.Record] = []
        for second in 0..<40 {
            let time = 1_800_000_000 + second
            handed.append(fix(at: time, kept: second.isMultiple(of: 3)))
            if second.isMultiple(of: 7) {
                handed.append(.motion(.stationary, at: Date(timeIntervalSince1970: TimeInterval(time))))
            }
        }
        for record in handed {
            file.append(record)
        }
        await file.flush()

        #expect(file.url.deletingLastPathComponent().lastPathComponent == "AutoPauseEvidence")
        #expect(try records(in: file.url) == handed)
    }

    @Test("a second launch in the same second appends rather than overwrites")
    func reopenAppends() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try #require(AutoPauseEvidenceFile(applicationSupport: root, now: now))
        first.append(fix(at: 1_800_000_000, kept: true))
        await first.flush()
        let second = try #require(AutoPauseEvidenceFile(applicationSupport: root, now: now))
        second.append(fix(at: 1_800_000_001, kept: false))
        await second.flush()

        #expect(try records(in: second.url) == [
            fix(at: 1_800_000_000, kept: true),
            fix(at: 1_800_000_001, kept: false),
        ])
    }
}
#endif
