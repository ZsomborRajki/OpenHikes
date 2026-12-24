//
//  HikeImportBatchTests.swift
//  OpenHikesTests
//
//  Which hike the map is left on when several files are imported at once.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing

@Suite("Hike import batch")
struct HikeImportBatchTests {
    /// What a stand-in for a file comes to.
    enum File {
        case canceled
        case imported
        case importedTwoTracks
        case refused
    }

    @Test("however many files are picked, the map moves once, to the last", arguments: 1...4)
    func lastFileIsShown(count: Int) async throws {
        let screen = try ImportScreen()

        let outcomes = await screen.importFiles(Array(repeating: .imported, count: count))

        #expect(outcomes.count == count)
        #expect(screen.selections == [try #require(outcomes.last?.hike).id])
        #expect(screen.sheet.detent == .medium)
        #expect(screen.sheet.path.isEmpty)
    }

    @Test(
        "a file that became no hike leaves the map to the last one that did",
        arguments: [
            ([.refused, .imported, .imported], 2),
            ([.imported, .refused, .imported], 2),
            ([.imported, .imported, .refused], 1),
            ([.imported, .canceled], 0),
        ] as [([File], Int)]
    )
    func filesWithoutAHikeAreSkipped(files: [File], shown: Int) async throws {
        let screen = try ImportScreen()

        let outcomes = await screen.importFiles(files)

        #expect(screen.selections == [try #require(outcomes[shown].hike).id])
    }

    @Test("files that all became no hike move nothing")
    func noHikeMovesNothing() async throws {
        let screen = try ImportScreen()

        await screen.importFiles([.refused, .canceled, .refused])

        #expect(screen.selections.isEmpty)
        #expect(screen.sheet.detent == SheetPresentation.compactDetent)
    }

    @Test("a hike the hiker picks while any of the files is read keeps the map", arguments: 0..<3)
    func pickedHikeKeepsTheMap(during index: Int) async throws {
        let screen = try ImportScreen()
        let picked = Fixture.hike(in: screen.context)

        await screen.importFiles([.imported, .imported, .imported]) { file in
            if file == index { screen.selectedHike = picked }
        }

        #expect(screen.selections == [picked.id])
    }

    @Test("a screen the hiker opens while any of the files is read keeps the map", arguments: 0..<3)
    func openedScreenKeepsTheMap(during index: Int) async throws {
        let screen = try ImportScreen()

        await screen.importFiles([.imported, .imported, .imported]) { file in
            if file == index { screen.sheet.path = [.totals] }
        }

        #expect(screen.selections.isEmpty)
        #expect(screen.sheet.path == [.totals])
    }

    @Test("a recording begun while any of the files is read keeps the map", arguments: 0..<3)
    func recordingKeepsTheMap(during index: Int) async throws {
        let screen = try ImportScreen()

        await screen.importFiles([.imported, .imported, .imported]) { file in
            if file == index { screen.currentRecordingHikeID = UUID() }
        }

        #expect(screen.selections.isEmpty)
    }

    /// Its line would be read off a row that has left the store, which traps.
    @Test("an imported hike deleted while the files after it are read is not shown")
    func deletedHikeIsNotShown() async throws {
        let screen = try ImportScreen()

        await screen.importFiles([.imported, .imported, .refused]) { file in
            if file == 2 { try? screen.delete(screen.imported[1]) }
        }

        #expect(!screen.imported[1].isAttached)
        #expect(screen.selections == [screen.imported[0].id])
    }

    @Test("a file whose first track is deleted while the next file is read is shown by its second")
    func deletedTrackLeavesTheFileItsOthers() async throws {
        let screen = try ImportScreen()

        await screen.importFiles([.imported, .importedTwoTracks, .refused]) { file in
            if file == 2 { try? screen.delete(screen.imported[1]) }
        }

        #expect(screen.imported.count == 3)
        #expect(!screen.imported[1].isAttached)
        #expect(screen.selections == [screen.imported[2].id])
    }

    @Test("a file opened from another app during a pick keeps the map")
    func openedFileKeepsTheMap() async throws {
        let screen = try ImportScreen()
        var opened: Hike?

        await screen.importFiles([.imported, .imported]) { file in
            if file == 1 { opened = await screen.importFiles([.imported]).first?.hike }
        }

        #expect(screen.selections == [try #require(opened).id])
    }

