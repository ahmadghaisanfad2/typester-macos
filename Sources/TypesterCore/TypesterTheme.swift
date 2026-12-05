import SwiftUI
import AppKit

/// Design tokens for the Alir UI.
///
/// Calm, neutral surfaces in the spirit of macOS System Settings: an off-white
/// (or near-black) canvas, white cards with hairline borders, a soft grey
/// sidebar, and the user's system accent color for selection. Type is SF Pro
/// throughout; machine-read values (keys, model IDs, shortcuts, versions) add
/// tabular digits. All semantic colors are appearance-adaptive.
///
/// The enum keeps its historical `Codex` name so every view shares one set of
/// token names; change values here, not at call sites.
enum Codex {
    // MARK: Raw palette

    /// #0E0F12 — deepest surface (onboarding header, icon wells).
    static let charcoal = Color(hex: 0x0E0F12)
    /// #202123 — elevated cards on dark; insets on light.
    static let slate = Color(hex: 0x202123)
    /// #F5F7FA — light surface; text on dark.
    static let mist = Color(hex: 0xF5F7FA)
    /// #9EA1AA — secondary text on dark; hairlines.
    static let steel = Color(hex: 0x9EA1AA)
    /// #10A37F — success: granted permissions, saved keys, recording.
    static let green = Color(hex: 0x10A37F)
    /// #2B8FFF — links only.
    static let azure = Color(hex: 0x2B8FFF)
    /// #40434A — strokes and token borders.
    static let graphite = Color(hex: 0x40434A)
    /// #E8930C — warnings (conflicts, missing permissions).
    static let amber = Color(hex: 0xE8930C)

    // MARK: Accent

    /// The user's system accent color (System Settings → Appearance), used for
    /// selection rings, switches and the recording state. Follows live changes.
    static let accent = Color(nsColor: .controlAccentColor)

    // MARK: Text

    /// Primary label text.
    static let text = dynamic(0x1D1D1F, 0xF5F5F7)
    /// Secondary label / caption text.
    static let textSecondary = dynamic(0x6E6E73, 0xA1A1A6)
    /// Tertiary text (footnotes, placeholder).
    static let textTertiary = dynamic(0x8E8E93, 0x737378)

    // MARK: Surfaces

    /// Window content background — the canvas cards sit on.
    static let background = dynamic(0xF6F6F7, 0x1E1E20)
    /// Sidebar background.
    static let sidebar = dynamic(0xEBEBED, 0x262628)
    /// Cards and menus on top of the background.
    static let surface = dynamic(0xFFFFFF, 0x2C2C2F)
    /// Inset fields, wells and segmented-control tracks.
    static let surfaceInset = dynamic(0xEFEFF1, 0x353538)
    /// Raised thumb of the pill segmented control.
    static let segmentThumb = dynamic(0xFFFFFF, 0x5E5E63)
    /// Hover wash for rows and plain buttons.
    static let hover = dynamic(0x000000, 0xFFFFFF, lightAlpha: 0.045, darkAlpha: 0.06)

    // MARK: Sidebar

    /// Selected sidebar row.
    static let sidebarSelection = dynamic(0x000000, 0xFFFFFF, lightAlpha: 0.085, darkAlpha: 0.10)
    /// Sidebar search field fill.
    static let sidebarField = dynamic(0x000000, 0xFFFFFF, lightAlpha: 0.06, darkAlpha: 0.08)

    // MARK: Strokes

    /// Single-pixel separators between rows and panes.
    static let hairline = dynamic(0xE2E2E5, 0x3A3A3E)
    /// Card outline — a touch softer than row separators.
    static let cardBorder = dynamic(0x000000, 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.08)
    /// Key-token bottom edge (reads as a keycap).
    static let keycapEdge = dynamic(0xC2C2C8, 0x4A4A50)

    // MARK: Icon tiles

    /// Neutral tile behind row icons inside cards.
    static let tileNeutral = dynamic(0xEFEFF2, 0x3A3A3E)
    /// Glyph on a neutral tile.
    static let tileNeutralGlyph = dynamic(0x55555B, 0xD0D0D5)

    /// Saturated tile colors for sidebar panes (System Settings style).
    enum Tile {
        static let gray = Color(hex: 0x8E8E93)
        static let indigo = Color(hex: 0x5E5CE6)
        static let teal = Color(hex: 0x2FA8C6)
        static let purple = Color(hex: 0xA550D8)
        static let pink = Color(hex: 0xFF4F8B)
        static let red = Color(hex: 0xFF3B30)
        static let orange = Color(hex: 0xFF9500)
        static let blue = Color(hex: 0x0A84FF)
        static let green = Color(hex: 0x30B158)
    }

    // MARK: Brand glow

    /// The floating pill's identity gradient: deep blue → violet → pink → amber.
    static let glowStops: [Color] = [
        Color(hex: 0x3D5BFF),
        Color(hex: 0x7C5CFF),
        Color(hex: 0xD45CF0),
        Color(hex: 0xFF6B9D),
        Color(hex: 0xFFAA5C)
    ]

    // MARK: Metrics

    enum Metrics {
        /// Card corner radius.
        static let cardRadius: CGFloat = 16
        /// Leading/trailing padding inside card rows.
        static let rowInset: CGFloat = 14
        /// Sidebar width.
        static let sidebarWidth: CGFloat = 250
        /// Height of the content top bar (matches a unified toolbar).
        static let topBarHeight: CGFloat = 52
        /// Widest the pane content grows before centering.
        static let contentMaxWidth: CGFloat = 640
    }

    // MARK: Motion

    enum Motion {
        /// Selection highlight / hover transitions.
        static let quick = Animation.easeOut(duration: 0.15)
    }

