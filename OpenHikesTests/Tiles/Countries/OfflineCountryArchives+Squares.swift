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
}
