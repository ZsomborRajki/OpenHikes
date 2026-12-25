//
//  FinishedWalkTests.swift
//  OpenHikesTests
//
//  A walk that reached its trail's end with no End tapped: the app model says
//  so with no screen up to hear it, and the summary opens only where it takes
//  nothing away from the hiker.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("A walk that finished its trail")
struct FinishedWalkTests {
    /// What can be on top of the sheet while a walk is under way.
    enum Screen: String, CaseIterable, Sendable {
        case anotherHike = "another hike"
        case earlierWalk = "an earlier walk's summary"
        case maker = "the trail maker"
        case offlineMaps = "Offline Maps"
        case place = "a place of the trail"
        case recording = "a recording"
        case routeEdit = "Edit Route"
        case totals = "Totals"
    }

    private let container: ModelContainer
    private let hike: Hike
    private let presentation = SheetPresentation(detent: .medium)
    private let covers = MapSheetCovers()

    private var hasRoom: Bool {
        presentation.hasRoomForFinishedWalk(along: hike.id, under: covers, browsingCommunity: false)
    }

    init() throws {
        container = try Fixture.modelContainer()
        hike = Fixture.hike(in: container.mainContext, route: Fixture.outAndBackRoute)
    }

    /// The session has no tracker, whose end of a walk would clear the host
    /// app's widget.
    @Test("the app model sends it, with no screen up")
    func theModelSendsIt() async throws {
        let session = TrailWalkSession(context: container.mainContext)
        let model = Fixture.appModel(in: container, tiles: TileSandbox(), walk: session)
        let sent = FeedReader(model.activityEndings.events())
        let profile = RouteProfile(route: hike.route)

        #expect(session.start(hike: hike, profile: profile))
        for distance in profile.distances {
            session.recordForegroundMatch(hike: hike, profile: profile, distance: distance)
        }

        await settleDelegateHop(until: "the finished walk to be sent") { !sent.received.isEmpty }
        let walk = try #require(try container.mainContext.fetch(FetchDescriptor<HikeWalk>()).first)
        #expect(sent.received == [.trailFinished(hikeID: hike.id, walkID: walk.id)])
    }

    @Test("a finish can only open the saved walk of the named hike")
    func resolvesTheFinishedWalk() throws {
        let context = container.mainContext
        let walk = Fixture.walk(of: hike, endReason: .reachedEnd)
        let id = walk.id
        try context.save()
        #expect(HikeWalk.kept(id: id, along: hike.id, in: context) === walk)
        #expect(HikeWalk.kept(id: id, along: UUID(), in: context) == nil)

        context.delete(walk)
        try context.save()
        #expect(HikeWalk.kept(id: id, along: hike.id, in: context) == nil)
    }

    @Test("its summary may open over the library and over the trail's own screen")
    func opensOverTheLibraryAndItsTrail() {
        #expect(hasRoom)
        presentation.path = [.hike(hike)]
        #expect(hasRoom)
    }

    @Test("its summary leaves Community and a search in progress alone")
    func leavesOtherLists() {
        #expect(!presentation.hasRoomForFinishedWalk(along: hike.id, under: covers, browsingCommunity: true))
        presentation.searchText = "Ridge"
        #expect(!hasRoom)
    }

    @Test("its summary takes no other screen away", arguments: Screen.allCases)
    func leavesOtherScreens(screen: Screen) {
        presentation.path = switch screen {
        case .anotherHike: [.hike(Fixture.hike(in: container.mainContext, title: "Valley Walk"))]
        case .earlierWalk: [.hike(hike), .walk(Fixture.walk(of: hike))]
        case .maker: [.trailDraft]
        case .offlineMaps: [.hike(hike), .offlineCountries]
        case .place: [.hike(hike), .place(hike, UUID())]
        case .recording: [.recording]
        case .routeEdit: [.hike(hike), .routeEdit(hike)]
        case .totals: [.totals]
        }

        #expect(!hasRoom)
    }

    @Test("its summary waits for no photograph and closes none")
    func leavesAnOpenPhotograph() {
        presentation.path = [.hike(hike)]
        presentation.photoGallery.open(at: .hike(UUID())) { Color.black }
        #expect(!hasRoom)

        presentation.photoGallery.close()
        #expect(hasRoom)
    }

    @Test(
        "its summary does not go under a sheet or an alert",
        arguments: [UIAlertController.Style?.none, .alert]
    )
    func leavesWhatIsPresented(style: UIAlertController.Style?) async throws {
        let contents = UIViewController()
        let window = try HostedWindow(controller: contents)
        defer { window.dismiss() }
        covers.anchor = contents
        #expect(hasRoom)

        let cover = style.map { UIAlertController(title: "Question", message: nil, preferredStyle: $0) }
            ?? UIViewController()
        await withCheckedContinuation { shown in
            contents.present(cover, animated: false) { shown.resume() }
        }

        #expect(!hasRoom)
    }
}
