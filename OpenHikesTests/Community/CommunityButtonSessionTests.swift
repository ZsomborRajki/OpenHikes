//
//  CommunityButtonSessionTests.swift
//  OpenHikesTests
//
//  The lookup of the form that finishes sending a retread's photographs.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import SwiftData
import Testing

@MainActor
@Suite("Community button session")
struct CommunityButtonSessionTests {
    private static let found = CommunityButtonForm.photos(
        CommunityPhotoTarget(listingID: "listing-1", title: "Almbachklamm", isYours: true)
    )

    private let context: ModelContext
    private let hike: Hike
    private let session = CommunityButtonSession()

    init() throws {
        context = try Fixture.modelContext()
        hike = Fixture.hike(in: context)
    }

    @Test("a second tap while a form is looked up asks nothing, and leaves the first one's form")
    func oneLookupAtATime() async {
        let gate = TestGate()
        defer { gate.open() }
        let first = Task {
            await session.finishPhotos(ofRetread: hike, in: context) { _, _ in
                await gate.wait()
                return Self.found
            }
        }
        await settleDelegateHop(until: "the first lookup is out") { gate.isHolding }

        await session.finishPhotos(ofRetread: hike, in: context) { _, _ in .share }
        #expect(session.form == nil)

        gate.open()
        await first.value
        #expect(session.form == Self.found)
    }

    @Test("a form that was closed can be looked up again")
    func looksUpAgain() async {
        await session.finishPhotos(ofRetread: hike, in: context) { _, _ in Self.found }
        session.form = nil

        await session.finishPhotos(ofRetread: hike, in: context) { _, _ in .share }

        #expect(session.form == .share)
    }
}
