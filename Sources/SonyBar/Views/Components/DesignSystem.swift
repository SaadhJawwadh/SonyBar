import SwiftUI
import AppKit

// MARK: - Theme Constants

/// Shared layout and motion metrics for SonyBar's macOS 14/15 Control Center-style popover.
public enum SonyBarTheme {
    public static let popoverWidth: CGFloat = 356
    public static let cardCornerRadius: CGFloat = 12
    public static let controlCornerRadius: CGFloat = 9
    public static let snappySpring: Animation = .snappy(duration: 0.22)
}

// MARK: - Surface Card

/// Translucent continuous-curve card surface with a crisp hairline border.
public struct SonyBarCard<Content: View>: View {
    private let padding: CGFloat
    private let cornerRadius: CGFloat
    private let content: Content

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        padding: CGFloat = 12,
        cornerRadius: CGFloat = 12,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let borderOpacity: Double = colorSchemeContrast == .increased ? 0.22 : 0.08

        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.36), in: shape)
            .overlay {
                shape
                    .strokeBorder(.primary.opacity(borderOpacity), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Section Header

/// Compact Control Center section heading with optional trailing accessory content.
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
                .tracking(0.3)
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

// MARK: - Battery Meter

/// Tactile battery readout with optional active dot, charging bolt, and animated 4pt meter track.
public struct BatteryMeterView: View {
    private let label: String
    private let level: Int?
    private let charging: Bool
    private let emptyText: String
    private let isActive: Bool?
    private let compact: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        label: String,
        level: Int?,
        charging: Bool = false,
        emptyText: String = "—",
        isActive: Bool? = nil,
        compact: Bool = false
    ) {
        self.label = label
        self.level = level
        self.charging = charging
        self.emptyText = emptyText
        self.isActive = isActive
        self.compact = compact
    }

    private var clampedLevel: Int? {
        guard let level else { return nil }
        return min(max(level, 0), 100)
    }

    private var tintColor: Color {
        guard let value = clampedLevel else { return .secondary }
        if value > 40 { return .green }
        if value >= 21 { return .orange }
        return .red
    }

    private var accessibilityValueText: String {
        var parts: [String] = []
        if let value = clampedLevel {
            parts.append("\(value) percent")
        } else {
            parts.append(emptyText == "—" ? "unavailable" : emptyText)
        }
        if charging {
            parts.append("charging")
        }
        if let isActive {
            parts.append(isActive ? "active" : "inactive")
        }
        return parts.joined(separator: ", ")
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let borderOpacity: Double = colorSchemeContrast == .increased ? 0.18 : 0.06
        let meterShape = Capsule(style: .continuous)

        VStack(alignment: .leading, spacing: compact ? 4 : 5) {
            HStack(spacing: compact ? 3 : 4) {
                if let isActive {
                    StatusDot(
                        color: isActive ? .green : .secondary.opacity(0.45),
                        size: compact ? 4.5 : 5
                    )
                }

                Text(label)
                    .font(.system(size: compact ? 10 : 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: compact ? 8 : 8.5, weight: .semibold))
                        .foregroundStyle(.yellow)
                }

                if let value = clampedLevel {
                    Text("\(value)%")
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tintColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                } else {
                    Text(emptyText)
                        .font(.system(size: compact ? 9.5 : 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            GeometryReader { geometry in
                let trackWidth = geometry.size.width
                let fillWidth: CGFloat = {
                    guard let value = clampedLevel, value > 0, trackWidth > 0 else { return 0 }
                    return min(trackWidth, max(4, trackWidth * CGFloat(value) / 100.0))
                }()

                ZStack(alignment: .leading) {
                    meterShape
                        .fill(Color.primary.opacity(0.10))
                    if fillWidth > 0 {
                        meterShape
                            .fill(tintColor)
                            .frame(width: fillWidth)
                    }
                }
                .clipShape(meterShape)
            }
            .frame(height: 4)
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: clampedLevel)
        }
        .padding(.horizontal, compact ? 7 : 9)
        .padding(.vertical, compact ? 5 : 6.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.opacity(0.68), in: shape)
        .overlay {
            shape
                .strokeBorder(.primary.opacity(borderOpacity), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(accessibilityValueText)
    }
}

// MARK: - Button Styles

/// Tactile selectable tile style with smooth hover highlight and subtle press scale.
public struct HoverTileButtonStyle: ButtonStyle {
    private let isSelected: Bool
    private let cornerRadius: CGFloat
    private let selectedColor: Color

    public init(
        isSelected: Bool,
        cornerRadius: CGFloat = 9,
        selectedColor: Color = .accentColor
    ) {
        self.isSelected = isSelected
        self.cornerRadius = cornerRadius
        self.selectedColor = selectedColor
    }

    public func makeBody(configuration: Configuration) -> some View {
        HoverTileBody(
            configuration: configuration,
            isSelected: isSelected,
            cornerRadius: cornerRadius,
            selectedColor: selectedColor
        )
    }
}

private struct HoverTileBody: View {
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
            if !isEnabled {
                return selectedColor.opacity(0.55)
            }
            if configuration.isPressed {
                return selectedColor.opacity(0.84)
            }
            return isHovered ? selectedColor.opacity(0.94) : selectedColor
        }
        if !isEnabled {
            return Color.primary.opacity(0.04)
        }
        if configuration.isPressed {
            return Color.primary.opacity(0.15)
        }
        return isHovered ? Color.primary.opacity(0.11) : Color.primary.opacity(0.065)
    }

    private var borderColor: Color {
        if isSelected {
            return Color.white.opacity(colorSchemeContrast == .increased ? 0.34 : (isHovered ? 0.22 : 0.14))
        }
        if colorSchemeContrast == .increased {
            return Color.primary.opacity(isHovered ? 0.28 : 0.18)
        }
        return Color.primary.opacity(isHovered && isEnabled ? 0.12 : 0.06)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        configuration.label
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background {
                shape.fill(fillColor)
            }
            .overlay {
                shape
                    .strokeBorder(borderColor, lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.975 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.5)
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: isSelected)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Subtle rounded toolbar icon button style for popover header controls.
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
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.93 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.45)
            .animation(reduceMotion ? nil : SonyBarTheme.snappySpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

// MARK: - KeyCap Badge

/// Tiny rounded monospaced keycap pill for keyboard shortcuts and quick-hint badges.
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
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .lineLimit(1)
            .padding(.horizontal, text.count == 1 ? 4.5 : 5)
            .padding(.vertical, 1.5)
            .frame(minWidth: 16, minHeight: 15)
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
