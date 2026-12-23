//
//  CommunitySharePhotoViews.swift
//  OpenHikes
//
//  The body code both send forms share. Apart from
//  `CommunitySharePhotoTally.swift`, because `Scripts/coverage-exclusions.txt`
//  leaves this file out of the measured coverage and that one has a suite.
//

import OpenHikesData
import OpenHikesShared
import SwiftData
import SwiftUI

extension View {
    /// Asks the disk which of `offered` this device holds the files of, and
    /// keeps the answer in `files`.
    ///
    /// Keyed on which photographs are offered and not on which are ticked: a
    /// tap does not change where a file is. A library import still running does
    /// change the list, and it writes each picture to disk before it adds the
    /// row. The send asks again on its way out.
    ///
    /// - Parameter offered: The strip's list, as the form's `body` read it for
    ///   this pass, because reading it again is another sort.
    func findsPhotosOnThisDevice(
        among offered: [HikePhoto],
        store: HikePhotoStore,
        into files: Binding<CommunityPhotoFiles>
    ) -> some View {
        task(id: offered.map(\.id)) {
            let here = await CommunityPublisher.photosOnThisDevice(among: offered, store: store)
            // A newer list replaced this one while the disk was being asked,
            // and its own answer is the one to keep.
            guard !Task.isCancelled else { return }
            files.wrappedValue = .answered(here)
        }
    }
}

/// What a send form shows once the upload has landed.
struct CommunitySentSection: View {
    /// What happens next, in this form's own words.
    let detail: LocalizedStringKey
    let identifier: String

    var body: some View {
        CommunityOutcomeSection(
            symbol: "paperplane.fill",
            tint: AnyShapeStyle(.tint),
            headline: Text("Sent for review"),
            detail: Text(detail),
            identifier: identifier,
            moment: .outcomeSucceeded
        )
    }
}
