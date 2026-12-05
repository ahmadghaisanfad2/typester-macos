import SwiftUI

// MARK: - Group (title + card + footer)

/// A titled settings group: semibold section title, a card of rows, and an
/// optional footnote. Give it an `anchor` so search can scroll to and flash it.
struct SettingsGroup<Content: View, Accessory: View>: View {
    let title: String?
    let footer: String?
    let anchor: SettingsAnchor?
    private let accessory: Accessory
    private let content: Content

    @Environment(\.settingsHighlightedAnchor) private var highlightedAnchor

    init(
        _ title: String? = nil,
        footer: String? = nil,
        anchor: SettingsAnchor? = nil,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.footer = footer
        self.anchor = anchor
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        if let anchor {
            stack.id(anchor)
        } else {
            stack
        }
    }

    private var stack: some View {
        VStack(alignment: .leading, spacing: 8) {
            if title != nil || Accessory.self != EmptyView.self {
                HStack(alignment: .firstTextBaseline) {
                    if let title {
                        Text(title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Codex.text)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 8)
                    accessory
                }
                .padding(.horizontal, 2)
            }

            SettingsCard(highlighted: anchor != nil && anchor == highlightedAnchor) {
                content
            }

            if let footer {
                Text(footer)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Codex.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }
}

extension SettingsGroup where Accessory == EmptyView {
    init(
        _ title: String? = nil,
        footer: String? = nil,
        anchor: SettingsAnchor? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title, footer: footer, anchor: anchor, accessory: { EmptyView() }, content: content)
    }
}

// MARK: - Card

/// White rounded card with a hairline outline on the off-white canvas.
struct SettingsCard<Content: View>: View {
    var highlighted: Bool = false
    private let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(highlighted: Bool = false, @ViewBuilder content: () -> Content) {
        self.highlighted = highlighted
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Codex.Metrics.cardRadius, style: .continuous)
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Codex.surface))
            .clipShape(shape)
            .overlay(HairlineBorder(cornerRadius: Codex.Metrics.cardRadius, color: Codex.cardBorder))
            .overlay(
                // Search "jump to" flash.
                HairlineBorder(cornerRadius: Codex.Metrics.cardRadius, color: Codex.accent, lineWidth: 2)
                    .opacity(highlighted ? 1 : 0)
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: highlighted)
    }
}

// MARK: - Rows

/// Inset hairline between rows. `leading` lines it up with the row text.
struct SettingsDivider: View {
    var leading: CGFloat = Codex.Metrics.rowInset

    var body: some View {
        Rectangle()
            .fill(Codex.hairline)
            .frame(height: 1)
            .padding(.leading, leading)
            .accessibilityHidden(true)
    }
}

/// Leading inset for a divider under a row with (or without) an icon tile.
enum SettingsRowMetrics {
    static let iconSize: CGFloat = 24
    static let iconSpacing: CGFloat = 12

    static func dividerInset(hasIcon: Bool) -> CGFloat {
        hasIcon ? Codex.Metrics.rowInset + iconSize + iconSpacing : Codex.Metrics.rowInset
    }
}

/// One control row: optional neutral icon tile, title with a grey description
/// beneath, trailing control, inset hairline underneath.
struct SettingsRow<Control: View>: View {
    let title: String
    let subtitle: String?
    let systemImage: String?
    let showsDivider: Bool
    private let control: Control

    init(
        _ title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        showsDivider: Bool = true,
        @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.showsDivider = showsDivider
        self.control = control()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: SettingsRowMetrics.iconSpacing) {
                if let systemImage {
                    IconTile(systemImage: systemImage, size: SettingsRowMetrics.iconSize)
                }
                SettingsRowLabel(title: title, subtitle: subtitle)
                Spacer(minLength: 12)
                control
            }
            .padding(.horizontal, Codex.Metrics.rowInset)
            .padding(.vertical, 10)
            .frame(minHeight: 46)
            .accessibilityElement(children: .combine)

            if showsDivider {
                SettingsDivider(leading: SettingsRowMetrics.dividerInset(hasIcon: systemImage != nil))
            }
        }
    }
}

