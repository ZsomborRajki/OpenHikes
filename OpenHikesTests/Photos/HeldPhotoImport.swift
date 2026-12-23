//
//  HeldPhotoImport.swift
//  OpenHikesTests
//

@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

/// An import of two photographs, "a" and then "b", held at the bytes of the
/// first, so a test can say what happens to the sheet while it runs.
struct HeldPhotoImport<Answer: Sendable> {
    let library: StubPhotoLibraryFixture
    let session: PhotoDiscoverySession
    let hike: Hike
    private let gate = TestGate()
    private let sandbox = PhotoStoreSandbox()
    /// Held because a hike does not keep its context alive.
    private let context: ModelContext
    private let importing: Task<Answer, Never>

    var controller: PhotoDiscoveryController { session.controller }

    /// Searches, starts `run` and returns once it is being held.
    ///
    /// - Parameter presented: Whether the session's sheet is up, and does the
    ///   searching. Without it the controller is driven alone.
    init(
        presented: Bool,
        sourceLocation: SourceLocation = #_sourceLocation,
        running run: @escaping @MainActor (PhotoDiscoverySession, Hike, HikePhotoStore) async -> Answer
    ) async throws {
        library = StubPhotoLibraryFixture(
            assets: [
                PhotoDiscoveryFixture.asset("a", atStep: 2),
                PhotoDiscoveryFixture.asset("b", atStep: 5),
            ],
            dataGate: gate
        )
        session = PhotoDiscoverySession(controller: PhotoDiscoveryController(reader: library))
        context = try Fixture.modelContext()
        hike = Fixture.hike(in: context, route: PhotoDiscoveryFixture.route)
        if presented {
            session.start()
            await session.controller.searchUnlessAnswered(in: hike)
        } else {
            await session.controller.search(in: hike)
        }
        importing = Task { @MainActor [session, hike, sandbox] in
            await run(session, hike, sandbox.store)
        }
        await settleDelegateHop(
            until: "the import to reach its first asset",
            sourceLocation: sourceLocation
        ) { [gate] in gate.isHolding }
    }

    /// Lets the import go on, and waits for what it hands back.
    @discardableResult func finish() async -> Answer {
        gate.open()
        return await importing.value
    }
}

extension HeldPhotoImport where Answer == Int? {
    /// The import as the controller runs it, handing back its count.
    init(presented: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await self.init(presented: presented, sourceLocation: sourceLocation) { session, hike, store in
            await session.controller.runImport(into: hike, store: store)
        }
    }
}
