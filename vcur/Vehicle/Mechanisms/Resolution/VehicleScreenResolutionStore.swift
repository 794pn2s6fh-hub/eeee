// Resolution storage adapted from the ResSet27 mechanism supplied for this project.
// Device display catalog attribution is recorded in NOTICE-ResSet27.md.

import Foundation
import Combine
import UIKit
import Darwin

nonisolated private enum VehicleScreenResolutionStoreError: LocalizedError {
    case invalidPlist
    case invalidDimensions
    case verificationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPlist:
            return "The display resolution preference could not be decoded."
        case .invalidDimensions:
            return "Resolution must be between 320×480 and 4096×4096 pixels."
        case .verificationFailed(let operation):
            return "The resolution could not be verified after \(operation)."
        }
    }
}

nonisolated enum VehicleScreenResolutionStore {
    static let preferencePath = "/private/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist"

    static func currentOverride() throws -> (width: Int, height: Int)? {
        guard let data = try VehicleResSet27Hotd0gBridge.readOptionalData(at: preferencePath) else {
            return nil
        }

        guard let dictionary = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any] else {
            throw VehicleScreenResolutionStoreError.invalidPlist
        }

        guard let width = integer(dictionary["canvas_width"]),
              let height = integer(dictionary["canvas_height"]) else {
            return nil
        }
        return (width, height)
    }

    static func apply(width: Int, height: Int) throws {
        guard (320...4096).contains(width), (480...4096).contains(height) else {
            throw VehicleScreenResolutionStoreError.invalidDimensions
        }

        var dictionary = try currentDictionary()
        dictionary["canvas_width"] = width
        dictionary["canvas_height"] = height

        let data = try PropertyListSerialization.data(
            fromPropertyList: dictionary,
            format: .binary,
            options: 0
        )
        try VehicleResSet27Hotd0gBridge.writeData(data, to: preferencePath)

        guard let saved = try currentOverride(), saved.width == width, saved.height == height else {
            throw VehicleScreenResolutionStoreError.verificationFailed("writing")
        }
    }

    static func reset() throws {
        try VehicleResSet27Hotd0gBridge.removeItem(at: preferencePath)
        guard try VehicleResSet27Hotd0gBridge.readOptionalData(at: preferencePath) == nil else {
            throw VehicleScreenResolutionStoreError.verificationFailed("resetting")
        }
    }

    private static func currentDictionary() throws -> [String: Any] {
        guard let data = try VehicleResSet27Hotd0gBridge.readOptionalData(at: preferencePath) else {
            return [:]
        }
        guard let dictionary = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any] else {
            throw VehicleScreenResolutionStoreError.invalidPlist
        }
        return dictionary
    }

    private static func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        return value as? Int
    }
}

nonisolated struct VehicleScreenResolutionSnapshot: Sendable {
    let deviceName: String
    let currentWidth: Int
    let currentHeight: Int
    let originalWidth: Int
    let originalHeight: Int
}

nonisolated private final class VehicleScreenResolutionLatch: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var result: Result<VehicleScreenResolutionSnapshot, NSError>?
    private var didSignal = false
    private var didConsume = false

    func signal(_ result: Result<VehicleScreenResolutionSnapshot, NSError>) {
        lock.lock()
        guard !didSignal else {
            lock.unlock()
            return
        }
        self.result = result
        didSignal = true
        lock.unlock()
        semaphore.signal()
    }

    func waitAndTake() -> Result<VehicleScreenResolutionSnapshot, NSError>? {
        semaphore.wait()
        lock.lock()
        defer { lock.unlock() }
        guard didSignal, !didConsume else { return nil }
        didConsume = true
        let finished = result
        result = nil
        return finished
    }
}

nonisolated private struct VehicleResolutionDisplayCatalogEntry: Decodable, Sendable {
    struct Model: Decodable, Sendable {
        let name: String
        let ids: [String]
    }

    let width: Int
    let height: Int
    let models: [Model]
}

nonisolated struct VehicleResolutionPreset: Identifiable, Hashable, Sendable {
    let width: Int
    let height: Int

    var id: String { "\(width)×\(height)" }
    var title: String { id }
}

