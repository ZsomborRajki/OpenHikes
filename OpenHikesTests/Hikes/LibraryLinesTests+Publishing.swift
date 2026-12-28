//
//  LibraryLinesTests+Publishing.swift
//  OpenHikesTests
//
//  Read what the previous batch published before the next one starts.
//  Counting notifications instead would depend on task scheduling.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension LibraryLinesTests {
    private final class Progress {
        let library: LibraryLines
        let interval: Duration
        var visible: [Int] = []
        var instant = ContinuousClock.now

        init(library: LibraryLines, interval: Duration) {
            self.library = library
            self.interval = interval
        }

        @concurrent
        func read(_ ids: [UUID], in container: ModelContainer) async -> [UUID: LibraryLines.LineRead] {
            await snapshot()
            return await LibraryLines.readLines(ids, in: container)
        }

        private func snapshot() {
            visible.append(library.lines.count)
            instant += interval
        }
    }

    @Test("the first and last groups reach the map at once and only fast reads combine", arguments: [false, true])
    func publishingWhileReading(slow: Bool) async throws {
        let stage = try LibraryLinesStage()
        let main = stage.container.mainContext
        let batch = LibraryLines.batchSize
        let count = batch * 6 + 1
        for index in 0..<count {
            _ = Fixture.hike(in: main) { hike in
                hike.date = Date(timeIntervalSinceReferenceDate: Double(index))
            }
        }
        try main.save()
        let progress = Progress(library: stage.library, interval: slow ? .milliseconds(50) : .zero)
        let task = Task {
            await stage.library.follow(
                in: stage.container,
                reading: progress.read,
                now: { progress.instant }
            )
        }
        defer { task.cancel() }

        await settleDelegateHop(until: "the last line reaches the map") {
            stage.library.lines.count == count
        }
        let shown = slow ? Array(0...6) : [0, 1, 1, 1, 1, 5, 5]
        #expect(progress.visible == shown.map { $0 * batch })
    }
}
