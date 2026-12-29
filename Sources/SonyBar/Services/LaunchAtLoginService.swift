import Foundation
import Combine
import ServiceManagement

@MainActor
public final class LaunchAtLoginService: ObservableObject {
    @Published public var isEnabled: Bool = false
    @Published public private(set) var lastError: String?
    @Published public private(set) var requiresApproval: Bool = false

    public init() {
        refresh()
    }

    public func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = (status == .enabled)
        requiresApproval = (status == .requiresApproval)
    }

    public func setEnabled(_ enabled: Bool) {
        lastError = nil
        let status = SMAppService.mainApp.status
        do {
            if enabled {
                if status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if status == .enabled || status == .requiresApproval {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            lastError = error.localizedDescription
            NSLog("[SonyBar] LaunchAtLogin toggle failed: \(error.localizedDescription)")
        }
        refresh()
    }

    public func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
