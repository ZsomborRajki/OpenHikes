//
//  PrivacyManifestTests.swift
//  OpenHikesTests
//
//  What the shipping privacy manifest declares, held against what the app does.
//
//  Nothing in a build fails when `PrivacyInfo.xcprivacy` stops being true: a
//  field added to a submission, or a required-reason API reached for in a
//  refactor, does not touch it. App Store Connect's rejection arrives long
//  afterwards and names an API rather than the manifest, or it does not arrive
//  and the app ships an untrue declaration.
//
//  These cannot know whether a declaration is *right*: that argument is in the
//  manifest's own comments and in the terms. They make a silent removal loud,
//  and make anybody who adds a collected type say so here as well.
//

import Foundation
@testable import OpenHikes
import Testing

@Suite("Privacy manifest")
struct PrivacyManifestTests {
    /// The manifest as it is bundled, which is the only copy that means
    /// anything: a file in the repository that failed to be copied into the
    /// app would pass every assertion below while shipping nothing.
    private func manifest() throws -> [String: Any] {
        let url = try #require(
            Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
            "the app bundle carries no privacy manifest"
        )
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(
            from: data,
            format: nil
        )
        return try #require(plist as? [String: Any])
    }

    private func collectedTypes() throws -> [[String: Any]] {
        let entries = try manifest()["NSPrivacyCollectedDataTypes"]
        return try #require(entries as? [[String: Any]])
    }

    private func entry(for type: String) throws -> [String: Any] {
        let match = try collectedTypes().first { $0["NSPrivacyCollectedDataType"] as? String == type }
        return try #require(match, "\(type) is not declared")
    }

    /// Everything this app sends to the public database, and nothing it does
    /// not. An exact set rather than a subset: a type quietly dropped is the
    /// failure this file exists to catch, and a type quietly added is a change
    /// to what the App Store listing has to answer.
    @Test("the manifest declares exactly what sharing a hike sends")
    func everySharedTypeIsDeclared() throws {
        let declared = try collectedTypes().compactMap { $0["NSPrivacyCollectedDataType"] as? String }
        #expect(
            Set(declared) == [
                "NSPrivacyCollectedDataTypeFitness",
                "NSPrivacyCollectedDataTypeOtherUserContent",
                "NSPrivacyCollectedDataTypePhotosorVideos",
                "NSPrivacyCollectedDataTypePreciseLocation",
                "NSPrivacyCollectedDataTypeUserID",
            ]
        )
        #expect(declared.count == Set(declared).count, "a type is declared twice")
    }

    /// The creator CloudKit stamps on an upload. Publishing copies it onto the
    /// listing as `authorID`, which a block is keyed on, and a listing without
    /// one is dropped.
    @Test("the creator identifier is declared")
    func theUserIdentifierIsDeclared() throws {
        let userID = try entry(for: "NSPrivacyCollectedDataTypeUserID")
        #expect(userID["NSPrivacyCollectedDataTypeLinked"] as? Bool == true)
        #expect(userID["NSPrivacyCollectedDataTypeTracking"] as? Bool == false)
    }

    /// The walk as exercise. Every point of a published route carries its
    /// timestamp, so the duration and the pace go up with the line, and the
    /// preview draws them straight back out.
    @Test("the walk's timing is declared as fitness data")
    func fitnessIsDeclared() throws {
        let fitness = try entry(for: "NSPrivacyCollectedDataTypeFitness")
        #expect(fitness["NSPrivacyCollectedDataTypeLinked"] as? Bool == true)
        #expect(fitness["NSPrivacyCollectedDataTypeTracking"] as? Bool == false)
    }

    /// Linked, because CloudKit stamps every upload with its creator.
    @Test("every collected type is linked to the user and used for app functionality")
    func everyTypeIsLinkedAndPurposed() throws {
        for type in try collectedTypes() {
            let name = type["NSPrivacyCollectedDataType"] as? String ?? "an unnamed type"
            #expect(type["NSPrivacyCollectedDataTypeLinked"] as? Bool == true, "\(name) is not linked")
            #expect(
                type["NSPrivacyCollectedDataTypePurposes"] as? [String]
                    == ["NSPrivacyCollectedDataTypePurposeAppFunctionality"],
                "\(name) declares a purpose other than app functionality"
            )
        }
    }

    /// Nothing here is joined with data from other companies' apps or sites,
    /// and nothing in the app contacts a domain that would make it possible.
    /// The flag and the empty array have to agree, because App Store Connect
    /// asks the question separately from the manifest.
    @Test("nothing is declared for tracking")
    func nothingTracks() throws {
        let manifest = try manifest()
        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
        let domains = try #require(manifest["NSPrivacyTrackingDomains"] as? [String])
        #expect(domains.isEmpty)
        for type in try collectedTypes() {
            #expect(type["NSPrivacyCollectedDataTypeTracking"] as? Bool == false)
        }
    }

    /// The required-reason codes the app's own APIs oblige it to declare, and
    /// no other. An upload missing one is rejected with ITMS-91053, and the
    /// rejection names the API rather than the manifest — so reaching for a new
    /// one means adding its code, and dropping one here means this fails first.
    @Test("every required-reason API keeps its code, and nothing else is declared")
    func requiredReasonAPIsAreDeclared() throws {
        let accessed = try #require(
            manifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]]
        )
        var reasons: [String: [String]] = [:]
        for api in accessed {
            guard let type = api["NSPrivacyAccessedAPIType"] as? String else { continue }
            reasons[type] = api["NSPrivacyAccessedAPITypeReasons"] as? [String]
        }

        #expect(accessed.count == reasons.count, "a type is declared twice, or without a name or a reason")
        #expect(
            reasons == [
                "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
                "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1", "3B52.1"],
                "NSPrivacyAccessedAPICategoryDiskSpace": ["E174.1"],
            ]
        )
    }
}
