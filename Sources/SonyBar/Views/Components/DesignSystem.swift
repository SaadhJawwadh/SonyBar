import SwiftUI
import AppKit

// MARK: - Theme Constants

/// Shared layout, concentric radii, and spring physics for SonyBar's macOS Liquid Glass popover.
public enum SonyBarTheme {
    public static let popoverWidth: CGFloat = 348

    public static var popoverCornerRadius: CGFloat {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return 20 }
        #endif
        return 16
    }

    public static var cardCornerRadius: CGFloat {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return 14 }
        #endif
        return 12
    }

    public static let innerCornerRadius: CGFloat = 10

    public static let snappySpring: Animation = .spring(response: 0.26, dampingFraction: 0.84)
    public static let interactiveSpring: Animation = .spring(response: 0.22, dampingFraction: 0.78)
    public static let liquidSpring: Animation = .spring(response: 0.32, dampingFraction: 0.84)
}

// MARK: - Native Haptics

/// Lightweight macOS Force Touch trackpad haptic performer for tactile control snaps.
public enum SonyBarHaptics {
    public static func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    public static func selection() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

// MARK: - Adaptive Liquid Glass Button Modifier

extension View {
    @ViewBuilder
    public func sonyBarGlassButton(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else if prominent {
            self.buttonStyle(.borderedProminent)
        } else {
            self.buttonStyle(.bordered)
        }
        #else
        if prominent {
            self.buttonStyle(.borderedProminent)
        } else {
            self.buttonStyle(.bordered)
        }
        #endif
    }
}

// MARK: - Card Container

/// Translucent Control Center–style platter with delicate top-to-bottom specular rim lighting.
public struct SonyBarCard<Content: View>: View {
    public enum Prominence: Sendable {
        case standard
        case elevated
    }

