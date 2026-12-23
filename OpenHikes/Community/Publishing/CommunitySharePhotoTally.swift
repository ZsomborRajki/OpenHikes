//
//  CommunitySharePhotoTally.swift
//  OpenHikes
//
//  How many photographs a send would really carry, and the sentence about the
//  ones it would not.
//
//  Both publishing forms ask this — ``CommunityShareSheet`` about a whole hike
//  and ``CommunityPhotoShareSheet`` about photographs going onto somebody
//  else's trail — and each had worked it out for itself, in four members with
//  the same names and the same bodies.
//
//  The forms themselves stay apart, for the reason
//  ``CommunityPhotoShareSheet``'s header gives at length: one asks for a
//  title, notes and a credit and promises what a whole hike carries, and the
//  other is sending none of that. This is not that. This is arithmetic the two
//  cannot be allowed to disagree about, because the number under the strip has
//  to be the number that goes.
//
//  ## Rows are not files
//
//  A photo row mirrors between a hiker's devices and its pixels never do, so
//  the iPad shows a full strip for a walk recorded on the phone and can send
//  none of it — and the upload leaves exactly those out, before the cap so
//  that they hold no place under it (#1031). Until the disk has answered, the
//  capped row count is the best guess available; after that ``count`` is the
//  number that will really go. The ticked pictures with no file here are what
//  ``unsendableCount`` names, and what the form says out loud rather than
//  leaving a hiker to read a shrunken number as the app having lost their
//  pictures.
//
//  ## Its own file, and a suite
//
//  Out of the two forms rather than inside either, which is what lets a suite
//  reach it: both are on `Scripts/coverage-exclusions.txt` because their
//  executable lines are SwiftUI bodies, and a number this load-bearing should
//  not be exempt along with them. The view half of what was extracted with it
//  is in `CommunitySharePhotoViews.swift`, which *is* body code and is
//  excluded. See ``CommunitySharePhotoTallyTests``.
//
//  ## The cap is applied after the exclusions
//
//  Deliberately, and it is why ``includedCount`` is counted here rather
//  than a raw total: striking a picture off should let the next one *in*
//  rather than simply shorten the upload, which is the difference between
//  choosing a full ``CommunityPublisher/maximumPhotos`` and getting one fewer
//  than that. See
//  ``CommunityPublisher/share(_:authorName:transport:excludingPhotos:store:line:save:)``,
//  which applies it the same way on the other side.
//

import Foundation
import OpenHikesData

/// What a send would carry, and what it would leave behind.
///
/// Built from the list a form has already read rather than from the hike,
/// because that list is a sort: ``CommunityPublisher/shareablePhotos(of:)``
/// ends in ``Hike/orderedPhotos``. A tally that went back to the hike would
/// sort the photographs again each time a form built one, and the share form
/// builds one in a body its notes field re-runs on every keystroke. A form
/// reads the list once per pass and hands the same array to the strip, the
/// gallery and this. See AGENTS.md *Render isolation, in practice*.
///
/// It is still built fresh on each pass, never stored, for the reason it
/// always was: a stored copy would be a second answer able to go stale
/// against the rows it describes.
struct CommunitySharePhotoTally {
    /// The hiker's own photographs still ticked, before the cap and the disk
    /// have had their say.
    let includedCount: Int
    /// How many of those this device holds the files of, or `nil` while the
    /// disk has not been asked yet.
    let reachableCount: Int?

    /// - Parameters:
    ///   - offered: What the strip draws, as
    ///     ``CommunityPublisher/shareablePhotos(of:)`` returned it for this
    ///     pass. Counted over the hiker's *own* photographs, which that list
    ///     already is: a hike saved from the community carries its author's
    ///     pictures too, and none of those is going anywhere. Only the order
    ///     differs from ``CommunityPublisher/ownPhotos(of:)``, and a count does
    ///     not see order.
    ///   - excluded: The ones struck off the strip, by id.
    ///   - files: What ``CommunityPublisher/photosOnThisDevice(among:store:)``
    ///     answered, if it has.
    init(offered: [HikePhoto], excluding excluded: Set<UUID>, files: CommunityPhotoFiles) {
        includedCount = offered.count(where: { !excluded.contains($0.id) })
        reachableCount = switch files {
        case .answered(let here): offered.count(where: { !excluded.contains($0.id) && here.contains($0.id) })
        case .unasked: nil
        }
    }

    /// The number to put in front of the hiker.
    ///
    /// The cap applied to the pictures with a file here, which is the order
    /// ``CommunityPublisher/selectedPhotos(from:excluding:onThisDevice:)``
    /// applies them in, so this is the length of the list that goes.
    var count: Int { min(reachableCount ?? includedCount, CommunityPublisher.maximumPhotos) }

