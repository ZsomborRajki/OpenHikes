//
//  PhotoGallery.swift
//  OpenHikes
//
//  The full-screen gallery every photograph in the app opens in: the hiker's
//  own, a shared hike's, and one from Wikimedia Commons.
//
//  It used to be a screen pushed into the sheet, and a hiker lost their place
//  by it: looking at one photograph raised the sheet to its full height, put
//  two more screens' worth of *Back* between them and the hike, and left the
//  sheet somewhere else when they came out. So a photograph is now what it is
//  in Apple Maps, one thing over everything: the picture flies out of the tile
//  it was touched in, takes the whole screen, and flies back into it. Nothing
//  underneath moves, and coming back is always to where the hiker was.
//
//  **A window of its own** rather than a cover over the sheet. A cover is
//  presented by whatever holds it, and what holds it here is the map sheet's
//  contents — which are built twice, once in the sheet and once in the panel a
//  turned phone gets instead (`MapSidePanel`). A cover went with the one it
//  was presented from, and one that came back took no touches. A window over
//  the app's belongs to neither, so a phone turned with a photograph open
//  turns the photograph and nothing else.
//
//  This type is what the screens below know of it: which page it is on, for
//  the strip that keeps that photograph in view to fly back into, and how to
//  open and close it. What is on screen is ``PhotoGalleryStageController``'s,
//  behind ``PhotoGalleryStaging``, so a suite opens a gallery without a
//  window. One is held by ``SheetPresentation`` for the life of the map
//  screen, and reaches the tiles through the environment.
//

import Observation
import SwiftUI

@Observable
final class PhotoGallery {
    /// How a gallery goes away.
    nonisolated enum Ending: Equatable, Sendable {
        /// Back where the photograph came from, by the same flight, or by a
        /// fade where it has no tile in sight.
        case returning
        /// Out of the map's way, for *Show on Map*. A photograph flying into
        /// a strip would draw the eye to the sheet just as the map moves.
        case revealingTheMap
        /// By a fade, because the photograph itself is gone: deleted, or
        /// hidden with everything its author shared. Its tile is going too,
        /// and a picture flown back into it would say it was still there.
        case withItsPhotograph
        /// Now, for something that has to be seen instead: a link that opens
        /// another screen, or a question about the walk under way.
        case givingWay
    }

    /// A press of an arrow key, numbered so that the same arrow twice is two.
    nonisolated struct Step: Equatable, Sendable {
        let offset: Int
        let number: Int
    }

    /// Non-isolated so releasing the last reference never requires proving
    /// we're on the main actor — see ``LocationManager``'s deinit for why.
    nonisolated deinit { /* intentionally empty */ }

    /// The photographs on screen this can fly out of and back into.
    @ObservationIgnored let sources = PhotoGallerySources()
    /// The pages the gallery has built, for the stage to fly a picture out of.
    @ObservationIgnored let pages = PhotoGalleryPages()

    /// The photograph on screen, or `nil` while no gallery is open.
    private(set) var page: PhotoGallerySource?
    /// Whether the bars are drawn over the photograph. A tap on it takes them
    /// away and brings them back.
    private(set) var showsBars = true
    /// The last arrow key pressed.
    private(set) var step: Step?
    /// How many times *Show on Map* has been pressed: what a card with a
    /// detent of its own lowers itself on, since only it can — see
    /// ``HikePlaceAroundCard``.
    private(set) var mapRequests = 0

    @ObservationIgnored private let makeStage: (PhotoGallery, AnyView) -> (any PhotoGalleryStaging)?
    @ObservationIgnored private var stage: (any PhotoGalleryStaging)?

    /// - Parameter makeStage: What puts a gallery on screen. Nothing by
    ///   default, which is every suite's and every preview's: the app's own is
    ///   ``live()``.
    init(makeStage: @escaping (PhotoGallery, AnyView) -> (any PhotoGalleryStaging)? = { _, _ in nil }) {
        self.makeStage = makeStage
    }

    /// The gallery the app opens, in a window over its own.
    static func live() -> PhotoGallery {
        PhotoGallery { PhotoGalleryStageController(gallery: $0, content: $1) }
    }

    var isOpen: Bool { page != nil }

    /// Opens a gallery on `source`. Does nothing while one is open, so a
    /// second tap that lands before the first is drawn opens nothing more.
    func open(at source: PhotoGallerySource, @ViewBuilder content: () -> some View) {
        guard !isOpen else { return }
        page = source
        showsBars = true
        step = nil
        let screen = content()
            .environment(\.photoGallery, self)
            .environment(\.photoGalleryPages, pages)
        stage = makeStage(self, AnyView(screen))
        stage?.rise(from: source)
    }

    /// Says which photograph the gallery has been turned to.
    func turn(to source: PhotoGallerySource) {
        guard isOpen, page != source else { return }
        page = source
        pages.settle(on: source)
    }

    func close(_ ending: Ending = .returning) {
        guard let page else { return }
        if ending == .revealingTheMap { mapRequests += 1 }
        self.page = nil
        stage?.fall(from: page, ending)
        stage = nil
        sources.forgetTouch()
    }

    /// Shows the bars, or takes them away. Never takes them away from somebody
    /// who cannot see that a tap would bring them back.
    func toggleBars(isVoiceOverRunning: Bool = UIAccessibility.isVoiceOverRunning) {
        guard isOpen, !isVoiceOverRunning || !showsBars else { return }
        withAnimation(.easeInOut(duration: Self.barsDuration)) { showsBars.toggle() }
    }

    /// Asks for the photograph `offset` pages along, from a keyboard.
    func turn(by offset: Int) {
        guard isOpen else { return }
        step = Step(offset: offset, number: (step?.number ?? 0) + 1)
    }

    private static let barsDuration = 0.2
}

/// What puts a gallery on screen and takes it off again.
protocol PhotoGalleryStaging: AnyObject {
    func rise(from source: PhotoGallerySource)
    func fall(from source: PhotoGallerySource, _ ending: PhotoGallery.Ending)
}
