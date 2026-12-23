//
//  AppIconChoiceTests.swift
//  OpenHikesTests
//
//  An icon is spelled in three places that no compiler joins: the case, its
//  icon set and the app target's build setting. One missing is silent until
//  somebody picks that icon.
//

import Foundation
@testable import OpenHikes
import Testing

@MainActor
@Suite("App icon choices")
struct AppIconChoiceTests {
    /// iPhone and iPad each have a list of their own in the built bundle.
    @Test(
        "the bundle offers exactly the icons OpenHikes Pro unlocks",
        arguments: ["CFBundleIcons", "CFBundleIcons~ipad"]
    )
    func bundleHasEveryIcon(key: String) throws {
        // `infoDictionary` is already resolved for this device, so the two
        // lists are read from the file.
        let url = try #require(Bundle.main.url(forResource: "Info", withExtension: "plist"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let icons = try #require((plist as? [String: Any])?[key] as? [String: Any], "\(key) is missing")
        let alternates = try #require(icons["CFBundleAlternateIcons"] as? [String: Any])

        #expect(Set(alternates.keys) == Set(AppIconChoice.proIcons.map(\.rawValue)))
        let primary = try #require(icons["CFBundlePrimaryIcon"] as? [String: Any])
        #expect(primary["CFBundleIconName"] as? String == AppIconChoice.standard.rawValue)
    }

    /// The system keeps these names for a hiker's chosen icon.
    @Test("the names the system keeps do not change")
    func namesAreStable() {
        #expect(Set(AppIconChoice.allCases.map(\.rawValue)) == [
            "AppIcon",
            "AppIconAlpenglow",
            "AppIconContours",
            "AppIconPixelHiker",
            "AppIconStarTrails",
            "AppIconSynthwave",
            "AppIconTrailMap",
        ])
    }

    @Test("an icon is read back from the name the system gives", arguments: AppIconChoice.allCases)
    func readsBack(icon: AppIconChoice) {
        #expect(AppIconChoice(alternateIconName: icon.alternateIconName) == icon)
    }

    @Test("a name this build does not know is the standard icon")
    func unknownNameIsStandard() {
        #expect(AppIconChoice(alternateIconName: "AppIconRetired") == .standard)
    }

    @Test("only the standard icon is everybody's")
    func onlyStandardIsFree() {
        #expect(AppIconChoice.allCases.filter { !$0.needsPro } == [.standard])
        #expect(Set(AppIconChoice.proIcons) == Set(AppIconChoice.allCases).subtracting([.standard]))
        #expect(AppIconChoice.standard.alternateIconName == nil)
    }
}
