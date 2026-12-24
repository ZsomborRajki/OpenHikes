//
//  SheetImportedListingTests.swift
//  OpenHikesTests
//
//  What a tap on a published hike opens. The sheet's community rows and the
//  map's pins and lines both ask here, with one fact: the hiker's own copy, if
//  they have one. For a hike already in the library, the preview would only
//  ask what has been answered.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftUI
import Testing

/// Where a tapped listing goes.
@MainActor
@Suite("Sheet imported listings")
struct SheetImportedListingTests {
    private static let listing = CommunityListing.stub(id: "pilis")

    /// The selected hike, held outside the sheet as the map screen holds it.
    private final class MapSelection {
        var hike: Hike?

        var binding: Binding<Hike?> {
            Binding(get: { self.hike }, set: { self.hike = $0 })
        }
    }

    /// What the map and the sheet held as each write of the sheet's path began.
    /// Armed again inside the write, unlike ``ObservationCounter``, so that a
    /// second write in the same call is counted too.
    private final class PathWrites {
        private(set) var selected: [Hike?] = []
        private(set) var detents: [PresentationDetent] = []
        private let map: MapSelection

        init(of presentation: SheetPresentation, with map: MapSelection) {
            self.map = map
            watch(presentation)
        }

        private func watch(_ presentation: SheetPresentation) {
            withObservationTracking {
                _ = presentation.path
            } onChange: { [weak self, weak presentation] in
                MainActor.assumeIsolated {
                    guard let self, let presentation else { return }
                    self.selected.append(self.map.hike)
                    self.detents.append(presentation.detent)
                    self.watch(presentation)
                }
            }
        }
    }

    @Test("a hike the hiker does not have opens its preview")
    func anUnimportedListingOpensThePreview() {
        let presentation = SheetPresentation(detent: .medium)
        let map = MapSelection()

        presentation.open(Self.listing, importedAs: nil, selectedHike: map.binding)

        #expect(presentation.path == [.communityHike(Self.listing)])
        #expect(map.hike == nil, "nothing on the map belongs to a hike that is not there")
    }

    @Test("a hike already imported opens the hiker's own copy")
    func anImportedListingOpensTheHike() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Pilis Ridge")
        let presentation = SheetPresentation(detent: .medium)
        let map = MapSelection()

        presentation.open(Self.listing, importedAs: hike, selectedHike: map.binding)

        #expect(presentation.path == [.hike(hike)])
        #expect(map.hike === hike, "and it is the route the map draws")
    }

    /// A pin's tap comes from MapKit, outside a SwiftUI update: see
    /// ``SheetPresentation/path``.
    @Test("the hike is selected and the sheet moved before the path is written, once")
    func thePathIsWrittenLast() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Pilis Ridge")
        let presentation = SheetPresentation(detent: SheetPresentation.compactDetent)
        let map = MapSelection()
        map.hike = Fixture.hike(in: context, title: "Valley Walk")
        let writes = PathWrites(of: presentation, with: map)

        presentation.open(Self.listing, importedAs: hike, selectedHike: map.binding)

        #expect(writes.selected == [hike])
        #expect(writes.detents == [.medium])
    }

    /// The preview is replaced rather than left underneath. Backing out of a
    /// hike that is in the library, into a page offering to add it, describes
    /// a decision already made — which is the same reason
    /// ``MapSheet``'s import navigation assigns the path.
    @Test("the preview it replaces is not left on the stack")
    func thePreviewIsReplaced() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Pilis Ridge")
        let presentation = SheetPresentation(detent: .medium)
        let map = MapSelection()

        presentation.showCommunityHike(Self.listing)
        presentation.open(Self.listing, importedAs: hike, selectedHike: map.binding)

        #expect(presentation.path == [.hike(hike)])
    }

    /// A pin can be tapped with the sheet dragged shut over it, and the
    /// compact detent is only tall enough for the search field — so this
    /// moves the sheet for the same reason ``SheetPresentation/showCommunityHike(_:)``
    /// does.
    @Test("a sheet dragged shut opens far enough to read the hike")
    func opensTheSheetForTheHike() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Pilis Ridge")
        let presentation = SheetPresentation(detent: SheetPresentation.compactDetent)
        let map = MapSelection()

        presentation.open(Self.listing, importedAs: hike, selectedHike: map.binding)

        #expect(presentation.path == [.hike(hike)])
        #expect(!presentation.isCompact, "there is a hike to read down there")
    }

    /// The pin of a hike whose screen is already up. Nothing moves, which is
    /// what the hiker asked for by tapping the thing they are looking at.
    @Test("tapping the open hike's pin again changes nothing")
    func aRepeatedTapChangesNothing() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Pilis Ridge")
        let presentation = SheetPresentation(detent: .medium)
        let map = MapSelection()

        presentation.open(Self.listing, importedAs: hike, selectedHike: map.binding)
        presentation.open(Self.listing, importedAs: hike, selectedHike: map.binding)

        #expect(presentation.path == [.hike(hike)])
    }

    /// A place pushed over the hike is a screen the hiker is inside, not one
    /// they asked to leave — but the tap says otherwise, and the pin is a
    /// jump to one trail rather than a step in a journey.
    @Test("a screen pushed over the hike is popped by opening it again")
    func aPushedScreenIsReplaced() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context, title: "Pilis Ridge")
        let presentation = SheetPresentation(detent: .medium)
        let map = MapSelection()

        presentation.path = [.hike(hike), .place(hike, UUID())]
        presentation.open(Self.listing, importedAs: hike, selectedHike: map.binding)

        #expect(presentation.path == [.hike(hike)])
    }
}
