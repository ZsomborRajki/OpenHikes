//
//  WalkShareScrim.swift
//  OpenHikes
//
//  The darkening under the share card's figures when they are drawn straight
//  onto the picture. It is at its darkest across the whole of the figures and
//  fades only outside them: a ramp that ran through the box would leave the
//  name at its top at about 1.7:1 over snow. At its darkest it brings even
//  white to ``WalkShareMetrics/legibleGround``.
//

import CoreGraphics
import SwiftUI

nonisolated struct WalkShareScrim: Equatable, Sendable {
    enum Edge: Sendable {
        case bottom
        /// A band across the card, gone above and below the figures.
        case middle
        case top
    }

    /// Where it is darkest.
    let edge: Edge
    /// The band it covers, in the card's points.
    let band: CGRect
    /// In the card's points: where it is darkest throughout.
    let figures: CGRect

    /// How far past the figures it reaches, as a share of their height.
    static let feather: CGFloat = 0.9
    /// Dark enough for white figures on white.
    static let strength: CGFloat = 1 - WalkShareMetrics.legibleGround
    /// How near an edge of the card the figures have to be, as a share of its
    /// height, for the darkening to come from that edge.
    static let reach: CGFloat = 0.2

    /// The scrim for figures drawn at `box`, in the card's points. Figures in
    /// the middle get a band of their own: a gradient from an edge would have
    /// to darken half the photograph to reach them.
    init(under box: CGRect, on canvas: CGSize) {
        figures = box
        let fade = box.height * Self.feather
        let above = max(0, box.minY - fade)
        let below = min(canvas.height, box.maxY + fade)
        if canvas.height - box.maxY <= canvas.height * Self.reach {
            edge = .bottom
            band = CGRect(x: 0, y: above, width: canvas.width, height: canvas.height - above)
        } else if box.minY <= canvas.height * Self.reach {
            edge = .top
            band = CGRect(x: 0, y: 0, width: canvas.width, height: below)
        } else {
            edge = .middle
            band = CGRect(x: 0, y: above, width: canvas.width, height: below - above)
        }
    }
}

struct WalkShareScrimLayer: View {
    let scrim: WalkShareScrim?
    let size: CGSize

    /// Eased, because a straight ramp shows its far end as a line across a
    /// plain sky. Each point between clear and darkest is where it is along the
    /// way and its share of the darkness.
    private static let earlyLocation: CGFloat = 0.3
    private static let earlyShare: CGFloat = 0.2
    private static let lateLocation: CGFloat = 0.65
    private static let lateShare: CGFloat = 0.62
    private static let ramp: [(location: CGFloat, share: CGFloat)] = [
        (0, 0), (earlyLocation, earlyShare), (lateLocation, lateShare), (1, 1),
    ]
    var body: some View {
        if let scrim, scrim.band.height > 0 {
            LinearGradient(stops: Self.stops(for: scrim), startPoint: .top, endPoint: .bottom)
                .frame(width: scrim.band.width, height: scrim.band.height)
                .position(x: scrim.band.midX, y: scrim.band.midY)
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The gradient's stops from the band's top to its bottom: the ramp up,
    /// darkest across the figures, and the ramp down. A scrim from an edge is
    /// darkest to that edge.
    static func stops(for scrim: WalkShareScrim) -> [Gradient.Stop] {
        let band = scrim.band
        guard band.height > 0 else { return [] }
        func location(of y: CGFloat) -> CGFloat {
            min(max((y - band.minY) / band.height, 0), 1)
        }
        func stop(_ share: CGFloat, at location: CGFloat) -> Gradient.Stop {
            Gradient.Stop(color: .black.opacity(share * WalkShareScrim.strength), location: location)
        }
        let top = location(of: scrim.figures.minY)
        let bottom = location(of: scrim.figures.maxY)
        let rampUp = ramp.map { stop($0.share, at: $0.location * top) }
        let rampDown = ramp.reversed().map { stop($0.share, at: bottom + (1 - $0.location) * (1 - bottom)) }
        switch scrim.edge {
        case .bottom: return rampUp + [stop(1, at: 1)]
        case .top: return [stop(1, at: 0)] + rampDown
        case .middle: return rampUp + rampDown
        }
    }
}
