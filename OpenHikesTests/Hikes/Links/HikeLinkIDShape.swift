//
//  HikeLinkIDShape.swift
//  OpenHikesTests
//
//  The shape openhikes.app takes an id in: 22 of `[0-9A-Za-z]`. Spelled out
//  here rather than read off `HikeLink`, because it is the website's contract,
//  and a change to the app's constants has to fail against it.
//

enum HikeLinkIDShape {
    private static let length = 22
    private static let symbols = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"

    static func matches(_ text: String) -> Bool {
        text.utf8.count == length && text.utf8.allSatisfy(symbols.utf8.contains)
    }
}
