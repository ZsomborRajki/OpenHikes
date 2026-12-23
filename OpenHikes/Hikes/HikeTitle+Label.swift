// Generated hike names are app words; bounds remain in OpenHikesData.

import Foundation
import OpenHikesData

nonisolated extension HikeTitle {
    /// The name of one track of a file that holds several. An unnamed one takes
    /// the file's name and its place in it, because the file's name alone would
    /// give a list of identical rows.
    static func imported(trackName: String?, fileURL: URL, trackNumber: Int) -> String {
        bounded(trackName)
            ?? bounded(String(localized: "\(fileURL.deletingPathExtension().lastPathComponent), Track \(trackNumber)"))
            ?? ""
    }

    /// The name a trail drawn on the map gets: what the hiker typed, otherwise
    /// when they drew it, because two trails with no name could not be told
    /// apart in a list.
    static func drawn(name: String?, madeOn date: Date) -> String {
        bounded(name) ?? bounded(
            String(localized: "Trail, \(date.formatted(date: .abbreviated, time: .shortened))")
        ) ?? ""
    }

    /// The name a walk recorded on the watch gets: the trail it was walked
    /// along, otherwise when it was walked, as ``drawn(name:madeOn:)`` does.
    static func watchRecording(trailName: String?, recordedAt: Date) -> String {
        bounded(trailName) ?? bounded(
            String(localized: "Watch Hike, \(recordedAt.formatted(date: .abbreviated, time: .shortened))")
        ) ?? ""
    }
}