    private let prominence: Prominence
    private let padding: CGFloat
    private let cornerRadius: CGFloat
    private let content: Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        prominence: Prominence = .standard,
        padding: CGFloat = 12,
        cornerRadius: CGFloat = SonyBarTheme.cardCornerRadius,
        @ViewBuilder content: () -> Content
    ) {
        self.prominence = prominence
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    private var fillColor: Color {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            switch prominence {
            case .elevated:
                return Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.34 : 0.56)
            case .standard:
                return Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.042)
            }
        }
        #endif
        switch prominence {
        case .elevated:
            return Color(nsColor: .controlBackgroundColor).opacity(0.68)
        case .standard:
            return Color.primary.opacity(0.055)
        }
    }

    private var specularBorderGradient: LinearGradient {
        let isIncreased = (colorSchemeContrast == .increased)
        let topOpacity: Double = {
            if isIncreased { return colorScheme == .dark ? 0.38 : 0.42 }
            if prominence == .elevated { return colorScheme == .dark ? 0.24 : 0.75 }
            return colorScheme == .dark ? 0.14 : 0.50
        }()
        let bottomOpacity: Double = {
            if isIncreased { return 0.20 }
            return colorScheme == .dark ? 0.06 : 0.08
        }()
        let topColor = colorScheme == .dark ? Color.white.opacity(topOpacity) : Color.white.opacity(topOpacity)
        let bottomColor = Color.primary.opacity(bottomOpacity)

        return LinearGradient(
            colors: [topColor, bottomColor],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape
                    .fill(fillColor)
                    .shadow(
                        color: prominence == .elevated ? Color.black.opacity(colorScheme == .dark ? 0.18 : 0.06) : .clear,
                        radius: prominence == .elevated ? 6 : 0,
                        x: 0,
                        y: prominence == .elevated ? 2 : 0
                    )
            }
            .overlay {
                shape
                    .strokeBorder(specularBorderGradient, lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Aligned Toggle Row

/// Full-width row keeping the macOS switch flush-aligned to the trailing edge.
public struct AlignedToggleRow: View {
    private let title: String
    private let systemImage: String?
    @Binding private var isOn: Bool

    public init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self.systemImage = nil
        self._isOn = isOn
    }

    public init(_ title: String, systemImage: String, isOn: Binding<Bool>) {
        self.title = title
        self.systemImage = systemImage
        self._isOn = isOn
    }

    public var body: some View {
        HStack(spacing: 8) {
            if let systemImage {
                HStack(spacing: 7) {
                    Image(systemName: systemImage)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.primary)
                        .frame(width: 16, alignment: .center)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                }
            } else {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Toggle(
                "",
                isOn: Binding(
                    get: { isOn },
                    set: { newValue in
                        if newValue != isOn {
                            SonyBarHaptics.tap()
                        }
                        isOn = newValue
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .focusEffectDisabled()
            .accessibilityLabel(title)
        }
        .frame(minHeight: 22)
    }
}

// MARK: - Liquid Glass Sliding Segmented Bar

/// Rounded sliding segmented bar with matched-geometry Liquid Glass lens on macOS 26+.
public struct PopoverSegmentedBar<Item: Hashable & Identifiable>: View {
    private let items: [Item]
    @Binding private var selection: Item
    private let title: (Item) -> String

    @Namespace private var segmentNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        items: [Item],
        selection: Binding<Item>,
        title: @escaping (Item) -> String
    ) {
        self.items = items
        self._selection = selection
        self.title = title
    }

    public var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) {
                segmentedTrack(useLiquidGlass: true)
            }
        } else {
            segmentedTrack(useLiquidGlass: false)
        }
        #else
        segmentedTrack(useLiquidGlass: false)
        #endif
    }

    private func segmentedTrack(useLiquidGlass: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = selection == item
                SegmentedBarButton(
                    label: title(item),
                    isSelected: isSelected,
                    useLiquidGlass: useLiquidGlass,
                    namespace: segmentNamespace,
                    action: {
                        guard selection != item else { return }
                        SonyBarHaptics.selection()
                        if reduceMotion {
                            selection = item
                        } else {
                            withAnimation(SonyBarTheme.liquidSpring) {
                                selection = item
                            }
                        }
                    }
                )
            }
        }
        .padding(3)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055)))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(colorSchemeContrast == .increased ? 0.20 : 0.06),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
    }
}

private struct SegmentedBarButton: View {
    let label: String
    let isSelected: Bool
    let useLiquidGlass: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let segmentText = Text(label)
            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .contentShape(Capsule(style: .continuous))

        Button(action: action) {
            styledSegment(segmentText)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func styledSegment<Label: View>(_ segmentText: Label) -> some View {
        #if compiler(>=6.2)
        if useLiquidGlass, #available(macOS 26.0, *) {
            segmentText
                .background {
                    if !isSelected && isHovered {
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(0.055))
                    }
                }
                .glassEffect(
                    isSelected ? .regular.interactive() : .identity,
                    in: Capsule(style: .continuous)
                )
        } else {
            segmentText.background { legacyBackground }
        }
        #else
        segmentText.background { legacyBackground }
        #endif
    }

    @ViewBuilder
    private var legacyBackground: some View {
        if isSelected {
            Capsule(style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.92))
                .shadow(color: Color.black.opacity(0.14), radius: 2.5, x: 0, y: 1)
                .matchedGeometryEffect(id: "activeSegment", in: namespace)
        } else if isHovered {
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.055))
        }
    }
}

// MARK: - Button Styles

/// Reusable tactile scale-on-press button style respecting Reduce Motion.
public struct TactilePressButtonStyle: ButtonStyle {
    private let pressedScale: CGFloat

    public init(pressedScale: CGFloat = 0.94) {
        self.pressedScale = pressedScale
    }

    public func makeBody(configuration: Configuration) -> some View {
        TactilePressBody(configuration: configuration, pressedScale: pressedScale)
    }
}

