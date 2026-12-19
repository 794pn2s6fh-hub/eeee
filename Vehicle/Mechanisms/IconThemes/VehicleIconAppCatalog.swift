// SPDX-License-Identifier: GPL-3.0-only
// LaunchServices CoreServicesStore reader adapted from Samae's AppCatalog.

import Foundation

nonisolated enum VehicleIconAppCatalog {
    struct Entry: Sendable {
        let bundleID: String
        let name: String
        let containerUUID: String?
    }

    private static let lock = NSLock()
    private static var cachedEntries: [Entry]?

    /// Call away from the main actor: locating and reading the LS store can take time.
    static func entries() -> [Entry] {
        lock.lock()
        let cached = cachedEntries
        lock.unlock()
        if let cached { return cached }

        var output: [Entry] = []
        if let apps = try? CSStore.shared.loadApps() {
            for app in apps where !app.bundleID.isEmpty {
                output.append(Entry(
                    bundleID: app.bundleID,
                    name: app.name,
                    containerUUID: app.containerUUID.isEmpty ? nil : app.containerUUID
                ))
            }
        }
        if !output.isEmpty {
            lock.lock()
            cachedEntries = output
            lock.unlock()
        }
        return output
    }

    static func nameByBundleID() -> [String: String] {
        Dictionary(entries().map { ($0.bundleID, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    static func name(for bundleID: String) -> String? {
        nameByBundleID()[bundleID]
    }
}
