import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ObjectiveC.runtime

let fm = FileManager.default
let device = UIDevice.current
var pipe = Pipe()
var sema = DispatchSemaphore(value: 0)

@main
struct VehicleApp: App {
    init() {
        UserDefaults.standard.register(defaults: ["atomic_write": true])
        // Match Erosion's document-picker compatibility fix: SwiftUI's importer
        // must receive a copied URL so custom .tendies/.passthm archives remain readable.
        VehicleDocumentPickerCompatibility.installOnce()
        // Resolve the effective App Group from the signed installation. SideStore
        // may rewrite the group identifier in the final signed entitlements.
        group = wq.getAppGroup()
        DialerPasscodePrefix.scanAtAppLaunch()
        setvbuf(stdout, nil, _IONBF, 0)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
    }
}



/// Mirrors Erosion's UIDocumentPickerController fix for importing archive files.
private enum VehicleDocumentPickerCompatibility {
    private static var didInstall = false

    static func installOnce() {
        guard !didInstall else { return }
        didInstall = true
        guard
            let original = class_getInstanceMethod(
                UIDocumentPickerViewController.self,
                #selector(UIDocumentPickerViewController.init(forOpeningContentTypes:asCopy:))
            ),
            let replacement = class_getInstanceMethod(
                UIDocumentPickerViewController.self,
                #selector(UIDocumentPickerViewController.vehicle_fix_init(forOpeningContentTypes:asCopy:))
            ) else { return }
        method_exchangeImplementations(original, replacement)
    }
}

private extension UIDocumentPickerViewController {
    @objc func vehicle_fix_init(forOpeningContentTypes contentTypes: [UTType], asCopy: Bool) -> UIDocumentPickerViewController {
        return vehicle_fix_init(forOpeningContentTypes: contentTypes, asCopy: true)
    }
}