    /// How many of the ticked pictures are on another device, and so are not
    /// going anywhere from here. Zero until the disk has answered, because
    /// until then there is nothing to subtract.
    var unsendableCount: Int {
        guard let reachableCount else { return 0 }
        return includedCount - reachableCount
    }

    /// Whether the disk has answered. A form holds its Send button until it
    /// has: the count it would send on is a guess before this is true.
    var hasCounted: Bool { reachableCount != nil }

    /// Whether there is anything at all to send.
    var hasSomethingToSend: Bool { count > 0 }

    /// What to say about the pictures that are staying behind.
    ///
    /// Number-neutral after the count, the rule the rest of this feature's
    /// wording follows: one photograph reads as written English rather than as
    /// a template with a 1 in it. That singular is the catalog's plural
    /// variation, not a branch here.
    static func onAnotherDevice(count: Int) -> String {
        String(
            localized: """
            \(count) of this hike’s photos are on the device they were \
            added on, so they can’t be shared from here.
            """
        )
    }
}

/// Which of a hike's photographs this device holds the files of, as far as a
/// send form knows.
///
/// A case for not having asked rather than an optional set, because the two
/// mean different things to every reader: before the disk answers, a form
/// takes every row to have its file and holds its Send button; an empty
/// answer means none of them does.
nonisolated enum CommunityPhotoFiles: Equatable, Sendable {
    /// The ids of the photographs whose files are here — what
    /// ``CommunityPublisher/photosOnThisDevice(among:store:)`` answered.
    case answered(Set<UUID>)
    /// The disk has not answered yet.
    case unasked
}

/// Which tiles in a send form's strip go, and which the cap holds back.
///
/// The strip used to draw two states, ticked or struck off, and a ticked tile
/// past the cap was drawn and read exactly like one that goes (#1031). Which
/// tiles those are moves as the hiker strikes pictures off, because an
/// exclusion lets the next one in, so it is worked out from the upload's own
/// rule — ``CommunityPublisher/selectedPhotos(from:excluding:onThisDevice:)``
/// — rather than from a second spelling of it.
///
/// A ticked tile with no file here is never over the limit, since it holds no
/// place under it. It reads as ``Choice/shared`` here and is drawn as the
/// picture it cannot show, which says so itself
/// (``PhotoUnavailability/notOnThisDevice``) — the form's footnote counts it.
///
/// A form builds it once in its own body and hands the one value to the strip
/// and to the gallery. Built in the gallery's body it would be built again on
/// every page turned, which moves none of what it is made from.
nonisolated struct CommunitySharePhotoChoices: Sendable {
    /// What a tile's tick says.
    enum Choice: Equatable, Sendable {
        /// Ticked, with a file here, and past the cap: it will not go.
        case overTheLimit
        /// Ticked, and the cap has room for it.
        case shared
        /// Struck off by the hiker, or by the form for a picture already sent.
        case struckOff
    }

    /// The strip's list, in its order, which is the gallery's pages too.
    let photos: [HikePhoto]
    /// Where each photograph stands in ``photos``, so that a page turned
    /// looks its photograph up rather than searching for it.
    private let positions: [UUID: Int]
    /// The ones struck off, by id.
    let excluded: Set<UUID>
    private let overTheLimit: Set<UUID>
    /// How many of the tiles go.
    let sharedCount: Int

    /// - Parameters:
    ///   - photos: The strip's list, in its order.
    ///   - excluded: The ones struck off, by id.
    ///   - files: What the disk answered, if it has. Until then every row is
    ///     taken to have its file, which is the estimate
    ///     ``CommunitySharePhotoTally`` makes too.
    init(photos: [HikePhoto], excluding excluded: Set<UUID>, files: CommunityPhotoFiles) {
        let here: Set<UUID> = switch files {
        case .answered(let ids): ids
        case .unasked: Set(photos.map(\.id))
        }
        let going = CommunityPublisher.selectedPhotos(
            from: photos,
            excluding: excluded,
            onThisDevice: here
        )
        let goingIDs = Set(going.map(\.id))
        self.photos = photos
        positions = Dictionary(zip(photos.map(\.id), photos.indices)) { first, _ in first }
        self.excluded = excluded
        sharedCount = going.count
        overTheLimit = Set(
            photos.lazy
                .filter { !excluded.contains($0.id) && here.contains($0.id) && !goingIDs.contains($0.id) }
                .map(\.id)
        )
    }

    /// Where the photograph `id` stands among ``photos``, or `nil` for one
    /// not among them.
    func index(of id: UUID) -> Int? { positions[id] }

    func choice(for photo: HikePhoto) -> Choice {
        if excluded.contains(photo.id) { return .struckOff }
        return overTheLimit.contains(photo.id) ? .overTheLimit : .shared
    }
}