private struct TactilePressBody: View {
    let configuration: ButtonStyleConfiguration
    let pressedScale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .animation(reduceMotion ? nil : SonyBarTheme.interactiveSpring, value: configuration.isPressed)
    }
}

/// Subtle Liquid Glass hover/press icon button style for top-bar and inline utility icons.
public struct HoverIconButtonStyle: ButtonStyle {
    private let size: CGFloat
    private let cornerRadius: CGFloat

    public init(size: CGFloat = 24, cornerRadius: CGFloat = 6) {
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

    var body: some View {
        let shape = Circle()
        let iconLabel = configuration.label
            .frame(width: size, height: size)
            .foregroundStyle(isHovered && isEnabled ? Color.primary : Color.secondary)
            .contentShape(shape)

        styledIcon(iconLabel, in: shape)
            .focusEffectDisabled()
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.92 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.45)
            .animation(reduceMotion ? nil : SonyBarTheme.interactiveSpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }

    @ViewBuilder
    private func styledIcon<Label: View>(_ iconLabel: Label, in shape: Circle) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            iconLabel
                .glassEffect(
                    isEnabled && (isHovered || configuration.isPressed)
                        ? .clear.interactive()
                        : .identity,
                    in: shape
                )
        } else {
            iconLabel.background {
                legacyBackground(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
        #else
        iconLabel.background {
            legacyBackground(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        #endif
    }

    private func legacyBackground(in shape: RoundedRectangle) -> some View {
        let fill: Color = {
            guard isEnabled else { return .clear }
            if configuration.isPressed { return Color.primary.opacity(0.14) }
            if isHovered { return Color.primary.opacity(0.085) }
            return .clear
        }()
        return shape.fill(fill)
    }
}

/// Tactile rounded mode-tile style preserving SonyBar v1.4 colors with smooth hover and press polish.
public struct HoverTileButtonStyle: ButtonStyle {
    private let isSelected: Bool
    private let cornerRadius: CGFloat

    public init(isSelected: Bool, cornerRadius: CGFloat = 10) {
        self.isSelected = isSelected
        self.cornerRadius = cornerRadius
    }

    public func makeBody(configuration: Configuration) -> some View {
        HoverTileBody(
            configuration: configuration,
            isSelected: isSelected,
            cornerRadius: cornerRadius
        )
    }
}

private struct HoverTileBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    let cornerRadius: CGFloat

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var fillColor: Color {
        if isSelected {
            if !isEnabled { return Color.accentColor.opacity(0.55) }
            if configuration.isPressed { return Color.accentColor.opacity(0.86) }
            return isHovered ? Color.accentColor.opacity(0.94) : Color.accentColor
        }
        if !isEnabled { return Color.secondary.opacity(0.08) }
        if configuration.isPressed { return Color.secondary.opacity(0.22) }
        return isHovered ? Color.secondary.opacity(0.18) : Color.secondary.opacity(0.12)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        configuration.label
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background {
                shape.fill(fillColor)
            }
            .overlay {
                if colorSchemeContrast == .increased {
                    shape
                        .strokeBorder(
                            isSelected ? Color.white.opacity(0.35) : Color.primary.opacity(0.22),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.97 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.5)
            .animation(reduceMotion ? nil : SonyBarTheme.interactiveSpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
            .animation(reduceMotion ? nil : SonyBarTheme.liquidSpring, value: isSelected)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

// MARK: - Status Indicator

/// Compact status dot with a gentle pulsing halo ring only when actively transitioning.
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

/// Semantic color helper for headphone battery readouts.
public enum BatteryVisuals {
    public static func tintColor(level: Int?) -> Color {
        guard let level else { return .secondary }
        if level > 40 { return .green }
        if level >= 21 { return .orange }
        return .red
    }
}

// MARK: - KeyCap Badge (Settings Shortcuts Reference)

/// Compact monospaced keycap badge used in Settings → General → Global Shortcuts.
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
