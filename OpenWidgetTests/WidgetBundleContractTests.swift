//
//  WidgetBundleContractTests.swift
//  OpenWidgetTests
//
//  `NSWidgetWantsLocation` tells WidgetKit that this widget's timeline depends on
//  where the phone is. Without it the widget builds, installs and draws, and never
//  receives a location, so a recording's sparse anchors stop with no error. Nothing
//  in Swift refers to it.
//
//  The plist read is the one in the embedded `.appex`, which is the copy that
//  ships: this bundle is hosted by OpenHikes.app, so `Bundle.main` is the app.
//

import Foundation
import Testing

@Suite("Widget bundle contract")
struct WidgetBundleContractTests {
    /// Found by its path extension and counted, so that neither a renamed target
    /// nor one that failed to embed goes unnoticed.
    private func widgetInfo() throws -> [String: Any] {
        let plugIns = try #require(
            Bundle.main.builtInPlugInsURL,
            "the host app bundle has no plug-ins directory"
        )
        let contents = try FileManager.default.contentsOfDirectory(
            at: plugIns,
            includingPropertiesForKeys: nil
        )
        let extensions = contents.filter { $0.pathExtension == "appex" }
        #expect(extensions.count == 1, "expected exactly one embedded extension")
        let appex = try #require(extensions.first, "no widget extension is embedded in the app")
        let data = try Data(contentsOf: appex.appending(path: "Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(plist as? [String: Any])
    }

    @Test("the widget declares that it wants location")
    func wantsLocation() throws {
        #expect(try widgetInfo()["NSWidgetWantsLocation"] as? Bool == true)
    }

    /// With any other extension point it builds and embeds, and never appears in
    /// the gallery.
    @Test("the extension is declared as a WidgetKit extension")
    func isAWidgetKitExtension() throws {
        let extensionInfo = try #require(
            widgetInfo()["NSExtension"] as? [String: Any],
            "the widget extension declares no NSExtension dictionary"
        )
        #expect(
            extensionInfo["NSExtensionPointIdentifier"] as? String
                == "com.apple.widgetkit-extension"
        )
    }

    /// App Store Connect asks the export-compliance question of every binary, so an
    /// extension without the key prompts at each upload.
    @Test("the export compliance answer is declared on the extension too")
    func exportComplianceIsDeclared() throws {
        #expect(try widgetInfo()["ITSAppUsesNonExemptEncryption"] as? Bool == false)
    }
}