nonisolated enum VehicleScreenResolutionDeviceCatalog {
    static let presets: [VehicleResolutionPreset] = {
        guard let url = Bundle.main.url(forResource: "Displays", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([VehicleResolutionDisplayCatalogEntry].self, from: data) else {
            return []
        }

        let unique = Set(entries.map { VehicleResolutionPreset(width: $0.width, height: $0.height) })
        return unique.sorted {
            if $0.width == $1.width { return $0.height < $1.height }
            return $0.width < $1.width
        }
    }()

    static func displayName(
        machineIdentifier: String,
        nativeWidth: Int,
        nativeHeight: Int,
        fallback: String
    ) -> String {
        guard let url = Bundle.main.url(forResource: "Displays", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([VehicleResolutionDisplayCatalogEntry].self, from: data) else {
            return fallback
        }

        let matches = entries.filter { entry in
            entry.models.contains { $0.ids.contains(machineIdentifier) }
        }
        let selected = matches.first { $0.width == nativeWidth && $0.height == nativeHeight }
            ?? matches.first
        let name = selected?.models.first { $0.ids.contains(machineIdentifier) }?.name
        return name?.components(separatedBy: " (").first ?? fallback
    }
}

@MainActor
final class VehicleScreenResolutionModel: ObservableObject {
    @Published private(set) var deviceName = ""
    @Published private(set) var currentResolution = ""
    @Published private(set) var originalResolution = ""
    @Published var widthText = ""
    @Published var heightText = ""
    @Published var selectedPresetID = "Default"
    @Published private(set) var isBusy = false
    @Published private(set) var isLoaded = false

    private var originalWidth = 0
    private var originalHeight = 0

    var canApply: Bool {
        guard let width = Int(widthText), let height = Int(heightText) else { return false }
        return (320...4096).contains(width) && (480...4096).contains(height)
    }

    var presets: [VehicleResolutionPreset] {
        VehicleScreenResolutionDeviceCatalog.presets
    }

    func selectPreset(_ identifier: String) {
        selectedPresetID = identifier
        if identifier == "Default" {
            widthText = String(originalWidth)
            heightText = String(originalHeight)
            return
        }
        guard let preset = presets.first(where: { $0.id == identifier }) else { return }
        widthText = String(preset.width)
        heightText = String(preset.height)
    }

    func editWidth(_ value: String) {
        widthText = value
        selectedPresetID = "Default"
    }

    func editHeight(_ value: String) {
        heightText = value
        selectedPresetID = "Default"
    }

    /// Deliberately waits for the detached Hotd0g read before the screen is shown,
    /// matching the Cards first-open loading behavior without blocking the worker.
    func waitForInitialLoad() {
        guard !isLoaded, !isBusy else { return }
        isBusy = true

        let bounds = UIScreen.main.nativeBounds
        let nativeWidth = Int(bounds.width)
        let nativeHeight = Int(bounds.height)
        let machineIdentifier = machineName()
        let fallbackName = UIDevice.current.model
        let resolvedName = VehicleScreenResolutionDeviceCatalog.displayName(
            machineIdentifier: machineIdentifier,
            nativeWidth: nativeWidth,
            nativeHeight: nativeHeight,
            fallback: fallbackName
        )
        let latch = VehicleScreenResolutionLatch()

        Task.detached(priority: .userInitiated) {
            hd_set_log_suppressed(true)
            let result: Result<VehicleScreenResolutionSnapshot, NSError>
            do {
                let override = try VehicleScreenResolutionStore.currentOverride()
                let currentWidth = override?.width ?? nativeWidth
                let currentHeight = override?.height ?? nativeHeight
                result = .success(VehicleScreenResolutionSnapshot(
                    deviceName: resolvedName,
                    currentWidth: currentWidth,
                    currentHeight: currentHeight,
                    originalWidth: nativeWidth,
                    originalHeight: nativeHeight
                ))
            } catch {
                result = .failure(error as NSError)
            }
            hd_set_log_suppressed(false)
            latch.signal(result)
        }

        if let result = latch.waitAndTake() {
            switch result {
            case .success(let snapshot):
                update(from: snapshot)
                isLoaded = true
            case .failure(let error):
                originalWidth = nativeWidth
                originalHeight = nativeHeight
                deviceName = resolvedName
                originalResolution = "\(nativeWidth) × \(nativeHeight)"
                currentResolution = originalResolution
                widthText = String(nativeWidth)
                heightText = String(nativeHeight)
                print("(resolution) initial read failed: \(error.localizedDescription)")
                VehicleAlertPresenter.shared.showOK(
                    title: "Failed to read resolution!",
                    message: error.localizedDescription
                )
                isLoaded = true
            }
        }
        isBusy = false
    }

    func apply() async -> Result<Void, NSError> {
        guard canApply, let width = Int(widthText), let height = Int(heightText), !isBusy else {
            return .failure(NSError(
                domain: "Vehicle.ScreenResolution",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Enter a valid width and height (320–4096 px)."]
            ))
        }

        isBusy = true
        let result = await Task.detached(priority: .userInitiated) {
            hd_set_log_suppressed(true)
            defer { hd_set_log_suppressed(false) }
            do {
                try VehicleScreenResolutionStore.apply(width: width, height: height)
                return Result<Void, NSError>.success(())
            } catch {
                return Result<Void, NSError>.failure(error as NSError)
            }
        }.value
        isBusy = false

        if case .success = result {
            currentResolution = "\(width) × \(height)"
        }
        return result
    }

    func reset() async -> Result<Void, NSError> {
        guard !isBusy else {
            return .failure(NSError(
                domain: "Vehicle.ScreenResolution",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "A resolution operation is already in progress."]
            ))
        }

        isBusy = true
        let result = await Task.detached(priority: .userInitiated) {
            hd_set_log_suppressed(true)
            defer { hd_set_log_suppressed(false) }
            do {
                try VehicleScreenResolutionStore.reset()
                return Result<Void, NSError>.success(())
            } catch {
                return Result<Void, NSError>.failure(error as NSError)
            }
        }.value
        isBusy = false

        if case .success = result {
            widthText = String(originalWidth)
            heightText = String(originalHeight)
            selectedPresetID = "Default"
            currentResolution = originalResolution
        }
        return result
    }

    private func update(from snapshot: VehicleScreenResolutionSnapshot) {
        deviceName = snapshot.deviceName
        originalWidth = snapshot.originalWidth
        originalHeight = snapshot.originalHeight
        currentResolution = "\(snapshot.currentWidth) × \(snapshot.currentHeight)"
        originalResolution = "\(snapshot.originalWidth) × \(snapshot.originalHeight)"
        widthText = String(snapshot.currentWidth)
        heightText = String(snapshot.currentHeight)
    }
}
