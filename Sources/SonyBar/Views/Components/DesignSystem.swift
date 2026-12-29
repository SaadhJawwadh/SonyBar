import SwiftUI

// MARK: - Theme Constants

/// Shared layout and motion metrics matching SonyBar's original v1.4 menu bar popover aesthetic.
public enum SonyBarTheme {
    public static let popoverWidth: CGFloat = 344
    public static let cardCornerRadius: CGFloat = 12
    public static let innerCornerRadius: CGFloat = 8
    public static let snappySpring: Animation = .snappy(duration: 0.2)
}

// MARK: - Card Container

/// Soft rounded card container modeled on SonyBar v1.4 with a subtle hairline border for Light/Dark crispness.
public struct SonyBarCard<Content: View>: View {
    private let padding: CGFloat
    private let cornerRadius: CGFloat
    private let content: Content

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        padding: CGFloat = 12,
        cornerRadius: CGFloat = SonyBarTheme.cardCornerRadius,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.45), in: shape)
            .overlay {
                shape
                    .strokeBorder(
                        Color.primary.opacity(colorSchemeContrast == .increased ? 0.18 : 0.06),
                        lineWidth: 0.5
                    )
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Button Styles

/// Subtle hover/press icon button style for top-bar and inline utility icons.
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
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.94 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.45)
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Tactile rounded mode-tile style preserving SonyBar v1.4 colors with smooth hover and press polish.
public struct HoverTileButtonStyle: ButtonStyle {
    private let isSelected: Bool
    private let cornerRadius: CGFloat

    public init(isSelected: Bool, cornerRadius: CGFloat = 9) {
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
