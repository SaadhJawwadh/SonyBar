import SwiftUI
import AppKit
import Combine

/// Shared navigation state for the inline popover views.
@MainActor
public final class PopoverNavigationState: ObservableObject {
    @Published public var showingSettings: Bool = false
    @Published public var selectedSettingsTab: SettingsTab = .general

    public init() {}
}

/// Borderless floating panel that can accept keyboard shortcuts without stealing active-app status.
final class SonyBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

private struct PopoverHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

/// Lock-guarded storage for event monitors and workspace observers so nonisolated `deinit`
/// can safely clean up under Swift 5.9 and Swift 6 concurrency checking.
private final class MonitorStorage: @unchecked Sendable {
    private let lock = NSLock()
    private var globalMouseMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?

    func replace(globalMouseMonitor: Any?, workspaceObserver: NSObjectProtocol?) {
        let oldMouse: Any?
        let oldWorkspace: NSObjectProtocol?
        lock.lock()
        oldMouse = self.globalMouseMonitor
        oldWorkspace = self.workspaceObserver
        self.globalMouseMonitor = globalMouseMonitor
        self.workspaceObserver = workspaceObserver
        lock.unlock()

        if let oldMouse {
            NSEvent.removeMonitor(oldMouse)
        }
        if let oldWorkspace {
            NotificationCenter.default.removeObserver(oldWorkspace)
        }
    }

    func clear() {
        replace(globalMouseMonitor: nil, workspaceObserver: nil)
    }
}

private struct PopoverRootContainer<Content: View>: View {
    let content: Content
    let onHeightChange: (CGFloat) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SonyBarTheme.popoverCornerRadius, style: .continuous)

        content
            .frame(width: SonyBarTheme.popoverWidth, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .preference(key: PopoverHeightPreferenceKey.self, value: proxy.size.height)
                }
            }
            .onPreferenceChange(PopoverHeightPreferenceKey.self) { height in
                onHeightChange(height)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(borderColor, lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
    }

    private var borderColor: Color {
        if colorSchemeContrast == .increased {
            return colorScheme == .dark ? Color.white.opacity(0.28) : Color.black.opacity(0.22)
        }
        return colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
    }
}

/// Manages the native macOS `NSStatusItem` and top-anchored, rounded, frosted `NSPanel`.
@MainActor
final class StatusBarPopoverController: NSObject {
    private let bluetooth: BluetoothManager
    private let settings: AppSettings
    private let announcements: AnnouncementService
    private let launchAtLogin: LaunchAtLoginService
    private let systemAudio: SystemAudioService
    private let updater: UpdateService
    private let diagnostics: DiagnosticsLogger
    private let hotkeys: HotkeyService
    private let navigation = PopoverNavigationState()

    private let monitors = MonitorStorage()
    private var cancellables: Set<AnyCancellable> = []

    private var statusItem: NSStatusItem?
    private var panel: SonyBarPanel?
    private var visualEffectView: NSVisualEffectView?
    private var hostingView: NSHostingView<AnyView>?

    private var forceRevealMenuBar: Bool = false
    private var lastMeasuredHeight: CGFloat = 0

    init(
        bluetooth: BluetoothManager,
        settings: AppSettings,
        announcements: AnnouncementService,
        launchAtLogin: LaunchAtLoginService,
        systemAudio: SystemAudioService,
        updater: UpdateService,
        diagnostics: DiagnosticsLogger,
        hotkeys: HotkeyService
    ) {
        self.bluetooth = bluetooth
        self.settings = settings
        self.announcements = announcements
        self.launchAtLogin = launchAtLogin
        self.systemAudio = systemAudio
        self.updater = updater
        self.diagnostics = diagnostics
        self.hotkeys = hotkeys
        super.init()
    }

    func start() {
        setupStatusItem()
        setupPanel()
        bindState()
        refreshStatusItem()
    }

    func handleReopen() {
        forceRevealMenuBar = true
        refreshStatusItem()
        openPopover()
    }

    func tearDown() {
        closePopover()
        monitors.clear()
        cancellables.removeAll()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        panel = nil
        visualEffectView = nil
        hostingView = nil
    }

    deinit {
        monitors.clear()
    }

