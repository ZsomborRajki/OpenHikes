//
//  WalkShareOpeningTests.swift
//  OpenHikesTests
//
//  A share card opening on its first picture, and a gesture ended by its
//  view going away. A turn of the phone presents the flow again on the same
//  editor and cancels the work of the one it replaced, so the first picture
//  is the editor's own work, and a finger that was down lifts with the view.
//

import CoreGraphics
import Foundation
@testable import OpenHikes
import RealModule
import Synchronization
import Testing
import UIKit

@Suite("Walk share opening")
struct WalkShareOpeningTests {
    /// A photo load held until it is let go, which answers nothing once its
    /// task has been cancelled, as the hike's photo loader does.
    nonisolated final class HeldLoad: Sendable {
        private let held = Mutex<CheckedContinuation<Void, Never>?>(nil)

        var isHolding: Bool { held.withLock { $0 != nil } }

        func load(_ image: PhotoImage) async -> PhotoImage? {
            await withCheckedContinuation { continuation in
                held.withLock { $0 = continuation }
            }
            return Task.isCancelled ? nil : image
        }

        func release() {
            held.withLock { continuation in
                continuation?.resume()
                continuation = nil
            }
        }
    }

    @Test("a turn of the phone while the first photo loads leaves the card on that photo, and opens nothing twice")
    func aTurnKeepsTheFirstPhoto() async throws {
        let asked = WalkShareMapAsks()
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareOpeningTests.turn", mapRenderer: asked.renderer)
        let held = HeldLoad()
        defer { held.release() }
        let photo = WalkShareFixture.photo()
        let id = UUID()

        // The first flow asks, and is cancelled by the turn.
        let firstFlow = Task { model.openOnFirstPicture(.photo(id)) { await held.load(photo) } }
        await firstFlow.value
        await settleDelegateHop(until: "the first photo is loading") { held.isHolding }
        firstFlow.cancel()
        // The flow presented again asks too.
        model.openOnFirstPicture(.photo(id)) { nil }
        held.release()
        await model.opening?.value

        #expect(model.pictureSource == .photo(id))
        #expect(model.picture?.isMap == false)
        #expect(asked.all.isEmpty, "no map asked for over a photo that opened")
        #expect(!model.loadFailed)
    }

    @Test("with no photograph, or one that cannot be opened, the card opens on the map and says nothing")
    func noPhotoOpensOnTheMap() async throws {
        for first in [nil, WalkSharePictureSource.photo(UUID())] {
            let (model, _) = try WalkShareFixture.model(suite: "WalkShareOpeningTests.map")

            model.openOnFirstPicture(first) { nil }
            await model.opening?.value

            #expect(model.pictureSource == .map)
            #expect(!model.loadFailed, "a picture the hiker did not ask for")
        }
    }

    @Test("a picture chosen while the first one loads is the card's, and no map follows it")
    func aChoiceWinsOverTheFirstPicture() async throws {
        let asked = WalkShareMapAsks()
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareOpeningTests.choice", mapRenderer: asked.renderer)
        let held = HeldLoad()
        defer { held.release() }

        model.openOnFirstPicture(.photo(UUID())) { await held.load(WalkShareFixture.photo()) }
        await settleDelegateHop(until: "the first photo is loading") { held.isHolding }
        await model.show(.library) { WalkShareFixture.photo(.red) }
        held.release()
        await model.opening?.value

        #expect(model.pictureSource == .library)
        #expect(asked.all.isEmpty)
    }

    @Test("a gesture whose view went away ends as a lifted finger would, keeping what it did")
    func endingGesturesKeepsWhatTheyDid() async throws {
        let (model, _) = try WalkShareFixture.model(suite: "WalkShareOpeningTests.gestures")
        await model.show(.library) { WalkShareFixture.photo() }

        model.framePicture(movedBy: CGSize(width: 40, height: 0), zoomedBy: 1.5)
        let moved = model.shownPhotoFrame
        model.endGestures()

        #expect(model.livePhotoFrame == nil)
        #expect(model.photoFrame == moved, "the picture stays where it was moved")

        model.selection = .route
        let before = model.layout[.route].scale
        model.pinchSelection(by: 1.25)
        #expect(model.isArranging)
        model.endGestures()

        #expect(model.remotePinch == nil)
        #expect(!model.isArranging, "the selected box shows its options again")
        #expect(model.layout[.route].scale.isApproximatelyEqual(to: before * 1.25, absoluteTolerance: 1e-9))
    }
}
