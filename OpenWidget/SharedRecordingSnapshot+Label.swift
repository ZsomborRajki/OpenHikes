// The widget’s recording captions are resolved in its own bundle.

import Foundation
import OpenHikesShared

nonisolated extension SharedRecordingSnapshot {
    var title: String {
        isCapturingFixes ? String(localized: "Recording Hike") : String(localized: "Recording Paused")
    }

    var statusText: String {
        "\(WidgetFormat.length(meters: distanceMeters)) · \(pointCountText)"
    }

    /// ``statusText`` as VoiceOver is given it, with the unit in words.
    func spokenStatusText(locale: Locale = .current) -> String {
        "\(WidgetFormat.length(meters: distanceMeters, locale: locale, width: .wide)), \(pointCountText)"
    }

    /// The half of ``statusText`` that no chip of the Home Screen widget
    /// carries, which is all VoiceOver is given of it there
    /// (``TrailWidgetSpeech``).
    var pointCountText: String {
        String(localized: "\(pointCount) pts")
    }
}
