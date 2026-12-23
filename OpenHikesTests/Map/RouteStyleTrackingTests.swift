//
//  RouteStyleTrackingTests.swift
//  OpenHikesTests
//
//  What ``RouteStyle`` holds while it follows a hike, what it lets go of when
//  told to follow nothing, and what it no longer hears from a hike it has left.
//

@testable import OpenHikes
import OpenHikesData
import Testing

@MainActor
@Suite("Route style tracking")
struct RouteStyleTrackingTests {
    @Test("following a hike takes its appearance and holds it")
    func followingAdoptsTheHike() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.routeWidth = 9
        let style = RouteStyle()

        style.follow(hike)

        #expect(style.trackedHike === hike)
        #expect(style.width == 9)
    }

    /// The reference is asked too, because the defaults look the same in a style
    /// that still holds the deselected hike.
    @Test("following nil restores the defaults and lets go of the hike")
    func followingNilClearsTheTrackedHike() throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        hike.routeWidth = 9
        let style = RouteStyle()
        style.follow(hike)

        style.follow(nil)

        #expect(style.trackedHike == nil)
        #expect(style.width == RouteStyle.defaultWidth)
    }

    @Test("a deselected hike's later writes no longer reach the style")
    func writesAfterDeselectionAreIgnored() async throws {
        let context = try Fixture.modelContext()
        let hike = Fixture.hike(in: context)
        let style = RouteStyle()
        style.follow(hike)
        style.follow(nil)

        let observed = ObservationCounter { _ = style.width }
        await observed.settle()
        hike.routeWidth = 12
        await observed.settle()

        #expect(observed.count == 0)
        #expect(style.width == RouteStyle.defaultWidth)
        #expect(style.trackedHike == nil)
    }

    @Test("following a second hike replaces the first")
    func followingAnotherHikeReplacesTheTrackedOne() throws {
        let context = try Fixture.modelContext()
        let first = Fixture.hike(in: context)
        let second = Fixture.hike(in: context)
        let style = RouteStyle()

        style.follow(first)
        style.follow(second)

        #expect(style.trackedHike === second)
    }

    /// Without `generation` a stale callback arms a second registration on the
    /// hike now followed, and every later write to it is applied twice.
    ///
    /// Only the count of applies shows it. The stale callback applies the
    /// followed hike's own values, which are there already, and Observation drops
    /// an equal write (`RenderIsolationTests+Observation.swift`).
    @Test("a stale callback neither applies nor arms a second registration")
    func staleCallbackDoesNotRearmASecondRegistration() async throws {
        let context = try Fixture.modelContext()
        let first = Fixture.hike(in: context, title: "First")
        let second = Fixture.hike(in: context, title: "Second")
        first.routeWidth = 4
        second.routeWidth = 5
        let style = RouteStyle()

        style.follow(first)
        style.follow(second)
        let appliesAfterFollowing = style.appliedCount
        #expect(appliesAfterFollowing == 2, "precondition: one apply per follow")
        #expect(style.width == 5)

        // The first hike's registration is still armed on this write. Waited on
        // through a witness, or a write that notified nobody would pass.
        let staleWrite = ObservationCounter { _ = first.routeWidth }
        await staleWrite.settle()
        first.routeWidth = 40
        await settleDelegateHop(until: "the deselected hike's write to be delivered") {
            staleWrite.count == 1
        }
        await staleWrite.settle()
        #expect(staleWrite.count == 1, "precondition: the stale write must notify somebody")
        #expect(style.appliedCount == appliesAfterFollowing, "the stale callback applied nothing")

        // A second registration would show here as two applies. The stale
        // callback's hop was enqueued first, so it has run once this width is in.
        second.routeWidth = 50
        await settleDelegateHop(until: "the followed hike's new width to reach the style") {
            style.width == 50
        }
        #expect(style.appliedCount == appliesAfterFollowing + 1, "one write, one apply")
        #expect(style.trackedHike === second)
    }
}
