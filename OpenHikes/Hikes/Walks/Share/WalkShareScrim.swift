//
//  WalkShareScrim.swift
//  OpenHikes
//
//  The darkening under the share card's figures when they are drawn straight
//  onto the picture: a gradient from the card's top or bottom edge when the
//  figures are near one, faded to nothing a little past them, and a band
//  across the card behind figures that are near neither.
//
//  It is at its darkest across the whole of the figures, and fades only
//  outside them. A ramp that ran through the box left the name at the top
//  of it on a fifth of the darkness, grey on white over snow or a pale sky
//  (about 1.7:1). At its darkest it brings even white to
//  ``WalkShareMetrics/legibleGround``.
//
//  It replaces a shadow under each letter, which could not carry white text
//  over a pale sky, and the grey slab the figures used to stand on. It is
//  part of the card, drawn by the one canvas, so the export has it exactly
//  as the editor shows it.
//

import CoreGraphics
import SwiftUI

nonisolated struct WalkShareScrim: Equatable, Sendable {
    enum Edge: Sendable {
        /// Darkest along the card's bottom edge.
        case bottom
        /// Along neither edge: a band across the card, darkest behind the
        /// figures and gone above and below them.
        case middle
        /// Darkest along the card's top edge.
        case top
    }

    /// Where it is darkest.
    let edge: Edge
    /// The band it covers, in the card's points: the card's full width, and
    /// as tall as it takes to fade to nothing past the figures.
    let band: CGRect
    /// The figures, in the card's points: where it is darkest throughout.
    let figures: CGRect

    /// How far past the figures it reaches before it is gone, as a share of
    /// their height.
    static let feather: CGFloat = 0.9
    /// How dark it is where it is darkest: dark enough for white figures
    /// on white.
    static let strength: CGFloat = 1 - WalkShareMetrics.legibleGround
    /// How near an edge of the card the figures have to be, as a share of
    /// the card's height, for the darkening to come from that edge.
    static let reach: CGFloat = 0.2

    /// The scrim for figures drawn at `box`, in the card's points.
    ///
    /// From the bottom edge for figures near the bottom, from the top for
    /// figures near the top. Figures in the middle of the picture get a band
    /// of their own: a gradient from an edge would have to darken half the
    /// photograph to reach them.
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

/// The scrim drawn on a card of `size` points, or nothing where no figures
/// ask for one.
struct WalkShareScrimLayer: View {
    let scrim: WalkShareScrim?
    let size: CGSize

    /// Eased rather than a straight ramp, which shows its far end as a line
    /// across a plain sky. From where it is clear to where it is darkest,
    /// which is where the figures begin. The two points between clear and
    /// darkest: where along the way each is, and how much of the darkness it
    /// has.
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

    /// The gradient's stops from the band's top to its bottom: the ramp up
    /// over the band above the figures, darkest across them, and the ramp
    /// down over the band below. A scrim from an edge is darkest from that
    /// edge to the figures too.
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
