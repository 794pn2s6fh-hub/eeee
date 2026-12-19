// SPDX-License-Identifier: GPL-3.0-only
// Icon theme workflow adapted from Samae's IconThemeModel (GPL-3.0-only).
// Import is staged locally; Apply commits through VehicleIconThemeStore.

import Foundation
import Combine

@MainActor
final class VehicleIconThemeModel: ObservableObject {
    @Published private(set) var records: [VehicleThemedIconRecord] = []
    @Published private(set) var pendingItems: [VehiclePendingIcon] = []
    @Published private(set) var installedBundleIDs: Set<String> = []
    @Published private(set) var isBusy = false
    @Published private(set) var isLoading = false

    var isEmpty: Bool { records.isEmpty && pendingItems.isEmpty }

    init() {
        records = VehicleIconThemeStore.shared.loadRecords()
        pendingItems = VehicleIconThemeStore.shared.loadPending()
    }

    func refresh() async {
        guard !isBusy else { return }
        isLoading = true
        let snapshot = await Task.detached(priority: .userInitiated) {
            (
                VehicleIconThemeStore.shared.loadRecords(),
                VehicleIconThemeStore.shared.loadPending(),
                VehicleIconThemeStore.installedBundleIDs()
            )
        }.value
        records = snapshot.0
        pendingItems = snapshot.1
        installedBundleIDs = snapshot.2
        isLoading = false
    }

    func importArchive(_ url: URL) async -> Result<Int, NSError> {
        guard !isBusy else {
            return .failure(NSError(
                domain: "Vehicle.IconThemes",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Another icon-theme operation is already in progress."]
            ))
        }
        isBusy = true
        let result: Result<Int, NSError> = await Task.detached(priority: .userInitiated) {
            do {
                let icons = try VehicleIconThemeRepository.icons(fromZipAt: url)
                let count = try VehicleIconThemeStore.shared.stage(icons)
                return .success(count)
            } catch {
                return .failure(error as NSError)
            }
        }.value
        isBusy = false
        await refresh()
        return result
    }

    func applyPending() async -> Result<Int, NSError> {
        guard !isBusy else {
            return .failure(NSError(
                domain: "Vehicle.IconThemes",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Another icon-theme operation is already in progress."]
            ))
        }
        isBusy = true

        let result: Result<Int, NSError> = await Task.detached(priority: .userInitiated) {
            do {
                let store = VehicleIconThemeStore.shared
                let imported = try store.pendingImports()
                guard !imported.isEmpty else {
                    throw VehicleIconThemeError.invalidInput("Import a ZIP containing PNG files named by app Bundle ID first.")
                }

                // Match Samae: only apply icons for installed apps. When the
                // installed-app store cannot be read, fail open and use the ZIP.
                let installed = VehicleIconThemeStore.installedBundleIDs()
                var targets = installed.isEmpty ? imported : imported.filter { installed.contains($0.bundleID) }

                let excluded = VehicleIconThemeStore.themeSkippedBundleIDs
                targets.removeAll { excluded.contains($0.bundleID) }

                guard !targets.isEmpty else {
                    throw VehicleIconThemeError.invalidInput(
                        "None of the ZIP's icons match eligible apps installed on this device."
                    )
                }

                var applied = 0
                for icon in targets {
                    _ = try store.apply(
                        bundleID: icon.bundleID,
                        title: icon.title,
                        iconPNG: icon.png,
                        hideOriginal: true,
                        hideLabel: false
                    )
                    try store.removePending(bundleID: icon.bundleID)
                    applied += 1
                }
                return .success(applied)
            } catch {
                return .failure(error as NSError)
            }
        }.value

        isBusy = false
        await refresh()
        return result
    }

    func deletePending(_ item: VehiclePendingIcon) async -> Result<Void, NSError> {
        guard !isBusy else {
            return .failure(NSError(domain: "Vehicle.IconThemes", code: 3,
                                    userInfo: [NSLocalizedDescriptionKey: "Another icon-theme operation is in progress."]))
        }
        isBusy = true
        let result: Result<Void, NSError> = await Task.detached(priority: .userInitiated) {
            do {
                try VehicleIconThemeStore.shared.deletePending(item)
                return .success(())
            } catch {
                return .failure(error as NSError)
            }
        }.value
        isBusy = false
        await refresh()
        return result
    }

    func deleteApplied(_ record: VehicleThemedIconRecord) async -> Result<Void, NSError> {
        guard !isBusy else {
            return .failure(NSError(domain: "Vehicle.IconThemes", code: 4,
                                    userInfo: [NSLocalizedDescriptionKey: "Another icon-theme operation is in progress."]))
        }
        isBusy = true
        let result: Result<Void, NSError> = await Task.detached(priority: .userInitiated) {
            do {
                try VehicleIconThemeStore.shared.restore(record)
                return .success(())
            } catch {
                return .failure(error as NSError)
            }
        }.value
        isBusy = false
        await refresh()
        return result
    }

    func resetAll() async -> Result<Void, NSError> {
        guard !isBusy else {
            return .failure(NSError(domain: "Vehicle.IconThemes", code: 5,
                                    userInfo: [NSLocalizedDescriptionKey: "Another icon-theme operation is in progress."]))
        }
        isBusy = true
        let result: Result<Void, NSError> = await Task.detached(priority: .userInitiated) {
            do {
                let store = VehicleIconThemeStore.shared
                // Samae's non-layout reset restores each managed icon in place,
                // preserving unrelated Home Screen edits made after the backup.
                for record in try store.recordsForMutation() {
                    try store.restore(record)
                }
                try store.clearPending()
                return .success(())
            } catch {
                return .failure(error as NSError)
            }
        }.value
        isBusy = false
        await refresh()
        return result
    }
}
