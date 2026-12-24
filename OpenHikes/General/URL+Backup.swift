//
//  URL+Backup.swift
//  OpenHikes
//

import Foundation

nonisolated extension URL {
    /// Leaves the file or directory out of the device's backups, for what can
    /// be downloaded again. It has to be there already, and a file written in
    /// its place is backed up until this is asked of it too.
    func excludeFromBackup() throws {
        var excluded = self
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
    }
}
