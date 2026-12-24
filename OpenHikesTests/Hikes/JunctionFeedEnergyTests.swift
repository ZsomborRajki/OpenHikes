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
}
