//
//  HikeDeletionTests+Links.swift
//  OpenHikesTests
//
//  A deleted hike's links are to be stopped by the device that deleted it:
//  the deletion says so in the same save, for every hike, because a link's
//  row can arrive after it. `HikeLinkSharingTests` stops them.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

extension HikeDeletionTests {
    @Test("every deleted hike leaves a dated note that its links are to be stopped, linked here or not")
    func deletionNotesTheLinksToStop() throws {
        let sandbox = HikePhotoImportTests.Sandbox()
        let context = try Fixture.modelContext()
        let linked = Fixture.hike(in: context)
        let unlinked = Fixture.hike(in: context, title: "No Link")
        context.insert(HikeShareLink(linkID: HikeLink.makeID(), hikeID: linked.id, digest: "", createdAt: .now))
        try context.save()
        let linkedID = linked.id
        let unlinkedID = unlinked.id
        let deletedAt = Date(timeIntervalSince1970: 1_780_000_000)

        try HikeDeletion.delete([linked, unlinked], store: sandbox.store, deletedAt: deletedAt)

        let notes = try context.fetch(FetchDescriptor<DeletedHikeLinks>())
        #expect(notes.count == 2)
        #expect(Set(notes.map(\.hikeID)) == [linkedID, unlinkedID])
        #expect(notes.allSatisfy { $0.deletedAt == deletedAt })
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
