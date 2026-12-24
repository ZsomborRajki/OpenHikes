//
//  SquareArchiveServerTests+Keeping.swift
//  OpenHikesTests
//
//  Which squares are written to the device when the server's list was still
//  being read as they came: those of the archive that is the newest once it
//  has been.
//

import Foundation
@testable import OpenHikes
import os
import Testing

extension SquareArchiveServerTests {
    private static let later = TileServerManifest.Archive(name: "routing-20261206-00", generation: 1, zoom: 12)

    /// The trail graph's squares as a set that keeps them on the device reads
    /// them, each file its bytes.
    private static func keeping(
        _ server: SquareArchiveServer,
        in store: OverpassFileStore<Data>
    ) -> SquareReader<Data> {
        SquareReader(
            set: server.set,
            server: server,
            store: store,
            empty: (file: Data(), bytes: Data()),
            logger: Logger(subsystem: "OpenHikesTests", category: "SquareReader")
        ) { _, bytes in bytes }
    }

    /// A list that could not be read leaves the archive the newest known, for
    /// the squares that came before it as for those that come after.
    @Test(
        "a square that came before the list is read at once, and written once the list names no other archive",
        .timeLimit(.minutes(1)),
        arguments: [
            ("routing-20261122-00", true),
            ("routing-20261129-00", false),
            (nil, true),
        ] as [(String?, Bool)]
    )
    func aSquareBeforeTheList(archive: String?, isKept: Bool) async throws {
        let list = StubTileServer.manifest(archive.map { name in
            Self.listing(revision: 10, [TileServerManifest.Archive(name: name, generation: 1, zoom: 12)])
        })
        let held = HeldRequest("manifest.json")
        let tiles = StubTileServer(["manifest.json": [list], Self.tilePath(Self.current): [.ok(Self.squareFile)]])
        let server = try Self.reader(tiles, bundled: Self.listing(revision: 9, [Self.current]), holding: held)
        let store = OverpassFileStore<Data>(directory: Scratch.path(), maximumFiles: 10, clock: TestClock().read)

        let reading = try await Self.keeping(server, in: store).fetch([Self.tileName])
        #expect(reading.files == [Self.tileName: Self.squareFile])
        #expect(store.value(named: Self.tileName) == nil)

        held.release()
        await reading.laterWrite?.value
        #expect(store.value(named: Self.tileName) == (isKept ? Self.squareFile : nil))
        #expect(tiles.paths == [Self.tilePath(Self.current), "manifest.json"], "asked for once")
    }

    /// Another set's retired archive can have the list read again while the
    /// squares of this one's second archive are on their way.
    @Test("squares of the archive after a retired one are not kept if the list moves on again", .timeLimit(.minutes(1)))
    func theListMovesOnAgain() async throws {
        let held = HeldRequest(Self.tilePath(Self.next))
        let tiles = Self.movedOn()
        let clock = Clock()
        let server = try Self.reader(
            tiles, bundled: Self.listing(revision: 9, [Self.current]), clock: clock, holding: held
        )
        let fetch = Task { try await server.fetch(cellsNamed: [Self.tileName]) }
        await held.arrived()
        tiles.answer("manifest.json", with: [StubTileServer.manifest(revision: 11, routing: [Self.later])])
        clock.advance(by: TileServerManifestReader.retiredReadInterval)
        await server.manifests.read(unlessReadWithin: TileServerManifestReader.retiredReadInterval) { true }
        held.release()

        let answer = try await fetch.value
        #expect(answer.cells == [Self.tileName: .found(Self.squareFile)])
        #expect(await answer.confirmation?.value == false)
    }
}
