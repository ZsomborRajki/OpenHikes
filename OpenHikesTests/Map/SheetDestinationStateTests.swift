import CoreLocation
import Foundation
@testable import OpenHikes
import OpenHikesData
import RealModule
import SwiftData
import SwiftUI
import Testing

@Suite("Sheet destination state")
struct SheetDestinationStateTests {
    @Test("rotation retains destination choices and popping releases them")
    func choicesFollowTheNavigationLifetime() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let presentation = SheetPresentation()
        presentation.path = [.hike(hike), .placesAround(hike)]
        let interaction = presentation.hikeInteraction(for: hike)
        interaction.segment = .history
        interaction.titleDraft = "Unfinished rename"
        interaction.isEditingTitle = true

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            presentation.layout = layout
            #expect(presentation.hikeInteraction(for: hike) === interaction)
            #expect(presentation.hikeInteraction(for: hike).segment == .history)
            #expect(presentation.hikeInteraction(for: hike).titleDraft == "Unfinished rename")
        }

        presentation.path.removeLast()
        #expect(presentation.hikeInteraction(for: hike) === interaction)
        presentation.path = []
        presentation.path = [.hike(hike)]
        #expect(presentation.hikeInteraction(for: hike) !== interaction)
        #expect(presentation.hikeInteraction(for: hike).segment == .details)
    }

    @Test("the screens about a hike share its line until the last of them is popped")
    func theLineFollowsTheHikesScreens() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let presentation = SheetPresentation()
        presentation.path = [.hike(hike)]
        let line = presentation.hikeInteraction(for: hike).line

        presentation.path.append(.place(hike, UUID()))
        presentation.layout = .sidePanel
        #expect(presentation.hikeInteraction(for: hike).line === line)

        presentation.path = [.placesAround(hike)]
        #expect(presentation.hikeInteraction(for: hike).line === line, "the hike's own screen need not be under it")

        presentation.path = []
        #expect(presentation.hikeInteraction(for: hike).line === line, "the screen going draws the line it had")
        presentation.path = [.hike(hike)]
        #expect(presentation.hikeInteraction(for: hike).line !== line)
    }

    /// A turn of the phone replaces the summary that presents the share card.
    @Test("a walk's share card outlives rotation, Share starts it over, and Close lets it go")
    func walkShareFollowsTheNavigationLifetime() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let walk = HikeWalk(
            hikeID: hike.id,
            startedAt: .now,
            endedAt: .now,
            activeSeconds: 600,
            coveredIntervals: [0, 500],
            furthestDistanceMeters: 500,
            routeDistanceMeters: 1000,
            endReason: .ended
        )
        context.insert(walk)
        walk.hike = hike
        let route = SheetRoute.walk(walk)
        let presentation = SheetPresentation()
        presentation.path = [.hike(hike), route]
        func kept() -> WalkShareSession { presentation.session(for: route) { WalkShareSession() } }
        let share = kept()
        share.start(walk)

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            presentation.layout = layout
            #expect(kept() === share)
            #expect(share.isPresented && share.walk === walk)
        }

        let generation = share.generation
        share.isPresented = false
        share.start(walk)
        #expect(share.generation != generation, "work begun for the closed flow is told it is stale")
        #expect(share.isPresented && share.editor == nil && share.walk === walk)

        share.editor = WalkShareEditorModel(
            card: WalkShareCard(
                figures: WalkShareFigures(walk: walk, title: "Hike", profile: nil),
                shape: .empty,
                tint: .green,
                icon: .standard
            ),
            defaults: Scratch.defaults()
        )
        let shown = share.generation
        share.closed()
        #expect(share.editor != nil, "the old host's dismissal in a turn leaves the card alone")
        share.isPresented = false
        share.closed()
        #expect(share.editor == nil && share.walk == nil, "closing lets the card and its picture go")
        #expect(share.generation != shown, "and a load still on its way lands nowhere")

        presentation.path.removeLast()
        presentation.path.append(route)
        #expect(kept() !== share)
        #expect(!kept().isPresented)
    }

    /// A turn of the phone replaces the form, and with it would close the
    /// camera it has open. *Cancel* pops the form, and so does *Add*, which
    /// puts the new place's screen in its stead.
    @Test("Add Place's form and its open camera outlive rotation, and go with the form")
    func placeAdderFollowsTheNavigationLifetime() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let route = SheetRoute.newPlace(hike, HikePlaceSpot(CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9)))
        let presentation = SheetPresentation()
        presentation.path = [.recording, route]
        func kept() -> HikePlaceAdderSession { presentation.session(for: route) { HikePlaceAdderSession() } }
        let form = kept()
        form.draft.name = "Lookout"
        form.draft.setKind(.summit)
        form.capture.showCamera = true

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            presentation.layout = layout
            #expect(kept() === form)
            #expect(form.draft.name == "Lookout" && form.draft.symbol == .summit)
            #expect(form.capture.showCamera, "the camera the form had open is presented again")
        }

        presentation.path.removeLast()
        presentation.path.append(route)
        #expect(kept() !== form, "Cancel leaves nothing for the next form")
        let fresh = kept().draft
        #expect(fresh.name == HikePlaceDraft.defaultKind.label && fresh.symbol == HikePlaceDraft.defaultKind)
        #expect(!kept().capture.showCamera)

        let added = kept()
        presentation.path[presentation.path.count - 1] = .place(hike, UUID())
        presentation.path[presentation.path.count - 1] = route
        #expect(kept() !== added, "nor does Add")
    }

    /// A turn of the phone replaces the place's screen, and with it the form it
    /// presents.
    @Test("Edit Place's form and what was typed in it outlive rotation, and go with the place's screen")
    func placeEditorFollowsTheNavigationLifetime() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let route = SheetRoute.place(hike, UUID())
        let presentation = SheetPresentation()
        presentation.path = [.hike(hike), route]
        func kept() -> HikePlaceEditSession { presentation.session(for: route) { HikePlaceEditSession() } }
        let session = kept()
        let place = TrailPlace(latitude: 47.6, longitude: 12.9, name: "Boathouse", symbol: .shelter)
        let form = HikePlaceDraft(editing: place)
        session.edit = form
        form.note = "Locked in winter"
        session.refusal = .notEdited

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            presentation.layout = layout
            #expect(kept().edit === form, "the form is presented again, on the same draft")
            #expect(form.note == "Locked in winter")
            #expect(kept().refusal == .notEdited, "and so is the alert that says it is not saved")
        }

        // A pin tapped from place to place puts one screen in the other's stead.
        presentation.path[presentation.path.count - 1] = .place(hike, UUID())
        #expect(session.edit == nil, "the form goes with the screen it was opened from")

        presentation.path[presentation.path.count - 1] = route
        #expect(kept() !== session && kept().edit == nil, "and opening the place again opens no form")
    }

    /// A turn of the phone replaces the screen. A request still out is kept
    /// too: only Back withdraws it.
    @Test("Places Around Trail's search, card and request out outlive rotation, and go with the screen")
    func placesAroundSearchFollowsTheNavigationLifetime() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let route = SheetRoute.placesAround(hike)
        let presentation = SheetPresentation()
        presentation.path = [.hike(hike), route]
        func kept() -> HikePlacesAroundSearch { presentation.session(for: route) { HikePlacesAroundSearch() } }
        let search = kept()
        let card = UUID()
        search.reach = .onTrail
        search.selection = card
        let line = [
            RouteCoordinate(latitude: 47.60, longitude: 12.98),
            RouteCoordinate(latitude: 47.61, longitude: 12.98),
        ]
        let spring = TrailPlace(latitude: 47.605, longitude: 12.98, name: "Spring", symbol: .water)
        // Out until this test awaits: the suite holds the main actor.
        let out = search.search(along: line, from: AnsweringSource(answer: [spring]), showing: [.water])

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            presentation.layout = layout
            #expect(kept() === search)
            #expect(search.selection == card, "the card open over the screen is presented again")
            #expect(search.reach == .onTrail)
            #expect(!search.needsSearch(showing: [.water]), "and the request out is waited for")
        }

        let spot = HikePlaceSpot(CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9))
        presentation.path.append(.newPlace(hike, spot))
        #expect(kept() === search, "a screen pushed over it keeps it")
        #expect(!search.needsSearch(showing: [.water]), "request and all")
        presentation.path = [.hike(hike)]
        #expect(search.needsSearch(showing: [.water]), "Back withdraws the request")
        await out.value
        #expect(search.found.isEmpty, "so its answer lands nowhere")
        presentation.path.append(route)
        #expect(kept() !== search, "Back leaves nothing for the next visit")
        #expect(kept().selection == nil)
    }

    /// It also keeps where its rows are measured from and what it has asked,
    /// so a turn neither frames the map again nor asks about the area again.
    @Test("Places Nearby's session outlives rotation, and goes with the screen")
    func placesNearbyFollowsTheNavigationLifetime() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let route = SheetRoute.placesNearby(hike)
        let presentation = SheetPresentation()
        presentation.path = [.recording, route]
        func kept() -> HikePlacesNearbySession { presentation.session(for: route) { HikePlacesNearbySession() } }
        let session = kept()
        let here = CLLocationCoordinate2D(latitude: 47.6, longitude: 12.9)
        session.origin = here
        session.asked.ask(CommunitySearchArea(coordinate: here, radiusMeters: 1500), for: [.water], isTaken: true)
        session.search.selection = UUID()

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            presentation.layout = layout
            #expect(kept() === session)
            #expect(session.asked.hasAsked, "coming up again asks nothing")
            #expect(session.search.selection != nil)
        }

        presentation.path.removeLast()
        presentation.path.append(route)
        #expect(kept() !== session)
        #expect(kept().origin == nil)
        #expect(!kept().asked.hasAsked)
    }

    /// A turn of the phone builds the preview again in the other host. Its
    /// downloads go with its route, whether or not its screen is on top to see
    /// itself go.
    @Test("a shared hike's preview outlives rotation and a screen over it, and its downloads go with its route")
    func communityPreviewFollowsTheNavigationLifetime() async throws {
        let listing = CommunityListing.stub()
        let route = SheetRoute.communityHike(listing)
        let presentation = SheetPresentation()
        presentation.path = [route]
        let visit = presentation.communityPreview(of: listing)
        let scrubbed = 300.0
        visit.tracker.trackerDistance = scrubbed
        // An import that saved the hike and missed a photograph, which only
        // this visit's downloads can supply again.
        let directory = visit.downloadDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let photo = directory.appending(path: "photo-0.jpeg")
        try Data("photo".utf8).write(to: photo)
        var copy = CommunityPhotoCopy(places: [:])
        copy.attempted(
            copy.pending([(CommunityPhotoPin(capturedAt: .now, coordinate: nil), photo)], from: nil),
            landed: []
        )
        visit.photoCopy = copy

        for layout in [SheetLayout.sidePanel, .bottomSheet] {
            presentation.layout = layout
            #expect(presentation.communityPreview(of: listing) === visit)
            #expect(visit.tracker.trackerDistance.isApproximatelyEqual(to: scrubbed), "the chart's marker stays put")
            #expect(visit.photoCopy?.isComplete == false, "the missed photograph can still be tried again")
            #expect(!visit.hasEnded && FileManager.default.fileExists(atPath: photo.path))
        }

        presentation.path.append(.recording)
        #expect(presentation.communityPreview(of: listing) === visit, "a screen over it keeps it")
        #expect(!visit.hasEnded)

        // Taken off the stack from under that screen, while a retry is still
        // reading the photograph.
        let gate = AsyncGate()
        visit.importTask = Task { await gate.wait() }
        let context = try Fixture.modelContext()
        presentation.path = [.hike(Fixture.hike(in: context))]
        #expect(visit.hasEnded)
        await settleDelegateHop(until: "the discard has had its chance to run")
        #expect(FileManager.default.fileExists(atPath: photo.path), "the retry reading it holds it")
        await gate.open()
        await settleDelegateHop(until: "the downloads to go once nothing is using them") {
            !FileManager.default.fileExists(atPath: directory.path)
        }

        presentation.path = [route]
        let next = presentation.communityPreview(of: listing)
        #expect(next !== visit && next.visit != visit.visit, "opening it again is a new visit")
        #expect(next.photoCopy == nil && !next.hasEnded)
    }

    /// A pop builds the preview it is taking away once more, after the path
    /// has lost its route. Handed a new visit there, the screen would slide
    /// out showing *Loading route…*.
    @Test("a popped preview keeps its own visit on the way out, and the next open is a new one")
    func aPoppedPreviewKeepsItsVisitOnTheWayOut() {
        let listing = CommunityListing.stub()
        let presentation = SheetPresentation()
        presentation.path = [.communityHike(listing)]
        let visit = presentation.communityPreview(of: listing)

        presentation.path = []
        #expect(visit.hasEnded)
        #expect(presentation.communityPreview(of: listing) === visit, "the screen going draws what it had")

        presentation.path = [.communityHike(listing)]
        let next = presentation.communityPreview(of: listing)
        #expect(next !== visit && !next.hasEnded, "opening it again is a new visit")
        #expect(presentation.communityPreview(of: listing) === next)
    }
}

/// Answers as soon as it is asked, which is not before the suite awaits: the
/// suite holds the main actor.
private struct AnsweringSource: TrailPointSourcing {
    let answer: [TrailPlace]

    func places(near _: CommunitySearchArea, showing _: Set<TrailPlaceSymbol>) -> [TrailPlace] {
        answer
    }
}
