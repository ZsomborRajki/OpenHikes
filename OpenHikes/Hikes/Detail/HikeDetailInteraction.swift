import Foundation
import Observation

/// What outlives a turn of the phone: ``SheetPresentation`` keeps this until
/// the hike is popped, while the sheet or the side panel hosting the screen is
/// rebuilt.
@Observable
final class HikeDetailInteraction {
    var segment = HikeDetailSegment.details
    var isEditingTitle = false
    var titleDraft = ""
    /// Here because the screens pushed over the hike's own read the same line.
    let line = ShownLine()
    /// *Find Photos of This Hike*: whether its sheet is up, and the search
    /// behind it.
    let photoDiscovery = PhotoDiscoverySession()
    /// Asked for once per opening of a hike that has none.
    let commonsPhotos = HikeCommonsPhotos()
    /// *Share Picture*: the card of the hike's latest walk.
    let walkShare = WalkShareSession()

    /// The hike's last screen has left the path. Closes *Find Photos of This
    /// Hike*, sheet and import, whose flag nothing else writes back, and
    /// withdraws the question to Wikimedia Commons, which would run on for as
    /// long as this is kept aside for the pop.
    func end() {
        photoDiscovery.end()
        commonsPhotos.end()
    }
}

/// The two faces of the hike detail screen.
nonisolated enum HikeDetailSegment: String, CaseIterable, Identifiable, Sendable {
    case details = "details"
    case history = "history"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .details: String(localized: "Details")
        case .history: String(localized: "History")
        }
    }
}
