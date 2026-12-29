import SwiftUI
import AppKit

// MARK: - Theme Constants

/// Shared layout and motion metrics for SonyBar's native macOS Control Center popover and Settings window.
public enum SonyBarTheme {
    public static let popoverWidth: CGFloat = 308
    public static let settingsWindowWidth: CGFloat = 500
    public static let settingsWindowHeight: CGFloat = 430
    public static let horizontalPadding: CGFloat = 12
    public static let controlCornerRadius: CGFloat = 8
    public static let snappySpring: Animation = .snappy(duration: 0.2)
}

// MARK: - Structural Primitives

/// Subtle inset horizontal divider matching macOS Control Center menus.
public struct ControlCenterDivider: View {
    public init() {}

    public var body: some View {
        Divider()
            .opacity(0.65)
            .padding(.horizontal, SonyBarTheme.horizontalPadding)
    }
}

/// Clean macOS Control Center section heading with optional trailing accessory content.
public struct SectionHeader<Trailing: View>: View {
    private let title: String
    private let trailing: Trailing

    public init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    public init(_ title: String) {
        self.init(title) {
            EmptyView()
        }
    }
}

/// Circular macOS Control Center icon badge (accent-filled when active, translucent gray when inactive).
public struct ControlCenterCircleIcon: View {
    private let systemName: String
    private let isActive: Bool
    private let size: CGFloat

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(systemName: String, isActive: Bool, size: CGFloat = 34) {
        self.systemName = systemName
        self.isActive = isActive
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(isActive ? Color.accentColor : Color.primary.opacity(0.08))
            Circle()
                .strokeBorder(
                    isActive
                        ? Color.white.opacity(colorSchemeContrast == .increased ? 0.35 : 0.14)
                        : Color.primary.opacity(colorSchemeContrast == .increased ? 0.2 : 0.06),
                    lineWidth: 0.5
                )
            Image(systemName: systemName)
                .font(.system(size: size * 0.45, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isActive ? Color.white : Color.secondary)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Native Control Center Rows

/// Full-width native macOS menu action row with smooth hover highlight and optional trailing content.
public struct ControlCenterMenuRow<Trailing: View>: View {
    private let title: String
    private let systemImage: String?
    private let leadingTint: Color?
    private let action: () -> Void
    private let trailing: Trailing

    public init(
        _ title: String,
        systemImage: String? = nil,
        leadingTint: Color? = nil,
        action: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.systemImage = systemImage
        self.leadingTint = leadingTint
        self.action = action
        self.trailing = trailing()
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .regular))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(leadingTint ?? Color.secondary)
                        .frame(width: 18, alignment: .center)
                }

                Text(title)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                trailing
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(ControlCenterRowButtonStyle())
    }
}

extension ControlCenterMenuRow where Trailing == AnyView {
    public init(
        _ title: String,
        systemImage: String? = nil,
        shortcut: String? = nil,
        trailingSystemImage: String? = nil,
        badgeColor: Color? = nil,
        leadingTint: Color? = nil,
        action: @escaping () -> Void
    ) {
        self.init(title, systemImage: systemImage, leadingTint: leadingTint, action: action) {
            AnyView(
                HStack(spacing: 6) {
                    if let badgeColor {
                        Circle()
                            .fill(badgeColor)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                    }
                    if let shortcut, !shortcut.isEmpty {
                        Text(shortcut)
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(.tertiary)
                    }
                    if let trailingSystemImage {
                        Image(systemName: trailingSystemImage)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            )
        }
    }
}

private struct ControlCenterRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ControlCenterRowBody(configuration: configuration)
    }
}

private struct ControlCenterRowBody: View {
    let configuration: ButtonStyleConfiguration

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fillColor: Color {
        guard isEnabled else { return .clear }
        if configuration.isPressed { return Color.primary.opacity(0.13) }
        if isHovered { return Color.primary.opacity(0.08) }
        return .clear
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

        configuration.label
            .background {
                shape.fill(fillColor)
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1.0 : 0.5)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Clean single-line Control Center toggle row with aligned mini macOS switch.
public struct ControlCenterToggleRow: View {
    private let title: String
    private let systemImage: String
    @Binding private var isOn: Bool

    public init(_ title: String, systemImage: String, isOn: Binding<Bool>) {
        self.title = title
        self.systemImage = systemImage
        self._isOn = isOn
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .center)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            Spacer(minLength: 8)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel(title)
        }
        .frame(minHeight: 26)
    }
}

// MARK: - Button Styles