/// Title + secondary description stack used by rows.
struct SettingsRowLabel: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(Codex.text)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Codex.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A switch row — the most common case.
struct SettingsToggleRow: View {
    let title: String
    var subtitle: String?
    var systemImage: String?
    @Binding var isOn: Bool
    var showsDivider: Bool = true
    var disabled: Bool = false

    var body: some View {
        SettingsRow(title, subtitle: subtitle, systemImage: systemImage, showsDivider: showsDivider) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(disabled)
        }
        .opacity(disabled ? 0.55 : 1)
    }
}

/// A tappable row with a trailing value and chevron (or external-link arrow).
struct SettingsNavigationRow: View {
    let title: String
    var subtitle: String?
    var systemImage: String?
    var value: String?
    var isExternal: Bool = false
    var showsDivider: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: SettingsRowMetrics.iconSpacing) {
                    if let systemImage {
                        IconTile(systemImage: systemImage, size: SettingsRowMetrics.iconSize)
                    }
                    SettingsRowLabel(title: title, subtitle: subtitle)
                    Spacer(minLength: 12)
                    if let value {
                        Text(value)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Codex.textSecondary)
                            .lineLimit(1)
                    }
                    Image(systemName: isExternal ? "arrow.up.right" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Codex.textTertiary)
                }
                .padding(.horizontal, Codex.Metrics.rowInset)
                .padding(.vertical, 10)
                .frame(minHeight: 46)
                .background(hovering ? Codex.hover : Color.clear)
                .contentShape(Rectangle())
            }
            .focuslessButton()
            .onHover { hovering = $0 }
            .animation(Codex.Motion.quick, value: hovering)
            .accessibilityLabel(value.map { "\(title), \($0)" } ?? title)
            .accessibilityHint(isExternal ? "Opens in your browser" : "")

            if showsDivider {
                SettingsDivider(leading: SettingsRowMetrics.dividerInset(hasIcon: systemImage != nil))
            }
        }
    }
}

/// Free-form content padded like a row (for explanatory text, lists, etc.).
struct SettingsCardContent<Content: View>: View {
    var showsDivider: Bool = false
    private let content: Content

    init(showsDivider: Bool = false, @ViewBuilder content: () -> Content) {
        self.showsDivider = showsDivider
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Codex.Metrics.rowInset)
                .padding(.vertical, 12)
            if showsDivider { SettingsDivider() }
        }
    }
}

/// Inline note with an SF Symbol, for warnings and hints inside cards.
struct InlineNote: View {
    enum Tone { case info, warning, error }

    let text: String
    var tone: Tone = .info

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
            Text(text)
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch tone {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch tone {
        case .info: return Codex.textSecondary
        case .warning: return Codex.amber
        case .error: return Color(nsColor: .systemRed)
        }
    }
}

// MARK: - Badge

/// Small tinted capsule label ("Recommended", "Automatic").
struct SettingsBadge: View {
    let text: String
    var tint: Color = Codex.accent

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule(style: .continuous).fill(tint.opacity(0.14)))
    }
}

// MARK: - Pill button

/// Capsule push button ("Check for Updates", "Reset All"): raised surface,
/// hairline outline, hover wash.
struct PillButtonStyle: ButtonStyle {
    var prominent: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        PillButtonBody(configuration: configuration, prominent: prominent)
    }

    private struct PillButtonBody: View {
        let configuration: Configuration
        let prominent: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(prominent ? Color.white : Codex.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(prominent ? Codex.accent : Codex.segmentThumb)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(configuration.isPressed ? 0.08 : (hovering ? 0.03 : 0)))
                )
                .overlay(CapsuleBorder(color: prominent ? Color.clear : Codex.cardBorder))
                .shadow(color: Color.black.opacity(prominent ? 0 : 0.06), radius: 1, y: 0.5)
                .opacity(isEnabled ? 1 : 0.5)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var pillProminent: PillButtonStyle { PillButtonStyle(prominent: true) }
}

/// Small borderless icon button with a hover wash and a VoiceOver label.
struct IconButton: View {
    let systemImage: String
    let label: String
    var size: CGFloat = 22
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(hovering ? Codex.textSecondary : Codex.textTertiary)
                .frame(width: size, height: size)
                .background(Circle().fill(hovering ? Codex.hover : Color.clear))
                .contentShape(Circle())
        }
        .focuslessButton()
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
