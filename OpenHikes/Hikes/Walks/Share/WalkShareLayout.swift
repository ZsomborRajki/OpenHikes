//
//  WalkShareLayout.swift
//  OpenHikes
//
//  What a walk's share card is arranged as: its shape, where its boxes sit,
//  how big they are, which are shown and what they look like. It is
//  remembered between cards (`SettingsKey.walkShareLayout`).
//
//  Positions are fractions of the card, so one layout draws the same at any
//  size. Each shape keeps its own arrangement, because boxes that sit well on
//  a tall card overlap on a square.
//

import CoreGraphics
import Foundation

nonisolated enum WalkShareWidget: String, CaseIterable, Codable, Sendable {
    case elevation = "elevation"
    case route = "route"
    case stats = "stats"

    /// Back to front: the figures last, over a line they overlap.
    static let drawOrder: [Self] = [.route, .elevation, .stats]
    static let menuOrder: [Self] = [.stats, .route, .elevation]
}

nonisolated struct WalkShareWidgetPlacement: Codable, Equatable, Sendable {
    /// As a fraction of the card's width and height. A box held against a
    /// margin stores 0 or 1 on that axis, and is drawn pulled back to the
    /// margin: see ``WalkShareLayout/clampedCenter(_:boxSize:canvas:)``.
    var center: CGPoint
    /// 1 is the box's natural size.
    var scale: Double

    static let scaleRange: ClosedRange<Double> = 0.6...2.2
}

nonisolated enum WalkShareBoxStyle: String, CaseIterable, Codable, Sendable {
    case bare = "bare"
    case card = "card"
}

/// The color the route and the elevation profile are drawn in.
nonisolated enum WalkShareLineColor: String, CaseIterable, Codable, Sendable {
    /// For a picture too bright for white.
    case black = "black"
    /// The hike's own tint.
    case trail = "trail"
    case white = "white"

    static let pickerOrder: [Self] = [.white, .trail, .black]

    var label: LocalizedStringResource {
        switch self {
        case .trail: "Trail"
        // Keys of their own, because French and Spanish inflect a waymark's
        // "White" and "Black", in lower case, and an option standing alone
        // begins with a capital.
        case .white: LocalizedStringResource("share.lineColor.white", defaultValue: "White")
        case .black: LocalizedStringResource("share.lineColor.black", defaultValue: "Black")
        }
    }
}

nonisolated struct WalkShareArrangement: Codable, Equatable, Sendable {
    var stats: WalkShareWidgetPlacement
    var route: WalkShareWidgetPlacement
    var elevation: WalkShareWidgetPlacement

    subscript(widget: WalkShareWidget) -> WalkShareWidgetPlacement {
        get {
            switch widget {
            case .stats: stats
            case .route: route
            case .elevation: elevation
            }
        }
        set {
            switch widget {
            case .stats: stats = newValue
            case .route: route = newValue
            case .elevation: elevation = newValue
            }
        }
    }

    /// The figures along the bottom left and the route in the top right corner:
    /// the two places a photograph's subject is least often in. The route is
    /// smaller on a shorter card, where at full size it would reach the
    /// figures.
    static func standard(for format: WalkShareFormat) -> Self {
        let routeScale: Double = switch format {
        case .story: 1
        case .portrait: portraitRouteScale
        case .square: squareRouteScale
        }
        return Self(
            stats: WalkShareWidgetPlacement(center: CGPoint(x: 0, y: 1), scale: 1),
            route: WalkShareWidgetPlacement(center: CGPoint(x: 1, y: 0), scale: routeScale),
            elevation: WalkShareWidgetPlacement(center: .zero, scale: 1)
        )
    }

    private static let portraitRouteScale = 0.9
    private static let squareRouteScale = 0.8
}

