//
//  HikeCommonsPhotosFixtures.swift
//  OpenHikesTests
//
//  The stand-in for Wikimedia Commons and the opening of a hike's screen that
//  `HikeCommonsPhotosTests` drives, in a file of their own so the suite's
//  extensions reach them.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Synchronization

/// Commons, answering from memory and counting how often it was asked.
///
/// Each question's photographs are pages of their own (`File:<call>-<n>.jpg`),
/// so a test can tell which question a photograph on the hike came from.
nonisolated final class HikeCommonsStub: CommonsPhotoSourcing, @unchecked Sendable {
    enum Answer {
        /// This many photographs along the line, each a real JPEG.
        case photos(Int)
        /// This many photographs whose files were never written, so none can
        /// be copied.
        case unreadable(Int)
        /// No answer: the route could not be asked about.
        case unanswered
    }

    /// Where the first question waits for ``release()`` or a cancellation.
    /// Only the first: a stream has one reader.
    enum Hold {
        case never
        /// Before anything is reported or answered.
        case beforeAnswering
        /// Once the first photograph has been reported.
        case afterFirst
    }

    private let answer: Answer
    private let hold: Hold
    private let asked = Mutex(0)
    private let gate = AsyncStream<Void>.makeStream()

    init(_ answer: Answer, hold: Hold = .never) {
        self.answer = answer
        self.hold = hold
    }

    var calls: Int { asked.withLock { $0 } }

    func release() { gate.continuation.finish() }

    @concurrent
    func photos(along route: [RouteCoordinate], downloadingInto directory: URL) async throws -> [CommonsPhoto] {
        try await photos(along: route, downloadingInto: directory) { _ in /* nobody is listening */ }
    }

    @concurrent
    func photos(
        along route: [RouteCoordinate],
        downloadingInto directory: URL,
        progress: @Sendable (CommonsRouteProgress) async -> Void
    ) async throws -> [CommonsPhoto] {
        let call = asked.withLock { count in
            count += 1
            return count
        }
        let holds = call == 1 ? hold : .never
        if case .beforeAnswering = holds { await wait() }
        let photos: [CommonsPhoto]
        switch answer {
        case .unanswered: throw CommonsRouteFailure.unanswered
        case .photos(let count): photos = try Self.photos(count, call: call, along: route, in: directory, written: true)
        case .unreadable(let count):
            photos = try Self.photos(count, call: call, along: route, in: directory, written: false)
        }
        await progress(.picked(photos.count))
        for (slot, photo) in photos.enumerated() {
            await progress(.landed(slot: slot, photo: photo))
            if slot == 0, case .afterFirst = holds { await wait() }
        }
        return photos
    }

    @concurrent
    func photos(
        in area: CommunitySearchArea,
        avoiding shown: Set<URL>,
        downloadingInto directory: URL
    ) async -> [CommonsPhoto] {
        []
    }

    private func wait() async {
        for await _ in gate.stream { /* ends on release or cancellation */ }
    }

    private static func photos(
        _ count: Int,
        call: Int,
        along route: [RouteCoordinate],
        in directory: URL,
        written: Bool
    ) throws -> [CommonsPhoto] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try (0..<count).map { index in
            let photo = CommonsPhoto(
                pin: CommunityPhotoPin(
                    capturedAt: PhotoDiscoveryFixture.epoch,
                    coordinate: route[index + 1].clCoordinate
                ),
                fileURL: directory.appendingPathComponent("commons-\(call)-\(index).jpeg"),
                credit: CommonsPhotoCredit(
                    author: "Hiker \(index)",
                    license: HikePhotoLicense(
                        name: "CC BY-SA 4.0",
                        url: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/"),
                        sourceURL: URL(string: "https://commons.wikimedia.org/wiki/File:\(call)-\(index).jpg")
                            ?? URL(filePath: "/")
                    )
                )
            )
            if written { try PhotoDiscoveryFixture.sampleImageData().write(to: photo.fileURL) }
            return photo
        }
    }
}

/// One opening of a hike's screen, with its downloads in a directory of the
/// suite's own.
///
/// A test holds what ``photos(asking:save:)`` makes until its question is
/// answered, and reads it afterwards: letting it go cancels the question.
@MainActor
final class HikeCommonsOpening {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("HikeCommonsPhotosTests-\(UUID().uuidString)", isDirectory: true)
    let sandbox = PhotoStoreSandbox()

    func photos(
        asking source: HikeCommonsStub?,
        save: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }
    ) -> HikeCommonsPhotos {
        HikeCommonsPhotos(
            source: { source },
            root: root,
            store: sandbox.store,
            libraryWriter: StubPhotoLibraryWriter(),
            save: save
        )
    }

    var downloads: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
    }

    /// `hike`'s line as its screen would hand it over, still on screen
    /// unless `shows` says otherwise.
    static func line(
        of hike: Hike,
        revision: Int = 0,
        shows: @escaping @MainActor () -> Bool = { true }
    ) -> HikeCommonsPhotos.Line {
        HikeCommonsPhotos.Line(route: hike.route, revision: revision, holds: shows)
    }

    nonisolated deinit { try? FileManager.default.removeItem(at: root) }
}
