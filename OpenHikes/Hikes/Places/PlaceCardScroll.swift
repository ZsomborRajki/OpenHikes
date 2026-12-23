//
//  PlaceCardScroll.swift
//  OpenHikes
//
//  Small detents leave dragging to the sheet, and only the largest scrolls.
//  Returning to a small one, or choosing another place on the map, brings the
//  card's title and actions back.
//

import SwiftUI

struct PlaceCardScroll<Selection: Equatable, Content: View>: View {
    let selection: Selection
    let allowsScrolling: Bool
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { position in
            ScrollView {
                content.id("place-card-top")
            }
            .scrollDisabled(!allowsScrolling)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: selection) { position.scrollTo("place-card-top", anchor: .top) }
            .onChange(of: allowsScrolling) { position.scrollTo("place-card-top", anchor: .top) }
        }
    }
}
