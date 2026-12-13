//
//  WalkShareLayout.swift
//  OpenHikes
//
//  What a walk's share card is arranged as: its shape, where its boxes sit,
//  how big they are, which are shown and what they look like.
//
//  Positions are fractions of the card rather than points, so one layout
//  draws the same on the editor's screen, at the export's pixel size, and on
//  the next device the hiker opens the card on. Each shape keeps its own
//  arrangement, because boxes that sit well on a story's tall card overlap on
//  a square. The layout is remembered between cards
//  (`SettingsKey.walkShareLayout`): a hiker who likes the figures top-left
//  wants them there on the next walk too.
//
//  The rules that keep the boxes on the card, and line them up as they are
//  dragged, are in `WalkShareLayout+Placement.swift`.
//

import CoreGraphics
import Foundation

/// The boxes the hiker can move.
nonisolated enum WalkShareWidget: String, CaseIterable, Codable, Sendable {
    case elevation = "elevation"
    case route = "route"
    case stats = "stats"

    /// Back to front: the figures are drawn last, over a line they overlap.
    static let drawOrder: [Self] = [.route, .elevation, .stats]
    /// The order the editor's menu lists them in, by how much of the card
    /// each is.
    static let menuOrder: [Self] = [.stats, .route, .elevation]
}

/// Where one box sits and how big it is.
nonisolated struct WalkShareWidgetPlacement: Codable, Equatable, Sendable {
    /// The box's centre, as a fraction of the card's width and height. A box
    /// held against a margin stores 0 or 1 on that axis, which no box can
    /// reach, and is drawn pulled back to the margin at whatever size it is
    /// then — see ``WalkShareLayout/clampedCenter(_:boxSize:canvas:)``.
    var center: CGPoint
    /// 1 is the box's natural size.
    var scale: Double

    static let scaleRange: ClosedRange<Double> = 0.6...2.2
}

/// A box drawn on a frosted, rounded backing, or straight onto the picture.
nonisolated enum WalkShareBoxStyle: String, CaseIterable, Codable, Sendable {
    case bare = "bare"
    case card = "card"
}

/// The colour the route and the elevation profile are drawn in.
nonisolated enum WalkShareLineColor: String, CaseIterable, Codable, Sendable {
    /// For a picture too bright for white: snow, or a pale sky.
    case black = "black"
    /// The hike's own tint, the colour it is drawn in on the map.
    case trail = "trail"
    case white = "white"

    /// The order the editor's swatches stand in.
    static let pickerOrder: [Self] = [.white, .trail, .black]

    /// What the editor's swatch is called.
    var label: LocalizedStringResource {
        switch self {
        case .trail: "Trail"
        // Keys of their own for the "White" and "Black" that a waymark's
        // colour also reads, because French and Spanish agree those with the
        // word for a waymark, in lower case (« balisage blanc », «marca
        // blanca»), and an option standing on its own begins with a capital.
        case .white: LocalizedStringResource("share.lineColor.white", defaultValue: "White")
        case .black: LocalizedStringResource("share.lineColor.black", defaultValue: "Black")
        }
    }
}

/// Where the three boxes sit on a card of one shape.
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

    /// The figures along the bottom, held against the left margin, and the
    /// route in the top right corner: the two places a photograph's subject
    /// is least often in. The profile, for a hiker who switches it on, takes
    /// the top left.
    ///
    /// Each is stored against its margins (see
    /// ``WalkShareWidgetPlacement/center``), so the figures sit in the corner
    /// however long the trail's name is. The route is drawn smaller on a
    /// shorter card, where at full size it would reach the figures.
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
    /// ``WalkShareStat/maximumShown`` — see ``toggling(_:)``.
    var shownStats: [WalkShareStat]
    /// Whether the walk's date is printed under the trail's name.
    var showsDate: Bool
    /// The boxes the hiker has taken off the card.
    var hidden: Set<WalkShareWidget>

    /// A story, with the figures and the route straight on the picture and
    /// the profile off: the card a hiker who changes nothing sends.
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

    /// The strip along the bottom the OpenHikes wordmark keeps, as a fraction
    /// of the card's height. No box may cover it.
    static let wordmarkBand: CGFloat = 0.08

    /// The margin every box keeps from the card's edges, as a fraction of
    /// the card's width.
    static let edgeMargin: CGFloat = 0.045

    /// How close, in points, a dragged box has to come to a line it can sit
    /// on to be pulled onto it.
    static let snapDistance: CGFloat = 8

    /// The boxes as the card's shape now has them.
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

    var stats: WalkShareWidgetPlacement {
        get { arrangement.stats }
        set { arrangement.stats = newValue }
    }

    var route: WalkShareWidgetPlacement {
        get { arrangement.route }
        set { arrangement.route = newValue }
    }

    var elevation: WalkShareWidgetPlacement {
        get { arrangement.elevation }
        set { arrangement.elevation = newValue }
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

    /// `stat` switched on or off. Switching on a fifth, or off the last, is
    /// refused rather than quietly dropping another: the menu disables both,
    /// and this is what makes that the rule rather than the menu's opinion.
    func toggling(_ stat: WalkShareStat) -> Self {
        var copy = self
        if let index = shownStats.firstIndex(of: stat) {
            guard shownStats.count > 1 else { return self }
            copy.shownStats.remove(at: index)
        } else {
            guard shownStats.count < WalkShareStat.maximumShown else { return self }
            // Kept in the menu's order rather than the order of the taps, so
            // the box reads the same way however it was built.
            copy.shownStats = WalkShareStat.menuOrder.filter { $0 == stat || shownStats.contains($0) }
        }
        return copy
    }

    /// The standard layout in this one's shape: what *Reset Layout* puts
    /// back. The shape is where the picture is going, which is not something
    /// an arrangement gone wrong calls into question.
    var reset: Self {
        var fresh = Self.standard
        fresh.format = format
        return fresh
    }
}

// MARK: - Remembered between cards

extension WalkShareLayout {
    /// The layout the last card was shared with, or ``standard`` when there
    /// is none or it cannot be read — a layout is a convenience, and one that
    /// fails to decode is worth less than starting over. That is also what a
    /// layout an earlier build wrote reads as: it was arranged on a card the
    /// shape of that device's screen, with the figures in another form.
    nonisolated static func remembered(in defaults: UserDefaults) -> Self {
        stored(in: defaults) ?? .standard
    }

    /// Whether a layout this build can read has been remembered here: false
    /// until the hiker first changes something on a card.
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
