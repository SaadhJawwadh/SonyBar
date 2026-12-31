import SwiftUI
import AppKit
import Combine
import QuartzCore

/// Shared navigation state for the inline popover views.
@MainActor
public final class PopoverNavigationState: ObservableObject {
    @Published public var showingSettings: Bool = false
    @Published public var selectedSettingsTab: SettingsTab = .general

    public init() {}
}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

struct StatusItemPresentation: Equatable, Sendable {
    let isVisible: Bool
    let isConnected: Bool
    let symbolName: String
    let batteryText: String?
    let isCharging: Bool
    let style: MenuBarDisplayStyle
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

    var body: some View {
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
    private var backdropView: NSView?
    private var legacyEffectView: NSVisualEffectView?
    private var scrollView: NSScrollView?
    private var documentView: FlippedDocumentView?
    private var hostingView: NSHostingView<AnyView>?

    private var forceRevealMenuBar: Bool = false
    private var lastMeasuredHeight: CGFloat = 0
    private var lastPresentation: StatusItemPresentation?
    private var symbolCache: [String: NSImage] = [:]
    private var visibilityGeneration: UInt = 0

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func makePresentation(
        devices: [SonyDevice],
        selectedDeviceID: String?,
        style: MenuBarDisplayStyle,
        visibility: MenuBarVisibility,
        isAnyConnectedDeviceActiveAudioOutput: Bool,
        forceRevealMenuBar: Bool
    ) -> StatusItemPresentation {
        let active: SonyDevice? = {
            if let id = selectedDeviceID, let match = devices.first(where: { $0.id == id }) {
                return match
            }
            return devices.first(where: { $0.isConnected }) ?? devices.first
        }()

        let hasConnected = devices.contains(where: { $0.isConnected })
        let isVisible: Bool
        switch visibility {
        case .always:
            isVisible = true
        case .whenConnected:
            isVisible = forceRevealMenuBar || hasConnected
        case .whenActiveAudioOutput:
            isVisible = forceRevealMenuBar || (hasConnected && isAnyConnectedDeviceActiveAudioOutput)
        }

        if let active, active.isConnected {
            return StatusItemPresentation(
                isVisible: isVisible,
                isConnected: true,
                symbolName: active.formFactor.sfSymbolName,
                batteryText: active.battery.compactLabel,
                isCharging: active.battery.isAnyCharging,
                style: style
            )
        }

        return StatusItemPresentation(
            isVisible: isVisible,
            isConnected: false,
            symbolName: "headphones",
            batteryText: nil,
            isCharging: false,
            style: style
        )
    }

    static func makePresentation(
        devices: [SonyDevice],
        selectedDeviceID: String?,
        style: MenuBarDisplayStyle,
        hideIconWhenDisconnected: Bool,
        forceRevealMenuBar: Bool
    ) -> StatusItemPresentation {
        makePresentation(
            devices: devices,
            selectedDeviceID: selectedDeviceID,
            style: style,
            visibility: hideIconWhenDisconnected ? .whenConnected : .always,
            isAnyConnectedDeviceActiveAudioOutput: false,
            forceRevealMenuBar: forceRevealMenuBar
        )
    }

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
        closePopover(animated: false)
        monitors.clear()
        cancellables.removeAll()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        panel = nil
        backdropView = nil
        legacyEffectView = nil
        scrollView = nil
        documentView = nil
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

        let scroll = NSScrollView(frame: initialBounds)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = SonyBarTheme.popoverCornerRadius
        scroll.layer?.cornerCurve = .continuous
        scroll.layer?.masksToBounds = true
        scroll.autoresizingMask = [.width, .height]

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView(frame: initialBounds)
            glassView.style = .regular
            glassView.cornerRadius = SonyBarTheme.popoverCornerRadius
            glassView.autoresizingMask = [.width, .height]
            glassView.contentView = scroll
            containerView.addSubview(glassView)
            self.backdropView = glassView
            self.legacyEffectView = nil
        } else {
            let effectView = makeLegacyEffectView(frame: initialBounds)
            effectView.addSubview(scroll)
            containerView.addSubview(effectView)
            self.backdropView = effectView
            self.legacyEffectView = effectView
        }
        #else
        let effectView = makeLegacyEffectView(frame: initialBounds)
        effectView.addSubview(scroll)
        containerView.addSubview(effectView)
        self.backdropView = effectView
        self.legacyEffectView = effectView
        #endif

        let document = FlippedDocumentView(frame: initialBounds)
        scroll.documentView = document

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
        hosting.autoresizingMask = []
        document.addSubview(hosting)