/// Pill segment style used inside unified translucent Control Center tracks.
public struct ControlCenterSegmentButtonStyle: ButtonStyle {
    private let isSelected: Bool
    private let cornerRadius: CGFloat
    private let selectedColor: Color

    public init(
        isSelected: Bool,
        cornerRadius: CGFloat = SonyBarTheme.controlCornerRadius,
        selectedColor: Color = .accentColor
    ) {
        self.isSelected = isSelected
        self.cornerRadius = cornerRadius
        self.selectedColor = selectedColor
    }

    public func makeBody(configuration: Configuration) -> some View {
        ControlCenterSegmentBody(
            configuration: configuration,
            isSelected: isSelected,
            cornerRadius: cornerRadius,
            selectedColor: selectedColor
        )
    }
}

private struct ControlCenterSegmentBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    let cornerRadius: CGFloat
    let selectedColor: Color

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var fillColor: Color {
        if isSelected {
            if !isEnabled { return selectedColor.opacity(0.55) }
            if configuration.isPressed { return selectedColor.opacity(0.86) }
            return isHovered ? selectedColor.opacity(0.95) : selectedColor
        }
        if !isEnabled { return .clear }
        if configuration.isPressed { return Color.primary.opacity(0.12) }
        return isHovered ? Color.primary.opacity(0.07) : .clear
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        configuration.label
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background {
                shape
                    .fill(fillColor)
                    .shadow(
                        color: isSelected ? Color.black.opacity(0.12) : .clear,
                        radius: isSelected ? 2 : 0,
                        x: 0,
                        y: isSelected ? 1 : 0
                    )
            }
            .overlay {
                if colorSchemeContrast == .increased && isSelected {
                    shape
                        .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.75)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.98 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.5)
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: isSelected)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Subtle rounded toolbar/inline icon button style.
public struct HoverIconButtonStyle: ButtonStyle {
    private let size: CGFloat
    private let cornerRadius: CGFloat

    public init(size: CGFloat = 22, cornerRadius: CGFloat = 5) {
        self.size = size
        self.cornerRadius = cornerRadius
    }

    public func makeBody(configuration: Configuration) -> some View {
        HoverIconBody(
            configuration: configuration,
            size: size,
            cornerRadius: cornerRadius
        )
    }
}

private struct HoverIconBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let cornerRadius: CGFloat

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var backgroundFill: Color {
        guard isEnabled else { return .clear }
        if configuration.isPressed { return Color.primary.opacity(0.14) }
        if isHovered { return Color.primary.opacity(0.085) }
        return .clear
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        configuration.label
            .frame(width: size, height: size)
            .foregroundStyle(isHovered && isEnabled ? Color.primary : Color.secondary)
            .background {
                shape.fill(backgroundFill)
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.93 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.45)
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

// MARK: - Status Indicator

/// Compact live status dot with an optional subtle pulsing halo ring.
public struct StatusDot: View {
    private let color: Color
    private let size: CGFloat
    private let isPulsing: Bool

    @State private var pulseExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(color: Color, size: CGFloat = 7, isPulsing: Bool = false) {
        self.color = color
        self.size = size
        self.isPulsing = isPulsing
    }

    public var body: some View {
        ZStack {
            if isPulsing && !reduceMotion {
                Circle()
                    .stroke(color.opacity(pulseExpanded ? 0.0 : 0.65), lineWidth: 1.25)
                    .frame(width: size, height: size)
                    .scaleEffect(pulseExpanded ? 2.15 : 1.0)
                    .transition(.identity)
                    .allowsHitTesting(false)
            }
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear {
            syncPulse(active: isPulsing)
        }
        .onChange(of: isPulsing) { _, newValue in
            syncPulse(active: newValue)
        }
        .onChange(of: reduceMotion) { _, _ in
            syncPulse(active: isPulsing)
        }
    }

    private func syncPulse(active: Bool) {
        if active && !reduceMotion {
            guard !pulseExpanded else { return }
            withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) {
                pulseExpanded = true
            }
        } else {
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) {
                pulseExpanded = false
            }
        }
    }
}

// MARK: - Battery Helpers

/// Semantic SF Symbol and color helpers for headphone battery readouts.
public enum BatteryVisuals {
    public static func symbolName(level: Int?, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        guard let level else { return "battery.0percent" }
        if level >= 85 { return "battery.100percent" }
        if level >= 60 { return "battery.75percent" }
        if level >= 35 { return "battery.50percent" }
        if level >= 15 { return "battery.25percent" }
        return "battery.0percent"
    }

    public static func tintColor(level: Int?) -> Color {
        guard let level else { return .secondary }
        if level > 40 { return .green }
        if level >= 21 { return .orange }
        return .red
    }
}

