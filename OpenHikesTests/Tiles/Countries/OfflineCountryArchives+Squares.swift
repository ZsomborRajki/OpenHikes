//
//  OfflineCountryArchives+Squares.swift
//  OpenHikesTests
//
//  What the downloaded-country suites ask an area's files for, a set at a
//  time.
//

import Foundation
@testable import OpenHikes

nonisolated extension OfflineCountryArchives {
    func placeSquares(named names: [String]) -> [String: Data] {
        squares(named: names, of: .places)
    }

    func trailCells(named names: [String]) -> [String: Data] {
        squares(named: names, of: .trails)
    }

    func elevationSquares(_ squares: [ElevationSquare]) -> [ElevationSquare: Data] {
        let found = self.squares(named: squares.map(ElevationSquareGrid.recordName(for:)), of: .elevation)
        return squares.reduce(into: [:]) { held, square in
            held[square] = found[ElevationSquareGrid.recordName(for: square)]
        }
    }

    func trailGraphSquare(named name: String) -> Data? {
        squares(named: [name], of: .routing)[name]
    }
}
