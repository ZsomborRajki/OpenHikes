//
//  SidePanelFit.swift
//  OpenHikes
//
//  How tall ``MapSidePanel`` stands where its window has height to spare: as
//  tall as the screen on top of the sheet's stack needs, from the top edge.
//
//  A navigation stack takes whatever height it is offered, so the screens say
//  what they need, in three figures added up here:
//
//  - the bars the stack draws around the screen, from `sidePanelScreen(depth:)`
//  - what the screen draws beside its scroll view, from `fitsSidePanel()`
//  - what that scroll view has to scroll, from `fitsSidePanel()` too
//
//  **None of them may move when the panel does.** A scroll view's overflow plus
//  the panel's height would be the plain measure, and both follow the panel and
//  arrive apart, so every correction would call for another.
//
//  The keyboard is in none of them, because the panel is laid out inside the
//  safe area, the keyboard's included.
//
//  The screen on top is asked, by its depth in the stack. A screen pushed over
//  keeps what it asked for, because it will not say it again when it is
//  uncovered. While a new screen has not asked yet, the panel keeps its height.

import SwiftUI

@Observable
final class SidePanelFit {
    /// Nonisolated for the reason ``LocationManager``'s is.
    nonisolated deinit { /* intentionally empty */ }

    /// The coordinate space each of the sheet's screens is laid out in, which its
    /// scroll view measures itself against.
    ///
    /// `nonisolated` because `onGeometryChange`'s transform reads it, a `@Sendable`
    /// closure that Swift 6.3, which CodeQL builds with, holds to that.
    nonisolated static let screenSpace = "side-panel-screen"

    /// How tall the panel stands, or `nil` for the whole height of its window. The
    /// one thing here a view reads, and ``MapSidePanel`` is the view.
    private(set) var height: CGFloat?

    /// Whether the window has height to spare, which a compact one has not.
    /// Written by ``SheetLayoutReader``.
    ///
    /// What the screens asked for is kept while this is off: the same screens can
    /// be back in the same panel when it comes on, and they will not ask twice.
    var fitsContent: Bool {
        get { storedFitsContent }
        set {
            guard newValue != storedFitsContent else { return }
            storedFitsContent = newValue
            settle()
        }
    }

    private struct Content {
        let screen: Int
        let height: CGFloat
    }

    @ObservationIgnored private var storedFitsContent = false
    @ObservationIgnored private var bars: [Int: CGFloat] = [:]
    @ObservationIgnored private var contents: [Int: Content] = [:]
    @ObservationIgnored private var depth = 0
    @ObservationIgnored private var lastScreen = 0
    /// Whether the panel has stood at a fitted height since it was put up, from
    /// when a change to it is animated.
    @ObservationIgnored private var hasFitted = false

    /// A name for one screen's scroll view, newer than every name before it. Two
    /// screens can stand at one depth for a moment, when one replaces the other in
    /// place, and the newer one's word is kept.
    func nameScreen() -> Int {
        lastScreen += 1
        return lastScreen
    }

    /// The height of the bars around the screen at `depth`: its safe area, top and
    /// bottom. Reported again as a push finishes, when the bar grows.
    func report(bars height: CGFloat, atDepth depth: Int) {
        guard bars[depth] != height else { return }
        bars[depth] = height
        settle()
    }

    /// The height the screen at `depth` needs inside those bars. Ignored from a
    /// screen on its way off: one older than the one already heard from at that
    /// depth, or one deeper than the stack goes.
    func report(content height: CGFloat, from screen: Int, atDepth depth: Int) {
        guard depth <= self.depth else { return }
        if let heard = contents[depth] {
            guard screen >= heard.screen else { return }
            guard screen != heard.screen || height != heard.height else { return }
        }
        contents[depth] = Content(screen: screen, height: height)
        settle()
    }

    /// The sheet's stack changed: `depth` screens are pushed, and the first `kept`
    /// of them were there before. What any other screen asked for is dropped, or
    /// the next one at its depth would open at the old one's height.
    func show(depth: Int, keeping kept: Int) {
        self.depth = depth
        bars = bars.filter { $0.key <= kept }
        contents = contents.filter { $0.key <= kept }
        settle()
    }

    /// The panel was taken down. The screens are built anew in the next one, and
    /// each says again what it needs.
    func forget() {
        bars = [:]
        contents = [:]
        hasFitted = false
        if height != nil { height = nil }
    }

    /// Works ``height`` out again, and publishes it if it moved. Animated, except
    /// for the first: a panel is put up at the window's height only because nothing
    /// has been measured yet.
    private func settle() {
        let fitted: CGFloat?
        if !storedFitsContent {
            fitted = nil
        } else if let around = bars[depth], let content = contents[depth] {
            fitted = max((around + content.height).rounded(.up), MapSidePanelLayout.minimumHeight)
        } else {
            // The screen on top has not been laid out yet.
            return
        }
        guard fitted != height else { return }
        if hasFitted {
            withAnimation(.snappy) { height = fitted }
        } else {
            height = fitted
        }
        if fitted != nil { hasFitted = true }
    }
}
