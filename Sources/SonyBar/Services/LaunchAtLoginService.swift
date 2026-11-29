import Foundation
import ServiceManagement

@MainActor
public final class LaunchAtLoginService: ObservableObject {
    @Published public var isEnabled: Bool = false

    public init() { refresh() }

    public func refresh() {
        isEnabled = (SMAppService.mainApp.status == .enabled)
    }

    public func setEnabled(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("[SonyBar] LaunchAtLogin toggle failed: \(error.localizedDescription)")
        }
        refresh()
    }
}