    private static func dynamic(
        _ lightHex: UInt32,
        _ darkHex: UInt32,
        lightAlpha: CGFloat = 1,
        darkAlpha: CGFloat = 1
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [
                .darkAqua,
                .vibrantDark,
                .accessibilityHighContrastDarkAqua,
                .accessibilityHighContrastVibrantDark
            ]) != nil
            return NSColor(hex: isDark ? darkHex : lightHex)
                .withAlphaComponent(isDark ? darkAlpha : lightAlpha)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

// MARK: - Fonts

extension Font {
    /// Values the machine reads back (keys, model IDs, shortcuts, versions).
    ///
    /// SF Pro like everything else — the historical name stays so every view
    /// switched at once — with tabular digits so numbers line up.
    static func mono(_ size: CGFloat = 12, _ weight: Weight = .regular) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}

// MARK: - Key token

/// Rounded chip with a keycap bottom edge — the signature treatment for
/// shortcuts, model IDs, versions, and other machine-facing values.
struct KeyToken: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.mono(11.5, .medium))
            .foregroundStyle(Codex.text)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Codex.surfaceInset)
            .overlay(alignment: .bottom) {
                // Heavier bottom edge so the chip reads as a keycap.
                Rectangle()
                    .fill(Codex.keycapEdge)
                    .frame(height: 1.5)
                    .padding(.horizontal, 1)
            }
            .overlay(KeycapBorder())
            .clipShape(CapsuleKeycapShape())
            .fixedSize()
    }
}

/// Rounded rectangle with a slightly squarer radius so tokens read as keys.
struct CapsuleKeycapShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: min(5, rect.height / 2 - 1))
    }
}

/// Concrete border views: inline shape `.strokeBorder` is unavailable to
/// macOS 13 targets on newer SDKs (and crashes the beta compiler's
/// diagnostics inside ViewBuilder bodies), so borders ship as views.
struct KeycapBorder: View {
    var body: some View {
        CapsuleKeycapShape().stroke(Codex.hairline, lineWidth: 1)
    }
}

struct HairlineBorder: View {
    var cornerRadius: CGFloat
    var color: Color = Codex.hairline
    var lineWidth: CGFloat = 1

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .stroke(color, lineWidth: lineWidth)
    }
}

/// Capsule outline, for pill buttons and segmented tracks.
struct CapsuleBorder: View {
    var color: Color = Codex.cardBorder
    var lineWidth: CGFloat = 1

    var body: some View {
        Capsule(style: .continuous).stroke(color, lineWidth: lineWidth)
    }
}

// MARK: - Field style

/// Quiet hairline field: inset surface, 1px border that turns accent on focus.
struct FieldCard: ViewModifier {
    var focused: Bool = false
    var inset: CGFloat = 9

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, inset)
            .padding(.vertical, 6.5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Codex.surfaceInset))
            .overlay(
                HairlineBorder(
                    cornerRadius: 7,
                    color: focused ? Codex.accent : Codex.hairline,
                    lineWidth: focused ? 1.5 : 1
                )
            )
            .animation(.easeOut(duration: 0.12), value: focused)
    }
}

extension View {
    func fieldCard(focused: Bool = false) -> some View {
        modifier(FieldCard(focused: focused))
    }
}

// MARK: - Focusless button style

/// Label-only button style that draws nothing of its own. The stock `.plain`
/// style outlines a button with an accent-colored rectangle whenever it
/// becomes first responder (e.g. the first sidebar item the moment the
/// settings window opens), and the rectangle stays until focus moves — it
/// reads like a selection that is stuck on screen.
struct FocuslessButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

extension ButtonStyle where Self == FocuslessButtonStyle {
    static var plainFocusless: FocuslessButtonStyle { FocuslessButtonStyle() }
}

extension View {
    /// Suppresses the system keyboard-focus ring (macOS 14+; no-op earlier).
    ///
    /// The ring is drawn by macOS around the focused control itself, so a
    /// custom ButtonStyle cannot remove it. This design language already
    /// shows its own focus state (FieldCard borders, the active sidebar pill),
    /// so the system ring only ever reads as a second, stuck selection.
    @ViewBuilder
    func focusRingSuppressed() -> some View {
        if #available(macOS 14.0, *) {
            focusEffectDisabled()
        } else {
            self
        }
    }

    /// `.plainFocusless` plus full ring suppression: the button also leaves
    /// the key-focus loop so it can neither grab focus when the window opens
    /// (with "Keyboard navigation" enabled in System Settings) nor show a
    /// ring when tabbed to. For custom-styled buttons that show their own
    /// pressed/active state.
    func focuslessButton() -> some View {
        buttonStyle(.plainFocusless)
            .focusable(false)
            .focusRingSuppressed()
    }

    /// `onChange(of:)` that uses the two-parameter form on macOS 14+ and the
    /// single-parameter form (deprecated there) on macOS 13.
    @ViewBuilder
    func onChangeCompat<Value: Equatable>(
        of value: Value,
        perform action: @escaping (Value) -> Void
    ) -> some View {
        if #available(macOS 14.0, *) {
            onChange(of: value) { _, newValue in action(newValue) }
        } else {
            onChange(of: value, perform: action)
        }
    }
}

// MARK: - Segmented control

/// Historical name for the pill segmented control, kept for onboarding.
typealias CodexSegmented<Option: Hashable> = PillSegmentedControl<Option>

// MARK: - Status dot

/// Small status dot: green when granted, amber when pending.
struct StatusDot: View {
    let ok: Bool
    var body: some View {
        Circle()
            .fill(ok ? Codex.green : Codex.amber)
            .frame(width: 7, height: 7)
            .accessibilityHidden(true)
    }
}
