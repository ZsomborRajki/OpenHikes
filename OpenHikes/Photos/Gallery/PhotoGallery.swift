//
//  PhotoGallery.swift
//  OpenHikes
//
//  The full-screen gallery every photograph in the app opens in: the hiker's
//  own, a shared hike's, and one from Wikimedia Commons. The picture flies out
//  of the tile it was touched in and back into it, and nothing underneath
//  moves.
//
//  **A window of its own** and not a cover over the sheet. A cover would be
//  presented by the map sheet's contents, which are built twice, once in the
//  sheet and once in the panel a turned phone gets (`MapSidePanel`): one went
//  with the contents it was presented from, and one that came back took no
//  touches.
//
//  What is on screen is ``PhotoGalleryStageController``'s, behind
//  ``PhotoGalleryStaging``, so a suite opens a gallery without a window.
//

import Observation
import SwiftUI

@Observable
final class PhotoGallery {
    nonisolated enum Ending: Equatable, Sendable {
        /// Back into its tile, or by a fade where it has none in sight.
        case returning
        /// By a fade: a photograph flying into a strip would draw the eye to
        /// the sheet just as the map moves.
        case revealingTheMap
        /// By a fade, because the photograph is deleted or hidden, and flown
        /// back into its tile it would seem to be still there.
        case withItsPhotograph
        /// At once, for something that has to be seen instead: a screen a link
        /// opens, or a question about the walk under way.
        case givingWay
    }

    /// A press of an arrow key, numbered so that the same arrow twice is two.
    nonisolated struct Step: Equatable, Sendable {
        let offset: Int
        let number: Int
    }

    @ObservationIgnored let sources = PhotoGallerySources()
    @ObservationIgnored let pages = PhotoGalleryPages()

    /// The photograph on screen, or `nil` while no gallery is open.
    private(set) var page: PhotoGallerySource?
    private(set) var showsBars = true
    private(set) var step: Step?
    /// How many times *Show on Map* has been pressed, for a card with a detent
    /// of its own, which only it can lower.
    private(set) var mapRequests = 0

    @ObservationIgnored private let makeStage: (PhotoGallery, AnyView) -> (any PhotoGalleryStaging)?
    @ObservationIgnored private var stage: (any PhotoGalleryStaging)?

    /// - Parameter makeStage: What puts a gallery on screen: nothing by
    ///   default, for suites and previews.
    init(makeStage: @escaping (PhotoGallery, AnyView) -> (any PhotoGalleryStaging)? = { _, _ in nil }) {
        self.makeStage = makeStage
    }

    static func live() -> PhotoGallery {
        PhotoGallery { PhotoGalleryStageController(gallery: $0, content: $1) }
    }

    var isOpen: Bool { page != nil }

    /// Does nothing while one is open, so a second tap that lands before the
    /// first is drawn opens nothing more.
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

    /// Never hides them under VoiceOver, where nobody sees that a tap would
    /// bring them back.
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

protocol PhotoGalleryStaging: AnyObject {
    func rise(from source: PhotoGallerySource)
    func fall(from source: PhotoGallerySource, _ ending: PhotoGallery.Ending)
}
