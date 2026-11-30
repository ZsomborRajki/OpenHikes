//
//  FirstRunTipsTests.swift
//  OpenHikesTests
//
//  The ids the first-run tips are stored against. A tip's status — closed,
//  used — is kept by id, so an id that changed would show its tip again to
//  every hiker who had already closed it; and TipKit's default id is the
//  type's name, which a refactor renames without a second thought.
//
//  Reads the tips' own properties only, and the id of the parameter that
//  says whether the hiker is new (``AppTips/isNewHiker``). Nothing here
//  reaches TipKit's store, which is one of the app's singletons — see
//  ``TipLaunch``.
//

@testable import OpenHikes
import Testing
import TipKit

@Suite("First-run tips")
struct FirstRunTipsTests {
    @Test("each tip is stored under the id it shipped with")
    func idsAreStable() {
        #expect(RecordHikeTip().id == "record-hike")
        #expect(MakeTrailTip().id == "make-trail")
        #expect(CommunityTabTip().id == "community-tab")
        #expect(SearchThisAreaTip().id == "search-this-area")
        #expect(AddPlaceTip().id == "recording-add-place")
        #expect(PlacesNearbyTip().id == "recording-places-nearby")
        #expect(OfflineMapsTip().id == "map-modes-offline-maps")
        #expect(MakerMapStopsTip().id == "maker-map-stops")
        #expect(MakerRouteChoiceTip().id == "maker-route-choice")
    }

    @Test("whether the hiker is new is stored under the id it shipped with")
    func newHikerParameterIdIsStable() {
        // TipKit keys the parameter by its value's type and its host type as
        // well as its name, so a renamed `AppTips` loses the answer as surely
        // as a changed string. Read once off the build that shipped it.
        #expect(AppTips.isNewHiker.id == "Bool.AppTips+isNewHiker")
    }

    @Test("no two tips share an id, or one closing would close the other")
    func idsAreDistinct() {
        let ids = [
            RecordHikeTip().id,
            MakeTrailTip().id,
            CommunityTabTip().id,
            SearchThisAreaTip().id,
            AddPlaceTip().id,
            PlacesNearbyTip().id,
            OfflineMapsTip().id,
            MakerMapStopsTip().id,
            MakerRouteChoiceTip().id,
        ]
        #expect(Set(ids).count == ids.count)
    }
}
