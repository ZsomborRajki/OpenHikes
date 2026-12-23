//
//  HikeDeletionTests.swift
//  OpenHikesTests
//
//  What a deleted hike still answers, and what lets go of it: the selection,
//  the sheet's path, and the two fetches that could find it again.
//

import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import OpenHikesShared
import SwiftData
import Testing

@Suite("Hike deletion")
struct HikeDeletionTests {
    /// SwiftData detaches a deleted hike rather than invalidating it. A plain
    /// column still answers with its last value, and so does a decoded one read
    /// or set since the hike's last save, as this one's line. Any other decoded
    /// column traps: see ``Hike/resolveDecodedColumns()``.
    @Test("a deleted hike is detached, not invalidated")
    func deletedHikeStillReadsBack() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let id = hike.id

        context.delete(hike)
        try context.save()

        #expect(hike.title == "Ridge Loop", "reads must not trap — the detail view may still be on screen")
        #expect(hike.route.count == Fixture.ridgeRoute.count)
        #expect(hike.id == id)

        let remaining = try context.fetch(FetchDescriptor<Hike>())
        #expect(remaining.isEmpty, "and it really is gone from the store")
    }

    /// The deletion saves the hike's own change first, which forgets the
    /// photographs it had just read, and the pop then draws the hike's screen
    /// once more off the detached row.
    @Test("a hike deleted with a change of its own unsaved still answers what its screen reads")
    func deletionKeepsWhatItsScreenReads() throws {
        let sandbox = PhotoStoreSandbox()
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context) { hike in
            hike.photos = [HikePhoto(coordinate: CLLocationCoordinate2D(latitude: 47.5, longitude: 11))]
        }
        try context.save()
        hike.surfaceMetersByCategory = ["paved": 400]

        try HikeDeletion.delete([hike], store: sandbox.store)

        #expect(hike.modelContext == nil, "the save detached it")
        let payload = GPXExport.Track(hike: hike, route: Fixture.ridgeRoute, places: [])
        #expect(payload.photographs.count == 1, "the Share tile's payload, built as the pop draws the screen")
        #expect(hike.orderedPhotos.count == 1, "the gallery")
        #expect(hike.surfaceMetersByCategory == ["paved": 400], "the surface section")
        #expect(hike.difficultyMetersByGrade.isEmpty, "the difficulty section")
    }

    @Test("deleting a hike takes it out of the navigation stack too")
    func deletionClearsTheNavigationPath() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)

        var selectedHike: Hike? = hike
        var path: [SheetRoute] = [.hike(hike)]

        let wasSelected = SheetRoute.removeHike(hike.id, selectedHike: &selectedHike, from: &path)
        context.delete(hike)

        #expect(wasSelected, "so the caller knows to clear the map highlight")
        #expect(selectedHike == nil, "the map stops drawing it")
        #expect(path.isEmpty, "and the detail view showing it is popped")
    }

    @Test("deleting a hike leaves other pushed hikes alone")
    func deletionKeepsUnrelatedNavigation() throws {
        let context = try Fixture.modelContext()
        let doomed = Fixture.hike(in: context)
        let survivor = Fixture.hike(in: context, title: "Survivor", route: Fixture.loopRoute)

        var selectedHike: Hike? = survivor
        var path: [SheetRoute] = [.hike(survivor), .hike(doomed)]

        let wasSelected = SheetRoute.removeHike(doomed.id, selectedHike: &selectedHike, from: &path)
        context.delete(doomed)

        #expect(!wasSelected, "a different hike was selected, so the highlight stays")
        #expect(selectedHike?.id == survivor.id)
        #expect(path == [.hike(survivor)])
    }

    @Test("deleting an unselected hike still pops the screen showing it")
    func deletionPopsAnUnselectedButPushedHike() throws {
        let context = try Fixture.modelContext()
        let deepLinked = Fixture.hike(in: context, title: "Deep linked")
        let selected = Fixture.hike(in: context, title: "Selected", route: Fixture.loopRoute)

        var selectedHike: Hike? = selected
        var path: [SheetRoute] = [.hike(deepLinked), .place(deepLinked, UUID())]

        let wasSelected = SheetRoute.removeHike(deepLinked.id, selectedHike: &selectedHike, from: &path)
        context.delete(deepLinked)

        #expect(!wasSelected)
        #expect(selectedHike?.id == selected.id, "an unrelated selection is untouched")
        #expect(path.isEmpty, "both the detail view and its place are popped")
    }

    /// The fetch `restoreLastSelectedHike(in:)` makes, which itself answers
    /// nothing in a hosted test.
    @Test("a deleted hike can't be restored on the next launch")
    func deletedHikeIsNotRestored() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let id = hike.id
        context.delete(hike)
        try context.save()

        let descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })
        #expect(try context.fetch(descriptor).isEmpty)
    }

    /// The fetch `openHike(id:)` makes for a widget still showing the hike.
    @Test("a widget tap on a deleted trail resolves to nothing")
    func deepLinkToDeletedHikeResolvesToNothing() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let id = hike.id
        let url = try #require(TrailWidgetDeepLink.url(hikeID: id))
        context.delete(hike)
        try context.save()

        #expect(TrailWidgetDeepLink.destination(from: url) == .hike(id))
        let descriptor = FetchDescriptor<Hike>(predicate: #Predicate { $0.id == id })
        #expect(try context.fetch(descriptor).first == nil)
    }
}
