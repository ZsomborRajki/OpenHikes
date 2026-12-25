//
//  BackgroundTrailTracker+SelectedLine.swift
//  OpenHikes
//
//  Following the selected hike's line, so that a line replaced under the same
//  selection reaches the widget.
//

import Foundation
import OpenHikesData

extension BackgroundTrailTracker {
    /// The selected hike's line as the widget was handed it, and the watch
    /// that hears it replaced.
    struct FollowedLine {
        weak var hike: Hike?
        let read: SelectedLine.Read
        let write: SelectedLine.Write
        /// Whether the last read of the line failed, so that the trail the widget
        /// keeps can be older than the line a fix is matched on.
        var isOwed = false
        /// The comparison a write to the line started, if any. Readable for the
        /// suites.
        var check: Task<Void, Never>?
    }

    /// Arms the watch on `hike`'s line, then reads the line — in that order,
    /// so a write after the read is heard.
    func followLine(of hike: Hike) -> FollowedLine {
        let write = lines.watch(hike) { [weak self] write in self?.lineDidChange(write) }
        return FollowedLine(hike: hike, read: lines.read(of: hike), write: write)
    }

    /// What a selection publishes once its line is read. The line and its
    /// length are of one save, so the widget never measures a new line by an
    /// old length. `nil` when there is nothing to draw: no selection, or a line
    /// of one point or none.
    static func selectionInput(_ columns: HikeRouteInput?, reading line: SelectedLine.Read?) async -> HikeRouteInput? {
        guard let columns, let line else { return nil }
        let route = await line.route
        guard route.count > 1 else { return nil }
        return columns.replacingRoute(with: route, distanceMeters: await line.distanceMeters)
    }

    /// Whether the widget goes on showing the trail it has: this hike's, whose
    /// line could not be read as it was selected.
    func keepsTrail(of columns: HikeRouteInput?, after read: SelectedLine.Read?, revision: UInt64) async -> Bool {
        guard let columns, let read, await read.failed, await snapshotWriter.ownsTrail(columns.hikeID),
              selectionGeneration.matches(revision) else { return false }
        followedLine?.isOwed = true
        return true
    }

    /// What a live fix is published with: the line its screen read off the main
    /// actor. Without one, as in a suite, the hike's own, which decodes the
    /// whole route here.
    static func liveFixInput(of hike: Hike, line: SelectedLine.Line?) -> HikeRouteInput {
        guard let line else { return HikeRouteInput(hike: hike) }
        return HikeRouteInput(columnsOf: hike).replacingRoute(with: line.route, distanceMeters: line.distanceMeters)
    }

    /// Publishes a line written under the selected hike as if the hike were
    /// selected again, once it has been compared with the line the widget has:
    /// a line can be written back as it was, and a publication spends a widget
    /// reload.
    private func lineDidChange(_ write: SelectedLine.Write) {
        guard let followed = followedLine, write === followed.write, let hike = followed.hike,
              hike.id == trackedHikeID else { return }
        // Followed again before the comparison, so a write during it is
        // heard too; the widget's line stays the one compared against.
        let next = followLine(of: hike)
        var following = FollowedLine(hike: hike, read: followed.read, write: next.write, isOwed: followed.isOwed)
        following.check = Task { [weak self] in
            let differs = await SelectedLine.differ(followed.read, next.read)
            let hasFailed = await next.read.failed
            guard let self, followedLine?.write === next.write else { return }
            // The widget keeps its line until the one that is owed has been read,
            // which the watch just armed hears.
            guard !hasFailed else {
                followedLine?.isOwed = true
                return
            }
            // A line that was owed is published whatever it is: a fix can have
            // rebuilt the widget's trail meanwhile.
            guard differs || followed.isOwed else {
                // The same line, read again. The new read is followed, so that
                // the old copy is let go.
                followedLine = next
                return
            }
            hikeSelectionChanged(to: hike)
        }
        followedLine = following
    }
}