        self.panel = panel
        self.scrollView = scroll
        self.documentView = document
        self.hostingView = hosting
        updateLegacyBorderColor()
    }

    private func makeLegacyEffectView(frame: NSRect) -> NSVisualEffectView {
        let effectView = NSVisualEffectView(frame: frame)
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = SonyBarTheme.popoverCornerRadius
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        effectView.autoresizingMask = [.width, .height]
        return effectView
    }

    private func updateLegacyBorderColor() {
        guard let effectView = legacyEffectView, let panel else { return }
        let isDark = panel.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let borderColor: NSColor
        if highContrast {
            borderColor = isDark ? .white.withAlphaComponent(0.28) : .black.withAlphaComponent(0.22)
        } else {
            borderColor = isDark ? .white.withAlphaComponent(0.14) : .black.withAlphaComponent(0.08)
        }
        effectView.layer?.borderWidth = 0.75
        effectView.layer?.borderColor = borderColor.cgColor
    }

    private func scrollToTop() {
        guard let scrollView else { return }
        let clipView = scrollView.contentView
        clipView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(clipView)
    }

    private func isAnyConnectedDeviceActiveAudioOutput(
        devices: [SonyDevice],
        outputName: String,
        outputUID: String
    ) -> Bool {
        devices.contains { device in
            device.isConnected && AudioDeviceMatcher.matches(
                targetName: device.name,
                targetBluetoothAddress: device.id,
                candidateName: outputName,
                candidateUID: outputUID
            ) != nil
        }
    }

    private func bindState() {
        let bluetoothStream = Publishers.CombineLatest(bluetooth.$devices, bluetooth.$selectedDeviceID)
        let settingsStream = Publishers.CombineLatest(settings.$menuBarDisplayStyle, settings.$menuBarVisibility)
        let audioStream = Publishers.CombineLatest(systemAudio.$currentOutputDeviceName, systemAudio.$currentOutputDeviceUID)

        Publishers.CombineLatest3(bluetoothStream, settingsStream, audioStream)
            .map { [weak self] btState, settingsState, audioState in
                let (devices, selectedDeviceID) = btState
                let (style, visibility) = settingsState
                let (outputName, outputUID) = audioState
                let isActiveOutput = self?.isAnyConnectedDeviceActiveAudioOutput(
                    devices: devices,
                    outputName: outputName,
                    outputUID: outputUID
                ) ?? false
                return Self.makePresentation(
                    devices: devices,
                    selectedDeviceID: selectedDeviceID,
                    style: style,
                    visibility: visibility,
                    isAnyConnectedDeviceActiveAudioOutput: isActiveOutput,
                    forceRevealMenuBar: self?.forceRevealMenuBar ?? false
                )
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] presentation in
                self?.applyStatusItem(presentation)
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(navigation.$showingSettings, navigation.$selectedSettingsTab)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                guard let self else { return }
                self.scrollToTop()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.panel?.isVisible == true else { return }
                    self.scrollToTop()
                    let measured = self.hostingView?.fittingSize.height ?? 0
                    let target = measured > 40 ? measured : self.lastMeasuredHeight
                    if target > 0 {
                        self.positionAndResizePanel(targetHeight: target, animated: !self.reduceMotion)
                    }
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Status Item Rendering

    private func refreshStatusItem() {
        let isActiveOutput = isAnyConnectedDeviceActiveAudioOutput(
            devices: bluetooth.devices,
            outputName: systemAudio.currentOutputDeviceName,
            outputUID: systemAudio.currentOutputDeviceUID
        )
        let presentation = Self.makePresentation(
            devices: bluetooth.devices,
            selectedDeviceID: bluetooth.selectedDeviceID,
            style: settings.menuBarDisplayStyle,
            visibility: settings.menuBarVisibility,
            isAnyConnectedDeviceActiveAudioOutput: isActiveOutput,
            forceRevealMenuBar: forceRevealMenuBar
        )
        applyStatusItem(presentation)
    }

    private func applyStatusItem(_ presentation: StatusItemPresentation) {
        guard let item = statusItem else { return }
        guard presentation != lastPresentation else { return }
        lastPresentation = presentation

        if item.isVisible != presentation.isVisible {
            item.isVisible = presentation.isVisible
        }
        if !presentation.isVisible {
            closePopover(animated: false)
        }

        guard let button = item.button else { return }

        if presentation.isConnected {
            let iconImage = templateSymbol(presentation.symbolName, pointSize: 13.5, weight: .medium)
            let batteryText = presentation.batteryText
            let isCharging = presentation.isCharging

            button.alphaValue = 1.0

            switch presentation.style {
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
        let key = "\(name)|\(pointSize)|\(weight.rawValue)"
        if let cached = symbolCache[key] {
            return cached
        }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "SonyBar")?.withSymbolConfiguration(config)
        image?.isTemplate = true
        if let image {
            symbolCache[key] = image
        }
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
        closePopover(animated: false)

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

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchorButton.bounds.maxY + 4), in: anchorButton)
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

        visibilityGeneration &+= 1
        systemAudio.refresh()
        updateLegacyBorderColor()
        hostingView?.layoutSubtreeIfNeeded()

        let measured = hostingView?.fittingSize.height ?? 0
        let initialHeight = measured > 40 ? measured : (lastMeasuredHeight > 40 ? lastMeasuredHeight : 280)
        positionAndResizePanel(targetHeight: initialHeight, animated: false)
        scrollToTop()

        NSApp.activate()
        if !reduceMotion {
            let targetOrigin = panel.frame.origin
            panel.alphaValue = 0
            panel.setFrameOrigin(NSPoint(x: targetOrigin.x, y: targetOrigin.y + 8))
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(nil)
            panel.invalidateShadow()

            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                context.allowsImplicitAnimation = true
                panel.animator().alphaValue = 1
                panel.animator().setFrameOrigin(targetOrigin)
            }
        } else {
            panel.alphaValue = 1
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(nil)
            panel.invalidateShadow()
        }
        button.highlight(true)

        installDismissMonitors()

        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel?.isVisible == true else { return }
            let settled = self.lastMeasuredHeight > 0
                ? self.lastMeasuredHeight
                : (self.hostingView?.fittingSize.height ?? initialHeight)
            self.positionAndResizePanel(targetHeight: settled, animated: !self.reduceMotion)
            self.scrollToTop()
        }
    }

    func closePopover(animated: Bool = true) {
        visibilityGeneration &+= 1
        let closeGen = visibilityGeneration
        statusItem?.button?.highlight(false)
        monitors.clear()

        let finishClose: () -> Void = { [weak self] in
            guard let self, self.visibilityGeneration == closeGen else { return }
            self.panel?.orderOut(nil)
            self.panel?.alphaValue = 1
            if self.forceRevealMenuBar {
                self.forceRevealMenuBar = false
                self.refreshStatusItem()
            }
        }

        if let panel, panel.isVisible, animated, !reduceMotion {
            let targetOrigin = NSPoint(x: panel.frame.origin.x, y: panel.frame.origin.y + 4)
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.11
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                context.allowsImplicitAnimation = true
                panel.animator().alphaValue = 0
                panel.animator().setFrameOrigin(targetOrigin)
            }, completionHandler: {
                Task { @MainActor in
                    finishClose()
                }
            })
        } else {
            finishClose()
        }
    }

    private func resizePanel(toHeight rawHeight: CGFloat) {
        guard rawHeight > 0 else { return }
        lastMeasuredHeight = rawHeight
        guard let panel, panel.isVisible else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel?.isVisible == true else { return }
            self.positionAndResizePanel(targetHeight: self.lastMeasuredHeight, animated: !self.reduceMotion)
        }
    }

    private func positionAndResizePanel(targetHeight: CGFloat, animated: Bool = true) {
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
        let maxAllowedHeight = max(240, floor(anchorTopY - visible.minY - 12))
        let naturalHeight = max(120, ceil(targetHeight))
        let clampedHeight = min(naturalHeight, maxAllowedHeight)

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
            let contentBounds = NSRect(origin: .zero, size: newFrame.size)
            if animated && panel.isVisible && !reduceMotion {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.22
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                    context.allowsImplicitAnimation = true
                    panel.animator().setFrame(newFrame, display: true)
                    panel.contentView?.frame = contentBounds
                    backdropView?.frame = contentBounds
                    scrollView?.frame = contentBounds
                }, completionHandler: {
                    Task { @MainActor [weak self] in
                        self?.panel?.invalidateShadow()
                    }
                })
            } else {
                panel.setFrame(newFrame, display: true)
                panel.contentView?.frame = contentBounds
                backdropView?.frame = contentBounds
                scrollView?.frame = contentBounds
                panel.invalidateShadow()
            }
        }

        documentView?.frame = NSRect(x: 0, y: 0, width: width, height: max(naturalHeight, clampedHeight))
        hostingView?.frame = NSRect(x: 0, y: 0, width: width, height: naturalHeight)
        scrollView?.hasVerticalScroller = naturalHeight > clampedHeight
        if naturalHeight <= clampedHeight {
            scrollToTop()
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
