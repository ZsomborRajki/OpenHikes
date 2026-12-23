//
//  TrailWidgetBasemapImages.swift
//  OpenWidget
//
//  Where the widget's basemap bytes come from: a real trail's are rendered by the
//  app into the App Group, and the placeholder's by
//  `Scripts/placeholder-basemaps.sh` into this extension's asset catalog.
//
//  The names alone tell them apart. A rendered file's is
//  `<uuid>-<hash>-<variant>-<appearance>.jpg`, which is never a data set's, so
//  `NSDataAsset` misses it before any file is touched. The manifest has one shape
//  for both, and `TrailMapView` draws either without knowing which.
//

import Foundation
import OpenHikesShared
import UIKit

enum TrailWidgetBasemapImages {
    /// The bytes for `fileName`, or `nil` for a miss in both, which `TrailMapView`
    /// draws as the line alone.
    static func data(named fileName: String) -> Data? {
        NSDataAsset(name: fileName, bundle: bundle)?.data
            ?? SharedStore.basemapImageData(named: fileName)
    }

    /// The bundle holding this file's compiled code: the widget extension, or
    /// `OpenWidgetTests` under test. Not `Bundle.main`, which under test is the app
    /// that hosts the suite, and the app does not carry these images.
    private static let bundle = Bundle(for: BundleMarker.self)

    /// Names the bundle above. A class, because `Bundle(for:)` takes an
    /// `AnyClass`.
    private final class BundleMarker {}
}
