//
//  RouteEditRecordTests.swift
//  OpenHikesTests
//
//  The JSON of the pauses a hike's cuts take off its ends, which its edit
//  record keeps on devices and in iCloud: a number, spelled out here as a
//  released build wrote it.
//

import Foundation
@testable import OpenHikes
import OpenHikesData
import Testing

@Suite("Route edit record")
struct RouteEditRecordTests {
    private static let cut = 12.5...340.25

    /// What the pauses are, and the end of the record a released build wrote
    /// for them. The last has a bit no build gives a meaning, which is kept.
    private static let written: [(pauses: RouteTrim.EndPauses?, ending: String)] = [
        (nil, ""),
        ([], #","trimEndPauses":0"#),
        (.start, #","trimEndPauses":1"#),
        (.end, #","trimEndPauses":2"#),
        ([.start, .end], #","trimEndPauses":3"#),
        ([.start, RouteTrim.EndPauses(rawValue: 4)], #","trimEndPauses":5"#),
    ]

    @Test("the pauses the cuts take off are the record a released build wrote, both ways")
    func theRecordIsWrittenAsItWas() throws {
        let steps = #""steps":{"made":[{"trim":{"_0":[12.5,340.25],"endPauses":2}},{"reverse":{}}]}"#
        for (pauses, ending) in Self.written {
            let record = "{" + steps + #","trim":[12.5,340.25]"# + ending + "}"
            var edit = RouteEdit()
            edit.trim = Self.cut
            edit.trimEndPauses = pauses
            edit.routeSteps = [.trim(Self.cut, endPauses: .end), .reverse]
            let encoder = RouteEdit.encoder()
            encoder.outputFormatting = .sortedKeys

            #expect(try String(bytes: encoder.encode(edit), encoding: .utf8) == record)
            let read = try RouteEdit.decoder().decode(RouteEdit.self, from: Data(record.utf8))
            #expect(read == edit)
            #expect(read.endPausesTakenOff == pauses ?? [])
        }
    }

    @Test("cuts that take no pause off keep no number for it")
    func noPausesKeepNoKey() {
        var edit = RouteEdit()
        edit.endPausesTakenOff = .end
        #expect(edit.trimEndPauses == .end)
        edit.endPausesTakenOff = []
        #expect(edit.trimEndPauses == nil)
    }
}
