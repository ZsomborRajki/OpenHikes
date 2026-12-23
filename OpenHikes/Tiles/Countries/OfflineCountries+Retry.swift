//
//  OfflineCountries+Retry.swift
//  OpenHikes
//
//  Trying a failed download again, starting one from an area a screen kept, and
//  the room a download has to leave for the others.
//
//  The tile server deletes a build's files once it has moved past it
//  (`Scripts/offline-countries.sh prune`), and they answer 404 from then on. So
//  a try goes by what the server offers now, read at the tap, and so does a
//  download asked for by a screen that kept an area from an earlier list.
//

import Foundation

extension OfflineCountries {
    /// Tries the failed download of the area `id` again: from where it stopped
    /// while the server still offers that build, and from nothing where it
    /// offers a newer one. Where the list cannot be read, the one read last is
    /// gone by.
    ///
    /// Where the build the server moved past is on the device, the failed try
    /// was adding to it or mending it, and can do neither now. It is ended, and
    /// the area's row offers the update, which is the hiker's to start.
    func retry(_ id: String) async {
        guard downloads[id]?.hasFailed == true else { return }
        await refreshList()
        guard let failed = downloads[id], failed.hasFailed else { return }
        guard let current = offered.first(where: { $0.id == id }), current.build > failed.country.build else {
            let files = filesToRetry(failed)
            // A switch was turned off since, and nothing of it is asked for any
            // more.
            if files.isEmpty { cancel(id) } else { begin(failed.country, bringing: files) }
            return
        }
        // Cancelled first, or the new build would resume from what came down of
        // the old one.
        guard cancel(id), installed[id]?.country.build != failed.country.build else { return }
        download(current)
    }

    /// What trying `failed` again asks for. Of an area not on the device as its
    /// build, what a download takes now. Of one that is, what the failed try
    /// asked for and no more: less what a switch has turned off since, and of
    /// what the area holds only what would not open.
    private func filesToRetry(_ failed: OfflineCountryDownload) -> [OfflineCountryManifest.File] {
        let country = failed.country
        guard let record = installed[country.id], record.country.build == country.build else {
            return filesToFetch(for: country)
        }
        let unopened = unopenable[country.id] ?? []
        let held = Set(record.files.map(\.fileName))
        return failed.files.filter { file in
            held.contains(file.fileName) ? unopened.contains(file.role) : wantedExtras.includes(file.role)
        }
    }

    /// Downloads the area `id` as the list has it now, where the map does not
    /// draw it already: the build a dialog showed may be one the server has
    /// deleted.
    func downloadListed(_ id: String) {
        guard !isDrawn(id), let country = listedCountry(id) else { return }
        download(country)
    }

    /// What the areas coming down, other than `id`, have yet to bring. One that
    /// has failed still owes what the transfers out for it are bringing.
    func bytesOwed(besides id: String) -> Int64 {
        downloads.reduce(0) { owed, entry in
            entry.key == id ? owed : owed + entry.value.owedBytes
        }
    }
}

// MARK: - Files nobody asked for

extension OfflineCountries {
    /// Whether `entry` names only files an area already down gained, which come
    /// by themselves: no row is to say that the launch found them lost.
    func isUnasked(_ entry: OfflineCountryStore.Pending) -> Bool {
        let country = entry.country
        guard let record = installed[country.id], record.country.build == country.build else { return false }
        let gained = Self.gained(by: country, since: record)
        return entry.files.allSatisfy(gained.contains)
    }

    /// Asks again for what the session lost of `download`, which nobody asked
    /// for, and keeps what landed. Where it cannot come now the download is
    /// dropped, and a later read of the list brings all of it.
    func bringAgain(_ download: OfflineCountryDownload) {
        let id = download.country.id
        if !needsRepair(id), let record = installed[id], offeredBuild(of: record) != nil {
            begin(download.country, bringing: download.files, isAsked: false)
        }
        if downloads[id] === download { cancel(id) }
    }
}
