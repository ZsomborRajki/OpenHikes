//
//  BackgroundTrackingWarningsTests.swift
//  OpenHikesTests
//
//  The background-tracking switch can be on while the system will not let
//  the feature run, for two reasons that are put right in two different
//  places. *Open Settings* reaches one of them, and is drawn with
//  `needsAlwaysAccess`. Offered under the other, it sends a hiker to a switch
//  that is grayed out.
//

@testable import OpenHikes
import Testing
import UIKit

@Suite("Background tracking: what is said when the system will not let it run")
struct BackgroundTrackingWarningsTests {
    @Test("with the switch off there is nothing to say, whatever the system allows", arguments: [
        UIBackgroundRefreshStatus.available, .denied, .restricted,
    ])
    func switchOff(status: UIBackgroundRefreshStatus) {
        let warnings = BackgroundTrackingWarnings(isEnabled: false, hasAlwaysAccess: false, refreshStatus: status)
        #expect(!warnings.needsAlwaysAccess)
        #expect(warnings.refresh == nil)
    }

    @Test("with everything granted there is nothing to say")
    func everythingGranted() {
        let warnings = BackgroundTrackingWarnings(isEnabled: true, hasAlwaysAccess: true, refreshStatus: .available)
        #expect(!warnings.needsAlwaysAccess)
        #expect(warnings.refresh == nil)
    }

    @Test("without Always access that is said")
    func needsAlwaysAccess() {
        let warnings = BackgroundTrackingWarnings(isEnabled: true, hasAlwaysAccess: false, refreshStatus: .available)
        #expect(warnings.needsAlwaysAccess)
        #expect(warnings.refresh == nil)
    }

    /// Always access granted, Background App Refresh off for the whole device.
    /// The app's own page of Settings cannot turn it on.
    @Test("Background App Refresh turned off is said, with no link to a page that cannot turn it on")
    func refreshOff() {
        let warnings = BackgroundTrackingWarnings(isEnabled: true, hasAlwaysAccess: true, refreshStatus: .denied)
        #expect(!warnings.needsAlwaysAccess)
        #expect(warnings.refresh == .off)
    }

    @Test("a restriction is said as one, with nothing offered that the hiker cannot change")
    func refreshRestricted() {
        let warnings = BackgroundTrackingWarnings(isEnabled: true, hasAlwaysAccess: true, refreshStatus: .restricted)
        #expect(!warnings.needsAlwaysAccess)
        #expect(warnings.refresh == .restricted)
    }

    @Test("both wrong at once: both are said")
    func bothAtOnce() {
        let warnings = BackgroundTrackingWarnings(isEnabled: true, hasAlwaysAccess: false, refreshStatus: .denied)
        #expect(warnings.needsAlwaysAccess)
        #expect(warnings.refresh == .off)
    }
}
