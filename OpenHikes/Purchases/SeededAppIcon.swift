//
//  SeededAppIcon.swift
//  OpenHikes
//
//  The icon every launch under test wears: kept in memory, because the real
//  one belongs to the simulator and changing it puts up a system alert.
//

#if DEBUG
import Foundation

final class SeededAppIcon: AppIconSetting {
    let supportsAlternateIcons = true
    private(set) var alternateIconName: String?

    func setAlternateIconName(_ alternateIconName: String?) {
        self.alternateIconName = alternateIconName
    }
}
#endif
