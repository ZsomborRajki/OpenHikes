//
//  VectorTileArchivesTests+Units.swift
//  OpenHikesTests
//
//  The unit the map's heights are in, kept with the archives as the language
//  is: a launch in another unit, or an app that comes back to one, draws
//  again what was drawn before it.
//

import Foundation
@testable import OpenHikes
import Synchronization
import Testing

extension VectorTileArchivesTests {
    private static let american = Locale(identifier: "en_US")
    private static let german = Locale(identifier: "de_DE")

    /// What a launch in `locale`'s unit at `date` draws from, keeping it in
    /// `file` for the next.
    private func launch(
        in locale: Locale,
        at date: Date,
        keepingIn file: URL,
        manifests: TileServerManifestReader? = nil,
        didMove: @escaping @Sendable () -> Void = { /* nobody asks */ }
    ) throws -> VectorTileArchives {
        try #require(VectorTileArchives(
            providerIDs: ["osm"],
            bundled: bundled,
            manifests: manifests,
            file: file,
            language: "en",
            locale: locale,
            server: server,
            didMove: didMove,
            launchedAt: date
        ))
    }

    /// A build that kept no unit drew nearly every tile in the one the
    /// device still has.
    @Test("a launch in another unit moves, and one in the same, or after a record with none, does not", arguments: [
        (ReliefContours.Unit.feet, true), (.meters, false), (nil, false),
    ])
    func otherUnitMoves(kept: ReliefContours.Unit?, moves: Bool) throws {
        let (earlier, launch) = (Self.hoursAgo(5), Self.hoursAgo(1))
        let record = VectorTileArchives.Kept(
            manifest: newer, source: try source(of: newer), since: earlier, language: "en", unit: kept
        )
        let start = try #require(VectorTileArchives.start(
            bundled: bundled, kept: record, server: server, language: "en", at: launch, unit: .meters
        ))

        #expect(start.manifest == newer && start.unit == .meters)
        #expect(start.since == (moves ? launch : earlier))
    }

    @Test("a launch in another unit draws again what was drawn before it, and keeps the unit for the next")
    func otherUnitRedraws() async throws {
        try await withFile { file in
            let key = "osm/14/1/1"
            _ = try launch(in: Self.american, at: Self.hoursAgo(4), keepingIn: file)
            let after = try launch(in: Self.german, at: Self.hoursAgo(2), keepingIn: file)
            let again = try launch(in: Self.german, at: Self.hoursAgo(1), keepingIn: file)

            for archives in [after, again] {
                #expect(archives.redraws(key, drawnAt: Self.hoursAgo(3)))
                #expect(!archives.redraws(key, drawnAt: Self.hoursAgo(1.5)))
            }
            #expect(VectorTileArchives.Kept.read(from: file)?.unit == .meters)
        }
    }

    @Test("an app that comes to the front in another unit moves to it, tells the map, and keeps it")
    func otherUnitWhileRunning() async throws {
        try await withFile { file in
            let moves = Mutex(0)
            let archives = try launch(
                in: Self.american,
                at: Self.hoursAgo(4),
                keepingIn: file,
                manifests: try StubTileServer(manifest: nil).manifests(),
                didMove: { moves.withLock { $0 += 1 } }
            )

            await archives.refresh(in: Self.american)?.value
            #expect(!archives.redraws("osm/14/1/1", drawnAt: Self.hoursAgo(3)))
            #expect(moves.withLock(\.self) == 0)

            await archives.refresh(in: Self.german)?.value
            #expect(archives.redraws("osm/14/1/1", drawnAt: Self.hoursAgo(3)))
            #expect(!archives.redraws("osm/14/1/1", drawnAt: .now))
            #expect(archives.reader.locale == Self.german)
            #expect(moves.withLock(\.self) == 1)
            #expect(VectorTileArchives.Kept.read(from: file)?.unit == .meters)
        }
    }
}
