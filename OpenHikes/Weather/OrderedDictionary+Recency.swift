//
//  OrderedDictionary+Recency.swift
//  OpenHikes
//
//  The weather's one recency rule. ``WeatherRequestState``'s entries and
//  ``WeatherManager``'s readings have to forget the same subjects, so every
//  table that remembers subjects calls this after its write.
//

import OrderedCollections

nonisolated extension OrderedDictionary {
    /// Marks `key` the most recently used, or the one just behind `inFront`
    /// when that is another key already present, then drops the least recently
    /// used entries until at most `limit` are left. Neither key is added when
    /// it is not there.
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
