import SwiftUI
import AppKit

// MARK: - Theme Constants

/// Shared layout and motion metrics matching SonyBar's frosted rounded menu bar popover aesthetic.
public enum SonyBarTheme {
    public static let popoverWidth: CGFloat = 348
    public static let popoverCornerRadius: CGFloat = 16
    public static let cardCornerRadius: CGFloat = 12
    public static let innerCornerRadius: CGFloat = 9
    public static let snappySpring: Animation = .snappy(duration: 0.2)
}

// MARK: - Card Container

/// Soft rounded card container with `.standard` and `.elevated` prominence levels for clean visual hierarchy.
public struct SonyBarCard<Content: View>: View {
    public enum Prominence: Sendable {
        case standard
        case elevated
    }

    private let prominence: Prominence
    private let padding: CGFloat
    private let cornerRadius: CGFloat
    private let content: Content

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
        switch prominence {
        case .elevated:
            return Color(nsColor: .controlBackgroundColor).opacity(0.68)
        case .standard:
            return Color.primary.opacity(0.055)
        }
    }

    private var borderColor: Color {
        switch prominence {
        case .elevated:
            return Color.primary.opacity(colorSchemeContrast == .increased ? 0.22 : 0.10)
        case .standard:
            return Color.primary.opacity(colorSchemeContrast == .increased ? 0.18 : 0.08)
        }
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
                        color: prominence == .elevated ? Color.black.opacity(0.07) : .clear,
                        radius: prominence == .elevated ? 4 : 0,
                        x: 0,
                        y: prominence == .elevated ? 1 : 0
                    )
            }
            .overlay {
                shape
                    .strokeBorder(borderColor, lineWidth: 0.5)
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
                Label(title, systemImage: systemImage)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
            } else {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel(title)
        }
        .frame(minHeight: 20)
    }
}

// MARK: - Continuous Segmented Bar

/// Soft continuous rounded segmented bar that replaces macOS's boxy stock dark-mode segmented control.
public struct PopoverSegmentedBar<Item: Hashable & Identifiable>: View {
    private let items: [Item]
    @Binding private var selection: Item
    private let title: (Item) -> String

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
        let trackShape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        HStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = selection == item
                SegmentedBarButton(
                    label: title(item),
                    isSelected: isSelected,
                    action: {
                        if reduceMotion {
                            selection = item
                        } else {
                            withAnimation(SonyBarTheme.snappySpring) {
                                selection = item
                            }
                        }
                    }
                )
            }
        }
        .padding(2.5)
        .background(trackShape.fill(Color.primary.opacity(0.065)))
        .overlay {
            trackShape
                .strokeBorder(
                    Color.primary.opacity(colorSchemeContrast == .increased ? 0.18 : 0.06),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
        }
    }
}

private struct SegmentedBarButton: View {
    let label: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var backgroundFill: Color {
        if isSelected {
            return Color(nsColor: .controlBackgroundColor).opacity(0.92)
        }
        return isHovered ? Color.primary.opacity(0.06) : .clear
    }

    var body: some View {
        let pillShape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)

        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background {
                    pillShape
                        .fill(backgroundFill)
                        .shadow(
                            color: isSelected ? Color.black.opacity(0.14) : .clear,
                            radius: isSelected ? 2 : 0,
                            x: 0,
                            y: isSelected ? 1 : 0
                        )
                }
                .contentShape(pillShape)
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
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
