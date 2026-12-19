import Foundation
import Combine

final class VehicleManager: ObservableObject {
    static let shared = VehicleManager()

    @Published var shouldRespring = false
    @Published private(set) var hasActiveAppGroup = false
    @Published private(set) var activeAppGroupIdentifier: String?

    func refreshAppGroupStatus() {
        let identifier = WorseQuery.resolvedAppGroupIdentifier()
        activeAppGroupIdentifier = identifier
        hasActiveAppGroup = identifier != nil
        group = identifier ?? WorseQuery.fallbackGroupIdentifier
    }

    private init() {}
}