    // MARK: - Setup

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "SonyBar"
        }
        statusItem = item
    }

    private func setupPanel() {
        let panel = SonyBarPanel(
            contentRect: NSRect(x: 0, y: 0, width: SonyBarTheme.popoverWidth, height: 320),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.animationBehavior = .none

        let initialBounds = NSRect(x: 0, y: 0, width: SonyBarTheme.popoverWidth, height: 320)

        let containerView = NSView(frame: initialBounds)
        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = NSColor.clear.cgColor
        containerView.layer?.isOpaque = false
        panel.contentView = containerView

        let effectView = NSVisualEffectView(frame: initialBounds)
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = SonyBarTheme.popoverCornerRadius
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        effectView.autoresizingMask = [.width, .height]
        containerView.addSubview(effectView)

        let rootView = PopoverRootContainer(
            content: MenuBarPopoverView(
                bluetooth: bluetooth,
                settings: settings,
                announcements: announcements,
                launchAtLogin: launchAtLogin,
                systemAudio: systemAudio,
                updater: updater,
                diagnostics: diagnostics,
                hotkeys: hotkeys,
                navigation: navigation,
                onDismissPopover: { [weak self] in
                    self?.closePopover()
                }
            ),
            onHeightChange: { [weak self] height in
                self?.resizePanel(toHeight: height)
            }
        )

        let hosting = NSHostingView(rootView: AnyView(rootView))
        hosting.sizingOptions = []
        hosting.frame = initialBounds
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.isOpaque = false
        hosting.autoresizingMask = [.width, .height]
        effectView.addSubview(hosting)

        self.panel = panel
        self.visualEffectView = effectView
        self.hostingView = hosting
    }

    private func bindState() {
        bluetooth.$devices
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshStatusItem()
            }
            .store(in: &cancellables)

        bluetooth.$selectedDeviceID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshStatusItem()
            }
            .store(in: &cancellables)

        settings.$menuBarDisplayStyle
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshStatusItem()
            }
            .store(in: &cancellables)

        settings.$hideIconWhenDisconnected
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshStatusItem()
            }
            .store(in: &cancellables)
    }

    // MARK: - Status Item Rendering

    private func refreshStatusItem() {
        guard let item = statusItem else { return }
        let shouldBeVisible = forceRevealMenuBar
            || !settings.hideIconWhenDisconnected
            || bluetooth.hasConnectedDevice
        if item.isVisible != shouldBeVisible {
            item.isVisible = shouldBeVisible
        }
        if !shouldBeVisible {
            closePopover()
        }

        guard let button = item.button else { return }

        if let active = bluetooth.selectedDevice, active.isConnected {
            let symbolName = active.formFactor.sfSymbolName
            let iconImage = templateSymbol(symbolName, pointSize: 13.5, weight: .medium)
            let batteryText = active.battery.compactLabel
            let isCharging = active.battery.isAnyCharging

            button.alphaValue = 1.0

            switch settings.menuBarDisplayStyle {
            case .iconAndBattery:
                button.image = iconImage
                if let batteryText {
                    button.imagePosition = .imageLeading
                    button.attributedTitle = makeBatteryAttributedTitle(batteryText, charging: isCharging, leadingSpace: true)
                } else {
                    button.imagePosition = .imageOnly
                    button.attributedTitle = NSAttributedString(string: "")
                }

            case .iconOnly:
                button.image = iconImage
                button.imagePosition = .imageOnly
                button.attributedTitle = NSAttributedString(string: "")

            case .compact:
                if let batteryText {
                    button.image = nil
                    button.imagePosition = .noImage
                    button.attributedTitle = makeBatteryAttributedTitle(batteryText, charging: isCharging, leadingSpace: false)
                } else {
                    button.image = iconImage
                    button.imagePosition = .imageOnly
                    button.attributedTitle = NSAttributedString(string: "")
                }
            }
        } else {
            button.image = templateSymbol("headphones", pointSize: 13.5, weight: .medium)
            button.imagePosition = .imageOnly
            button.attributedTitle = NSAttributedString(string: "")
            button.alphaValue = 0.65
        }
    }

    private func templateSymbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "SonyBar")?.withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    private func makeBatteryAttributedTitle(_ text: String, charging: Bool, leadingSpace: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)

        if leadingSpace {
            result.append(NSAttributedString(string: " ", attributes: [.font: font]))
        }

        if charging, let bolt = templateSymbol("bolt.fill", pointSize: 8.5, weight: .bold) {
            let attachment = NSTextAttachment()
            attachment.image = bolt
            attachment.bounds = CGRect(x: 0, y: -0.5, width: bolt.size.width, height: bolt.size.height)
            result.append(NSAttributedString(attachment: attachment))
            result.append(NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 2)]))
        }

        result.append(NSAttributedString(string: text, attributes: [.font: font]))
        return result
    }

    // MARK: - Click & Context Menu

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            showContextMenu(anchorButton: sender)
            return
        }

        if panel?.isVisible == true {
            closePopover()
        } else {
            openPopover()
        }
    }

    private func showContextMenu(anchorButton: NSStatusBarButton) {
        guard let item = statusItem else { return }
        closePopover()

        let menu = NSMenu()

        let refreshItem = NSMenuItem(title: "Refresh Devices", action: #selector(handleContextRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(handleContextSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit SonyBar", action: #selector(handleContextQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        anchorButton.performClick(nil)
        item.menu = nil
    }

    @objc private func handleContextRefresh() {
        bluetooth.refreshPairedDevices(announceNewlyConnected: false)
        bluetooth.pollAllConnectedDevices()
        systemAudio.refresh()
    }

    @objc private func handleContextSettings() {
        navigation.selectedSettingsTab = updater.hasAvailableUpdate ? .updates : .general
        navigation.showingSettings = true
        openPopover()
    }

    @objc private func handleContextQuit() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: - Popover Presentation & Top-Anchored Sizing

    func openPopover() {
        guard let panel, let button = statusItem?.button else { return }

        systemAudio.refresh()

        if let hostingView {
            hostingView.frame = NSRect(x: 0, y: 0, width: SonyBarTheme.popoverWidth, height: 1000)
            hostingView.layoutSubtreeIfNeeded()
        }

        let measured = hostingView?.fittingSize.height ?? 0
        let initialHeight = measured > 40 ? measured : (lastMeasuredHeight > 0 ? lastMeasuredHeight : 280)
        positionAndResizePanel(targetHeight: initialHeight)

        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        button.highlight(true)

        installDismissMonitors()

        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel?.isVisible == true else { return }
            let settled = self.lastMeasuredHeight > 0
                ? self.lastMeasuredHeight
                : (self.hostingView?.fittingSize.height ?? initialHeight)
            self.positionAndResizePanel(targetHeight: settled)
        }
    }

    func closePopover() {
        panel?.orderOut(nil)
        statusItem?.button?.highlight(false)
        monitors.clear()
    }

    private func resizePanel(toHeight rawHeight: CGFloat) {
        guard rawHeight > 0 else { return }
        lastMeasuredHeight = rawHeight
        guard let panel, panel.isVisible else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel?.isVisible == true else { return }
            self.positionAndResizePanel(targetHeight: self.lastMeasuredHeight)
        }
    }

    private func positionAndResizePanel(targetHeight: CGFloat) {
        guard let panel,
              let button = statusItem?.button,
              let buttonWindow = button.window else {
            return
        }

        let screen = buttonWindow.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRectOnScreen = buttonWindow.convertToScreen(buttonRectInWindow)

        let width = SonyBarTheme.popoverWidth
        let anchorTopY = min(buttonRectOnScreen.minY - 6, visible.maxY - 6)
        let maxAllowedHeight = max(220, floor(anchorTopY - visible.minY - 12))
        let clampedHeight = min(max(120, ceil(targetHeight)), maxAllowedHeight)

        let centeredX = buttonRectOnScreen.midX - width / 2
        let clampedX = min(max(centeredX, visible.minX + 8), visible.maxX - width - 8)
        let originY = round(anchorTopY - clampedHeight)

        let newFrame = NSRect(x: round(clampedX), y: originY, width: width, height: clampedHeight)
        let current = panel.frame
        let changed = abs(current.origin.x - newFrame.origin.x) >= 0.5
            || abs(current.origin.y - newFrame.origin.y) >= 0.5
            || abs(current.size.width - newFrame.size.width) >= 0.5
            || abs(current.size.height - newFrame.size.height) >= 0.5

        if changed {
            panel.setFrame(newFrame, display: true)
            let contentBounds = NSRect(origin: .zero, size: newFrame.size)
            panel.contentView?.frame = contentBounds
            visualEffectView?.frame = contentBounds
            hostingView?.frame = contentBounds
            panel.invalidateShadow()
        }
    }

    private func installDismissMonitors() {
        let mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            guard let activatedPID, activatedPID != ownPID else { return }
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }

        monitors.replace(globalMouseMonitor: mouseMonitor, workspaceObserver: workspaceObserver)
    }
}
