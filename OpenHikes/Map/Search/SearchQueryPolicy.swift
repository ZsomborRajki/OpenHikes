//
//  SearchQueryPolicy.swift
//  OpenHikes
//
//  Decides what the search field's text should do to the completer, apart from
//  doing it, because what matters is the requests that must not be made: the
//  echo of a tapped suggestion, and a fragment since erased. Neither shows in
//  the result, where an empty list is also what a request not yet answered
//  looks like.
//

import Foundation

enum SearchQueryAction: Equatable {
    /// Stop the completer and show nothing: the field is empty.
    case cancel
    /// Do nothing: the echo of a suggestion the hiker tapped, already answered.
    case ignore
    case request(String)
}

/// One remembered query, and the trimming that decides whether the next one is
/// the same question.
struct SearchQueryPolicy {
    /// The query of the search the hiker finished, until something else is
    /// typed.
    private(set) var committedQuery: String?

    mutating func action(for query: String) -> SearchQueryAction {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            committedQuery = nil
            return .cancel
        }
        // Setting the field to a tapped suggestion's title fires its `onChange`
        // once more, and a request for that would be wasted.
        guard trimmed != committedQuery else { return .ignore }
        committedQuery = nil
        return .request(trimmed)
    }

    mutating func commit(query: String) {
        committedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func reset() {
        committedQuery = nil
    }
}
