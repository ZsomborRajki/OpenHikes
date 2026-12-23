//
//  SectionIndex.swift
//  OpenHikes
//
//  The index down the trailing edge of a list by name: a letter a section, and
//  a tap or a drag on one jumps to it. SwiftUI draws it from iOS 26. Below
//  that a section keeps its header and the list has no index.
//
//  Two things measured on iOS 27.2. SwiftUI draws every letter whatever the
//  list's height, and a list too short for them loses the first and the last
//  off its edges, so a list that can be short says when its letters are shown.
//  And it reads a section's letter only as the section joins the list, so a
//  section is another section once its letter comes or goes, which the list
//  takes without losing its place.
//

import SwiftUI

extension View {
    /// Files the section this is put on under `letter` in its list's index,
    /// while `isShown`.
    @ViewBuilder
    func sectionIndexLetter(_ letter: String, isShown: Bool) -> some View {
        if #available(iOS 26.0, *) {
            sectionIndexLabel(isShown ? letter : nil)
                .id(SectionIndexIdentity(letter: letter, isShown: isShown))
        } else {
            self
        }
    }
}

private struct SectionIndexIdentity: Hashable {
    let letter: String
    let isShown: Bool
}