/// Borderless 3pt continuous capsule progress track for battery levels.
public struct SlimBatteryBar: View {
    private let level: Int?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(level: Int?) {
        self.level = level
    }

    private var clampedLevel: Int? {
        guard let level else { return nil }
        return min(max(level, 0), 100)
    }

    public var body: some View {
        let shape = Capsule(style: .continuous)
        let tint = BatteryVisuals.tintColor(level: clampedLevel)

        GeometryReader { geometry in
            let width = geometry.size.width
            let fillWidth: CGFloat = {
                guard let value = clampedLevel, value > 0, width > 0 else { return 0 }
                return min(width, max(3, width * CGFloat(value) / 100.0))
            }()

            ZStack(alignment: .leading) {
                shape
                    .fill(Color.primary.opacity(0.11))
                if fillWidth > 0 {
                    shape
                        .fill(tint)
                        .frame(width: fillWidth)
                }
            }
            .clipShape(shape)
        }
        .frame(height: 3)
        .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: clampedLevel)
        .accessibilityHidden(true)
    }
}

// MARK: - KeyCap Badge (Settings Shortcuts Reference)

/// Compact monospaced keycap badge used in Settings → Global Shortcuts.
public struct KeyCapBadge: View {
    private let text: String
    private let inverted: Bool

    public init(_ text: String, inverted: Bool = false) {
        self.text = text
        self.inverted = inverted
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)

        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .lineLimit(1)
            .padding(.horizontal, text.count == 1 ? 4.5 : 5.5)
            .padding(.vertical, 1.5)
            .frame(minWidth: 16, minHeight: 16)
            .foregroundStyle(inverted ? Color.white.opacity(0.95) : Color.secondary)
            .background {
                shape.fill(inverted ? Color.white.opacity(0.18) : Color.primary.opacity(0.06))
            }
            .overlay {
                shape
                    .strokeBorder(
                        inverted ? Color.white.opacity(0.28) : Color.primary.opacity(0.14),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Settings Window Lifecycle Bridge

/// Promotes SonyBar to a regular app while Settings is open so the window stays focused and appears in Cmd-Tab,
/// then restores `.accessory` mode when that Settings window closes.
public struct SettingsWindowAccessor: NSViewRepresentable {
    public init() {}

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> SettingsHostView {
        let view = SettingsHostView()
        let coordinator = context.coordinator
        view.onAttachToWindow = { window in
            coordinator.attach(to: window)
        }
        return view
    }

    public func updateNSView(_ nsView: SettingsHostView, context: Context) {}

    public final class SettingsHostView: NSView {
        var onAttachToWindow: (@MainActor (NSWindow) -> Void)?

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onAttachToWindow?(window)
            }
        }
    }

    private final class ObserverStorage: @unchecked Sendable {
        private let lock = NSLock()
        private var tokens: [NSObjectProtocol] = []
        private weak var observedWindow: NSWindow?

        func replace(for window: NSWindow, with newTokens: [NSObjectProtocol]) {
            let oldTokens: [NSObjectProtocol]
            lock.lock()
            if observedWindow === window {
                lock.unlock()
                for token in newTokens {
                    NotificationCenter.default.removeObserver(token)
                }
                return
            }
            oldTokens = tokens
            tokens = newTokens
            observedWindow = window
            lock.unlock()
            for token in oldTokens {
                NotificationCenter.default.removeObserver(token)
            }
        }

        func clear() {
            let oldTokens: [NSObjectProtocol]
            lock.lock()
            oldTokens = tokens
            tokens = []
            observedWindow = nil
            lock.unlock()
            for token in oldTokens {
                NotificationCenter.default.removeObserver(token)
            }
        }
    }

    @MainActor
    public final class Coordinator {
        private let storage = ObserverStorage()
        private weak var attachedWindow: NSWindow?

        func attach(to window: NSWindow) {
            let isNewWindow = attachedWindow !== window
            attachedWindow = window

            if isNewWindow {
                let closeObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.willCloseNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        _ = self
                        NSApp.setActivationPolicy(.accessory)
                    }
                }
                let becomeKeyObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didBecomeKeyNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        _ = self
                        if NSApp.activationPolicy() != .regular {
                            NSApp.setActivationPolicy(.regular)
                        }
                    }
                }
                storage.replace(for: window, with: [closeObserver, becomeKeyObserver])
            }

            if NSApp.activationPolicy() != .regular {
                NSApp.setActivationPolicy(.regular)
            }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }

        deinit {
            storage.clear()
        }
    }
}
