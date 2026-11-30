//
//  OrderedDictionary+Recency.swift
//  OpenHikes
//
//  The weather's one recency rule, written once.
//
//  Four tables remember subjects by ``WeatherSubject/key``, least- to most-
//  recently used, under ``WeatherRequestState/trackedSubjectLimit``: the
//  request state's entries, and ``WeatherManager``'s readings, alert watches
//  and places. Two of them, the readings and the request state, also keep the
//  subject in focus in front of the one just written, and the readings are
//  documented to order subjects exactly as the request state does, so that
//  revisiting a fresh subject keeps both its reading and its request history.
//  Each used to spell the steps out by hand, and a change to one copy (an
//  evict-while loop, another presence check on the key kept in front) would
//  have let the two evict different subjects. So every table calls this,
//  after its write.
//

import OrderedCollections

nonisolated extension OrderedDictionary {
    /// Marks `key` the most recently used, or the one just behind `inFront`
    /// when that is another key already present, then drops the least
    /// recently used entries until at most `limit` are left.
    ///
    /// Called after the write: a key written for the first time is appended,
    /// so the move finds it already last and does nothing. A key that is not
    /// present is not added; `inFront` is only moved, never inserted.
    mutating func touch(_ key: Key, keepingInFront inFront: Key?, limit: Int) {
        if self[key] != nil {
            move(keys: CollectionOfOne(key), to: count)
        }
        if let inFront, inFront != key, self[inFront] != nil {
            move(keys: CollectionOfOne(inFront), to: count)
        }
        if count > limit {
            removeFirst(count - limit)
        }
    }
}
