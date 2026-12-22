//
//  RouteStepsTests+Record.swift
//  OpenHikesDataTests
//
//  The JSON a cut kept as a step is written as, on devices and in iCloud:
//  the pauses it takes off are a number there, and what a released build
//  wrote is spelled out here as that build wrote it.
//

import Foundation
import OpenHikesData
import Testing

extension RouteStepsTests {
    private static let cut = 12.5...340.25

    /// What the pauses are, and the number a released build wrote for them.
    /// The last has a bit no build gives a meaning, which is kept.
    private static let written: [(pauses: RouteTrim.EndPauses, number: Int)] = [
        ([], 0),
        (.start, 1),
        (.end, 2),
        ([.start, .end], 3),
        ([.start, RouteTrim.EndPauses(rawValue: 4)], 5),
    ]

    @Test("a cut kept as a step is the record a released build wrote, both ways")
    func aCutIsWrittenAsItWas() throws {
        for (pauses, number) in Self.written {
            let record = #"{"trim":{"_0":[12.5,340.25],"endPauses":\#(number)}}"#
            let step = RouteStep.trim(Self.cut, endPauses: pauses)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys

            #expect(try String(bytes: encoder.encode(step), encoding: .utf8) == record)
            #expect(try JSONDecoder().decode(RouteStep.self, from: Data(record.utf8)) == step)
        }
    }
}