    /// Real files: one of them twice, then one of three tracks, whose question
    /// is up for as long as the hiker takes.
    @Test("answering which tracks to import is not moving on")
    func trackQuestionKeepsTheClaim() async throws {
        let screen = try ImportScreen()
        let folder = try Scratch.folder()
        let ridge = folder.appending(path: "ridge.gpx")
        try Data(Self.gpx(tracks: ["Ridge"]).utf8).write(to: ridge)
        let trip = folder.appending(path: "trip.gpx")
        try Data(Self.gpx(tracks: ["Day 1", "Day 2", "Day 3"]).utf8).write(to: trip)

        let outcomes = await screen.batch { url in
            screen.runChangeHandlers()
            do throws(HikeImportFailure) {
                let kept = try await HikeImport.hikes(from: url, into: screen.context) { _, _ in
                    screen.runChangeHandlers()
                    return [1, 2]
                }
                return kept.hikes.isEmpty ? .canceled : .imported(kept.hikes)
            } catch {
                return .refused(error)
            }
        }
        .run([ridge, ridge, trip])

        #expect(outcomes.compactMap { $0.hike?.title } == ["Ridge", "Ridge", "Day 2"])
        #expect(screen.selections == [try #require(outcomes.last?.hike).id])
    }

    private static func gpx(tracks names: [String]) -> String {
        let tracks = names.map { name in
            """
            <trk><name>\(name)</name><trkseg>
            <trkpt lat="47.6300" lon="12.8600"/><trkpt lat="47.6320" lon="12.8600"/>
            </trkseg></trk>
            """
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">\(tracks.joined())</gpx>
        """
    }
}

/// What an import finds and changes on the map screen, without its view.
private final class ImportScreen {
    let context: ModelContext
    let sheet = SheetPresentation()
    /// Every selection made, in order.
    private(set) var selections: [UUID?] = []
    private(set) var imported: [Hike] = []
    var selectedHike: Hike? { didSet { selections.append(selectedHike?.id) } }
    var currentRecordingHikeID: UUID?

    private var gate = ImportSelectionGate()
    private var handled: [UUID?] = [nil, nil]

    init() throws {
        context = try Fixture.modelContext()
    }

    /// The root view's `.onChange` handlers. SwiftUI runs them once the main
    /// actor is free, so the gate hears of a selection made as one file ends
    /// only after the next file is begun.
    func runChangeHandlers() {
        let current = [selectedHike?.id, currentRecordingHikeID]
        guard current != handled else { return }
        handled = current
        gate.invalidate()
    }

    func batch(importFile: @escaping (URL) async -> HikeImportOutcome) -> HikeImportBatch {
        HikeImportBatch(
            sheet: sheet,
            selectedHike: Binding(get: { self.selectedHike }, set: { self.selectedHike = $0 }),
            gate: { self.gate },
            currentRecordingHikeID: { self.currentRecordingHikeID },
            importFile: importFile
        )
    }

    /// Imports a stand-in for each file, with `hiker` told of each as it is
    /// read.
    @discardableResult func importFiles(
        _ files: [HikeImportBatchTests.File],
        hiker: @escaping (Int) async -> Void = { _ in /* stays where they are */ }
    ) async -> [HikeImportOutcome] {
        var index = 0
        return await batch { [self] _ in
            defer { index += 1 }
            runChangeHandlers()
            await hiker(index)
            runChangeHandlers()
            switch files[index] {
            case .canceled: return .canceled
            case .refused: return .refused(.file(.unreadable))
            case .imported: return importHikes(1)
            case .importedTwoTracks: return importHikes(2)
            }
        }
        .run(files.indices.map { URL(filePath: "/tmp/\($0).gpx") })
    }

    private func importHikes(_ count: Int) -> HikeImportOutcome {
        let hikes = (0..<count).map { _ in Fixture.hike(in: context) }
        imported += hikes
        return .imported(hikes)
    }

    func delete(_ hike: Hike) throws {
        try context.save()
        context.delete(hike)
        try context.save()
    }
}
