//
//  HikeDeletionTests+Links.swift
//  OpenHikesTests
//
//  A deleted hike's links are still to be stopped, by the device that
//  deleted it: the deletion says so in the same save, and says nothing for a
//  hike with no links. `HikeLinkSharingTests` stops them.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeDeletionTests {
    @Test("a hike deleted with a link leaves a note that its links are still to be stopped")
    func deletionNotesTheLinksToStop() throws {
        let sandbox = HikePhotoImportTests.Sandbox()
        let context = try Fixture.modelContext()
        let linked = Fixture.hike(in: context)
        let unlinked = Fixture.hike(in: context, title: "No Link")
        context.insert(HikeShareLink(linkID: HikeLink.makeID(), hikeID: linked.id, digest: "", createdAt: .now))
        try context.save()
        let linkedID = linked.id

        try HikeDeletion.delete([linked, unlinked], store: sandbox.store)

        let tombstones = try context.fetch(FetchDescriptor<DeletedHikeLinks>())
        #expect(tombstones.map(\.hikeID) == [linkedID])
        #expect(try HikeShareLink.links(of: linkedID, in: context).count == 1, "the names outlive the hike")
    }

    @Test("a refused deletion takes its note back with the hike")
    func refusedDeletionKeepsNoNote() throws {
        let sandbox = HikePhotoImportTests.Sandbox()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        context.insert(HikeShareLink(linkID: HikeLink.makeID(), hikeID: hike.id, digest: "", createdAt: .now))
        try context.save()

        #expect(throws: CocoaError.self) {
            try HikeDeletion.delete([hike], store: sandbox.store) { _ in throw CocoaError(.fileWriteUnknown) }
        }
        #expect(try context.fetch(FetchDescriptor<DeletedHikeLinks>()).isEmpty)
    }
}
