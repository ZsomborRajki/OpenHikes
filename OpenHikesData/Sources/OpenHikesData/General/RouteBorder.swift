//
//  RouteBorder.swift
//  OpenHikesData
//
//  The outline a hike's line can carry in a colour of its own, around every
//  mark the line pattern makes. The geometry lives here because the map and the
//  pattern picker's swatches both draw it.
//
//  Drawn *under* the marks as a wider copy of them: the line again, wider, each
//  dash lengthened to match, with the line's own stroke cleared out of it so
//  that a translucent line shows the map and not the border, and each chevron
//  stroked again, wider.
//
//  Never a ring traced round the line's outline: Core Graphics took five
//  seconds a tile to build that for a 10,000-point route seen whole.
//

import CoreGraphics
import Foundation

nonisolated public enum RouteBorder {
    /// How far the border reaches past each edge of a line `lineWidth` wide, in
    /// that width's units: a third of the width, and never under a point, below
    /// which it stops reading as a border.
    public static func width(forLineWidth lineWidth: Double) -> Double {
        max(lineWidth / widthDivisor, minimumWidth)
    }

    /// What a hike that has never had a border picked stores: no colour, which
    /// the app draws in the map's own border, opaque black over a light map and
    /// white over a dark one.
    ///
    /// Empty rather than a transparent colour, because the picker can hand back
    /// every one of those, and ``pickedHex(_:over:)`` has to tell a first pick
    /// apart.
    ///
    /// ``Hike/routeBorderHex`` repeats this literal, because a mirrored
    /// column's default has to be written inline.
    public static let noneHex = ""

    /// What to store when the picker hands back `picked` over a border that is
    /// currently `current`, both as ``Color/hexRGBA`` writes them.
    ///
    /// The picker keeps its opacity when a colour is chosen, and a border
    /// starts at none, so a first pick would arrive transparent and the tap
    /// look ignored. A colour picked while the border is invisible therefore
    /// comes in opaque: any colour onto a hike that never had one, and a
    /// *different* colour onto one faded out. The same colour at zero opacity
    /// is left alone, because that is how a border is removed.
    public static func pickedHex(_ picked: String, over current: String) -> String {
        guard picked.count == hexLength, picked.hasSuffix(transparentAlpha) else { return picked }
        let firstPick = current == noneHex
        let newColorOverFaded = current.count == hexLength && current.hasSuffix(transparentAlpha)
            && picked.prefix(rgbPrefixLength) != current.prefix(rgbPrefixLength)
        guard firstPick || newColorOverFaded else { return picked }
        return picked.prefix(rgbPrefixLength) + opaqueAlpha
    }

    /// The dash pattern for the border's wider copy of a line dashed `dashes`,
    /// with `cap` at each end.
    ///
    /// A round cap already grows with the stroke. A butt cap does not, so each
    /// dash is lengthened by the border at both ends, its gap shortened to keep
    /// the period, and the pattern started a border early, which is what
    /// `phase` is.
    public static func dashes(
        outlining dashes: [Double],
        cap: CGLineCap,
        borderWidth: Double
    ) -> (lengths: [Double], phase: Double) {
        guard cap == .butt, dashes.count == 2 else { return (dashes, 0) }
        let reach = borderWidth * 2
        // A gap narrower than the border would close, and Core Graphics must
        // not be handed a zero or negative length.
        return ([dashes[0] + reach, max(dashes[1] - reach, minimumGap)], borderWidth)
    }

    /// "#RRGGBBAA", and the "#RRGGBB" in front of its alpha.
    private static let hexLength = 9
    private static let rgbPrefixLength = 7
    private static let transparentAlpha = "00"
    private static let opaqueAlpha = "FF"
    private static let widthDivisor: Double = 3
    private static let minimumWidth: Double = 1
    private static let minimumGap: Double = 0.1
}
