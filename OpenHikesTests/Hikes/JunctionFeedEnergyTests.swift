//
//  JunctionFeedEnergyTests.swift
//  OpenHikesTests
//
//  When the junction warnings' feed changes what it asks of the GPS. The step
//  is held without the feed, whose start opens a background session.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Junction feed energy")
struct JunctionFeedEnergyTests {
    /// What the feed sets at its start and then at each fix, `nil` where it
    /// sets nothing.
    private func profilesSet(under states: [PowerState]) -> [RecordingEnergyProfile?] {
        var applied: RecordingEnergyProfile?
        return states.map { power in
            let profile = SystemJunctionLocationFeed.profileToApply(over: applied, power: power)
            applied = profile ?? applied
            return profile
        }
    }

    @Test(
        "Low Power Mode or a hot phone lowers a running feed once, and gives the accuracy back once it passes",
        arguments: [PowerState(isLowPowerModeEnabled: true), PowerState(thermalState: .serious)]
    )
    func followsThePowerStateBothWays(asksForLess: PowerState) {
        let nominal = PowerState()
        let lowered = RecordingEnergyPolicy.profile(for: .init(
            isLowPowerModeEnabled: asksForLess.isLowPowerModeEnabled,
            thermalState: asksForLess.thermalState
        ))
        #expect(lowered.desiredAccuracy == RecordingEnergyPolicy.conservingAccuracy)

        #expect(
            profilesSet(under: [nominal, nominal, asksForLess, asksForLess, nominal, nominal])
                == [.precise, nil, lowered, nil, .precise, nil]
        )
        #expect(
            profilesSet(under: [asksForLess, asksForLess, nominal]) == [lowered, nil, .precise],
            "a walk begun conserving is given the accuracy back too"
        )
    }

    @Test("A phone that is hot and in Low Power Mode is set once, whichever of the two passes first")
    func onlyAnotherGPSSettingCounts() {
        let lowPower = PowerState(isLowPowerModeEnabled: true)
        let both = PowerState(isLowPowerModeEnabled: true, thermalState: .serious)
        let hot = PowerState(thermalState: .serious)

        let set = profilesSet(under: [lowPower, both, hot, both, lowPower])

        #expect(set.map { $0 != nil } == [true, false, false, false, false])
    }
}