nonisolated struct WalkShareLayout: Codable, Equatable, Sendable {
    var format: WalkShareFormat
    var story: WalkShareArrangement
    var portrait: WalkShareArrangement
    var square: WalkShareArrangement
    var statsStyle: WalkShareBoxStyle
    var routeStyle: WalkShareBoxStyle
    var elevationStyle: WalkShareBoxStyle
    var lineColor: WalkShareLineColor
    /// In the order the box prints them. Never empty, never past
    /// ``WalkShareStat/maximumShown``: see ``toggling(_:)``.
    var shownStats: [WalkShareStat]
    var showsDate: Bool
    var hidden: Set<WalkShareWidget>

    /// The card a hiker who changes nothing sends.
    static let standard = Self(
        format: .story,
        story: .standard(for: .story),
        portrait: .standard(for: .portrait),
        square: .standard(for: .square),
        statsStyle: .bare,
        routeStyle: .bare,
        elevationStyle: .bare,
        lineColor: .white,
        shownStats: WalkShareStat.defaultShown,
        showsDate: true,
        hidden: [.elevation]
    )

    /// The strip along the bottom the wordmark keeps, as a fraction of the
    /// card's height. No box may cover it.
    static let wordmarkBand: CGFloat = 0.08

    /// The margin every box keeps, as a fraction of the card's width.
    static let edgeMargin: CGFloat = 0.045

    /// How close, in points, a dragged box has to come to a line to be pulled
    /// onto it.
    static let snapDistance: CGFloat = 8

    var arrangement: WalkShareArrangement {
        get {
            switch format {
            case .story: story
            case .portrait: portrait
            case .square: square
            }
        }
        set {
            switch format {
            case .story: story = newValue
            case .portrait: portrait = newValue
            case .square: square = newValue
            }
        }
    }

    subscript(widget: WalkShareWidget) -> WalkShareWidgetPlacement {
        get { arrangement[widget] }
        set { arrangement[widget] = newValue }
    }

    func style(of widget: WalkShareWidget) -> WalkShareBoxStyle {
        switch widget {
        case .stats: statsStyle
        case .route: routeStyle
        case .elevation: elevationStyle
        }
    }

    /// `stat` switched on or off. One past the most the box holds, or the last
    /// one off, is refused rather than quietly dropping another.
    func toggling(_ stat: WalkShareStat) -> Self {
        var copy = self
        if let index = shownStats.firstIndex(of: stat) {
            guard shownStats.count > 1 else { return self }
            copy.shownStats.remove(at: index)
        } else {
            guard shownStats.count < WalkShareStat.maximumShown else { return self }
            // In the menu's order rather than the order of the taps.
            copy.shownStats = WalkShareStat.menuOrder.filter { $0 == stat || shownStats.contains($0) }
        }
        return copy
    }

    /// The standard layout in this one's shape, which is where the picture is
    /// going and no part of an arrangement gone wrong.
    var reset: Self {
        var fresh = Self.standard
        fresh.format = format
        return fresh
    }
}

// MARK: - Remembered between cards

extension WalkShareLayout {
    /// The layout the last card was shared with, or ``standard`` when there is
    /// none or it cannot be read.
    nonisolated static func remembered(in defaults: UserDefaults) -> Self {
        stored(in: defaults) ?? .standard
    }

    /// False until the hiker first changes something on a card.
    nonisolated static func isRemembered(in defaults: UserDefaults) -> Bool {
        stored(in: defaults) != nil
    }

    nonisolated private static func stored(in defaults: UserDefaults) -> Self? {
        guard let data = defaults.data(forKey: SettingsKey.walkShareLayout),
              var layout = try? JSONDecoder().decode(Self.self, from: data)
        else { return nil }
        // A hand-edited or future value is brought back inside the rules.
        if layout.shownStats.isEmpty { layout.shownStats = WalkShareStat.defaultShown }
        layout.shownStats = Array(layout.shownStats.prefix(WalkShareStat.maximumShown))
        let range = WalkShareWidgetPlacement.scaleRange
        for format in WalkShareFormat.allCases {
            var shaped = layout
            shaped.format = format
            for widget in WalkShareWidget.allCases {
                shaped[widget].scale = min(max(shaped[widget].scale, range.lowerBound), range.upperBound)
            }
            shaped.format = layout.format
            layout = shaped
        }
        return layout
    }

    nonisolated func remember(in defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: SettingsKey.walkShareLayout)
    }
}
