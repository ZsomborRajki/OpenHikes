import Foundation
import Observation
import OpenHikesData

/// What outlives a turn of the phone: ``SheetPresentation`` keeps this until
/// the hike is popped, while the sheet or the side panel hosting the screen is
/// rebuilt.
@Observable
final class HikeDetailInteraction {
    var segment = HikeDetailSegment.details
    /// What *Rename* filled the field with, and `nil` while there is no field.
    private var openedTitle: String?
    var isEditingTitle: Bool { openedTitle != nil }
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
    let community = CommunityButtonSession()

    /// Opens the field over the hike's name.
    func startRenaming(_ hike: Hike) {
        titleDraft = hike.displayTitle
        openedTitle = titleDraft
    }

    /// Closes the field and renames the hike if the hiker changed the name.
    /// Asked against what the field opened with and not against the hike, which
    /// another device can have renamed since: a field left alone keeps that.
    func finishRenaming(_ hike: Hike) {
        guard let openedTitle else { return }
        if case .renamed(let name) = HikeTitleEdit.of(titleDraft, against: openedTitle),
           // Nothing to write, and a write of the same is a sync.
           hike.customName != name, hike.displayTitle != name {
            hike.customName = name
        }
        self.openedTitle = nil
    }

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
