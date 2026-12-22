//
//  OfflineCountryDownloadKeyTests.swift
//  OpenHikesTests
//
//  How a background task says which file it carries. A relaunch hands back
//  the session's tasks with nothing but their descriptions, so the label is
//  what ties a file landing after a quit to its country, and the name it is
//  staged under has to be the one the store looks for.
//

@testable import OpenHikes
import Testing

@Suite("Offline country download key")
struct OfflineCountryDownloadKeyTests {
    @Test("a task's label reads back as the file it was for", arguments: OfflineCountryManifest.Role.allCases)
    func roundTrip(role: OfflineCountryManifest.Role) {
        let key = OfflineCountryDownloadKey(country: "AT", build: "20261117", role: role)
        #expect(OfflineCountryDownloadKey(taskDescription: key.taskDescription) == key)
    }

    @Test("a label the app did not write is nobody's", arguments: ["", "AT 20261117", "AT 20261117 roads", "a b c d"])
    func foreignLabel(description: String) {
        #expect(OfflineCountryDownloadKey(taskDescription: description) == nil)
    }

    /// Spelled out, because an installed build staged, indexed and asked the
    /// server for its files under these names.
    @Test(
        "a file is staged under the name the manifest gives it",
        arguments: [
            (OfflineCountryManifest.Role.basemap, ""),
            (.extras, "extras-"),
            (.detail, "detail-"),
            (.detailExtras, "detail-extras-"),
            (.trails, "trails-"),
            (.elevation, "elevation-"),
            (.routing, "routing-"),
            (.places, "places-"),
        ],
        ["AT", "US-CA"]
    )
    func stagedName(file: (role: OfflineCountryManifest.Role, infix: String), area: String) {
        for build in ["20261117", "20270103"] {
            let key = OfflineCountryDownloadKey(country: area, build: build, role: file.role)
            #expect(key.fileName == "\(area)-\(file.infix)\(build).pmtiles")
        }
    }
}
