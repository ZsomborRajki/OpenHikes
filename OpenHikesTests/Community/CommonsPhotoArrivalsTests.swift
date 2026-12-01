//
//  CommonsPhotoArrivalsTests.swift
//  OpenHikesTests
//
//  A curated route's Commons photographs as the preview's strip takes them
//  in: still looking until the pick is made, then a placeholder for each
//  photograph picked, and each photograph shown once every one before it on
//  the walk has landed or failed.
//
//  The order is the part worth holding. The thumbnails finish in any order,
//  and the strip, the gallery's numbering and the map's pins all read in
//  walking order, so a photograph shown before the one ahead of it would have
//  to move, renumber an open page and take the map's pins down when the
//  earlier one arrived.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Commons photo arrivals")
struct CommonsPhotoArrivalsTests {
    private static func photo(_ number: Int) -> CommonsPhoto {
        CommonsPhoto(
            pin: CommunityPhotoPin(capturedAt: .distantPast, coordinate: nil),
            fileURL: URL(filePath: "/commons-\(number).jpeg"),
            credit: CommonsPhotoCredit(
                author: "Hiker \(number)",
                license: HikePhotoLicense(name: "CC0", url: nil, sourceURL: URL(filePath: "/File:\(number).jpg"))
            )
        )
    }

    @Test("before the pick it is looking, and owes no placeholders")
    func searchingOwesNothing() {
        let arrivals = CommonsPhotoArrivals()

        #expect(arrivals.isSearching)
        #expect(arrivals.owed.isEmpty, "a count nobody knows yet is drawn as no placeholders")
    }

    @Test("the pick is owed as that many placeholders")
    func pickIsOwed() {
        var arrivals = CommonsPhotoArrivals()

        let ready = arrivals.record(.picked(3))

        #expect(ready.isEmpty)
        #expect(!arrivals.isSearching)
        #expect(arrivals.owed == [0, 1, 2])
    }

    @Test("a pick of none stops looking and owes nothing")
    func pickOfNone() {
        var arrivals = CommonsPhotoArrivals()

        _ = arrivals.record(.picked(0))

        #expect(!arrivals.isSearching)
        #expect(arrivals.owed.isEmpty)
    }

    @Test("a photograph landing in its turn is shown at once, and takes its placeholder")
    func inTurnIsShown() {
        var arrivals = CommonsPhotoArrivals()
        _ = arrivals.record(.picked(3))

        let ready = arrivals.record(.landed(slot: 0, photo: Self.photo(0)))

        #expect(ready == [Self.photo(0)])
        #expect(arrivals.owed == [1, 2])
    }

    @Test("a photograph landing early waits for the ones before it, then joins with them")
    func earlyWaits() {
        var arrivals = CommonsPhotoArrivals()
        _ = arrivals.record(.picked(3))

        let early = arrivals.record(.landed(slot: 1, photo: Self.photo(1)))
        #expect(early.isEmpty, "the strip would have to move it when the first arrived")
        #expect(arrivals.owed == [0, 1, 2], "both slots still show placeholders")

        let both = arrivals.record(.landed(slot: 0, photo: Self.photo(0)))
        #expect(both == [Self.photo(0), Self.photo(1)], "in walking order")
        #expect(arrivals.owed == [2])
    }

    @Test("a thumbnail that did not arrive takes its placeholder and holds nothing up")
    func missedSlotIsDropped() {
        var arrivals = CommonsPhotoArrivals()
        _ = arrivals.record(.picked(3))
        _ = arrivals.record(.landed(slot: 2, photo: Self.photo(2)))

        let afterMiss = arrivals.record(.landed(slot: 0, photo: nil))
        #expect(afterMiss.isEmpty)
        #expect(arrivals.owed == [1, 2], "the missing one's placeholder is gone")

        let rest = arrivals.record(.landed(slot: 1, photo: Self.photo(1)))
        #expect(rest == [Self.photo(1), Self.photo(2)])
        #expect(arrivals.owed.isEmpty)
    }

    /// The strip must not go on promising a photograph that cannot come
    /// while the ones ahead of it are still downloading.
    @Test("a thumbnail known not to have come takes its placeholder at once, though one ahead is still out")
    func failureAheadOfItsTurnIsDroppedAtOnce() {
        var arrivals = CommonsPhotoArrivals()
        _ = arrivals.record(.picked(3))

        let ready = arrivals.record(.landed(slot: 2, photo: nil))

        #expect(ready.isEmpty)
        #expect(arrivals.owed == [0, 1], "two can still come, so two placeholders")

        _ = arrivals.record(.landed(slot: 0, photo: Self.photo(0)))
        let last = arrivals.record(.landed(slot: 1, photo: Self.photo(1)))
        #expect(last == [Self.photo(1)])
        #expect(arrivals.owed.isEmpty)
    }

    @Test("a slot reported twice is taken in once")
    func repeatIsIgnored() {
        var arrivals = CommonsPhotoArrivals()
        _ = arrivals.record(.picked(2))
        _ = arrivals.record(.landed(slot: 0, photo: Self.photo(0)))
        _ = arrivals.record(.landed(slot: 1, photo: nil))

        #expect(arrivals.record(.landed(slot: 0, photo: Self.photo(0))).isEmpty)
        #expect(arrivals.record(.landed(slot: 1, photo: Self.photo(1))).isEmpty)
        #expect(arrivals.owed.isEmpty)
    }

    /// The strip keys its photographs by gallery index and its placeholders
    /// by ``CommonsPhotoArrivals/Placeholder``, in one lazy stack. On a route
    /// with no contributed photographs, the photograph from slot 0 lands at
    /// gallery index 0, where slot 0's placeholder stood. With equal
    /// identities the stack took the one for the other, and the photograph's
    /// tile never decoded its picture.
    @Test("a placeholder never shares its identity with the photograph that takes its place")
    func placeholdersAreKeyedApartFromPhotographs() {
        var arrivals = CommonsPhotoArrivals()
        _ = arrivals.record(.picked(3))
        let placeholders = Set(arrivals.owedPlaceholders.map { AnyHashable($0.id) })
        let photographs = (0..<3).map { index in
            CommunityGalleryPhoto(index: index, fileURL: URL(filePath: "/commons-\(index).jpeg"))
        }

        #expect(arrivals.owedPlaceholders.map(\.slot) == arrivals.owed)
        #expect(
            placeholders.isDisjoint(with: photographs.map { AnyHashable($0.id) }),
            "a placeholder keyed by its slot is the same item to the strip as the photograph at that index"
        )
    }
}
