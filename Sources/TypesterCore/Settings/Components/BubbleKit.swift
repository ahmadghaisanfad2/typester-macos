import SwiftUI
import AppKit

// MARK: - Bubble design language
//
// Soft, tactile surfaces in the spirit of Google's Antigravity refresh:
// generously rounded "bubble" cards that float on layered shadows, capsule
// buttons with a lit top edge that lift and glow on hover and sink when
// pressed, and springy, interruptible motion.
//
// Every animated piece reads `accessibilityReduceMotion` and falls back to
// plain color changes (no movement, no scaling) when it is on. Colors come
// from `Codex`, so Light and Dark follow the Appearance setting.

enum Bubble {
    /// Card corner radius (the shared Codex token, raised for the bubble look).
    static let cardRadius: CGFloat = Codex.Metrics.cardRadius

    enum Motion {
        /// Hover lift / glow.
        static let hover = Animation.spring(response: 0.28, dampingFraction: 0.72)
        /// Press-down: fast, slightly underdamped so release springs back.
        static let press = Animation.spring(response: 0.18, dampingFraction: 0.6)
        /// Larger morphs (download → progress → check).
        static let morph = Animation.spring(response: 0.42, dampingFraction: 0.78)

        static func hover(_ reduceMotion: Bool) -> Animation? { reduceMotion ? nil : hover }
        static func press(_ reduceMotion: Bool) -> Animation? { reduceMotion ? nil : press }
        static func morph(_ reduceMotion: Bool) -> Animation { reduceMotion ? .easeInOut(duration: 0.12) : morph }
    }

    /// Soft drop shadow under cards. Darker in dark mode, where the canvas is
    /// already dark and a light shadow would vanish.
    static let shadowNear = adaptive(light: Color.black.opacity(0.05), dark: Color.black.opacity(0.35))
    static let shadowFar = adaptive(light: Color.black.opacity(0.06), dark: Color.black.opacity(0.30))
    /// Lit top edge on raised surfaces.
    static let rim = adaptive(light: Color.white.opacity(0.9), dark: Color.white.opacity(0.10))
    /// Raised button face, top and bottom of its gradient.
    static let faceTop = adaptive(light: Color(hex: 0xFFFFFF), dark: Color(hex: 0x4A4A50))
    static let faceBottom = adaptive(light: Color(hex: 0xF1F1F4), dark: Color(hex: 0x3A3A3F))

    static func adaptive(light: Color, dark: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastVibrantDark]) != nil
            return NSColor(isDark ? dark : light)
        })
    }
}

// MARK: - Hover lift

/// Lifts a surface a point on hover with a soft (optionally accent) glow.
struct BubbleHoverLift: ViewModifier {
    var isEnabled: Bool = true
    var glow: Color = Bubble.shadowFar
    var lift: CGFloat = 1.5
    var scale: CGFloat = 1.0

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let active = hovering && isEnabled
        content
            .scaleEffect(active && !reduceMotion ? scale : 1)
            .offset(y: active && !reduceMotion ? -lift : 0)
            .shadow(color: active ? glow : .clear, radius: active ? 10 : 0, y: active ? 5 : 0)
            .onHover { hovering = $0 }
            .animation(Bubble.Motion.hover(reduceMotion), value: active)
    }
}

extension View {
    func bubbleHover(_ isEnabled: Bool = true, glow: Color = Bubble.shadowFar, lift: CGFloat = 1.5, scale: CGFloat = 1.0) -> some View {
        modifier(BubbleHoverLift(isEnabled: isEnabled, glow: glow, lift: lift, scale: scale))
    }
}

// MARK: - Tactile button

/// Capsule button with depth: gradient face, lit rim, drop shadow. Lifts and
/// glows on hover, sinks and squashes slightly on press.
struct TactileButtonStyle: ButtonStyle {
    enum Kind {
        /// Accent-filled call to action.
        case primary
        /// Raised neutral button.
        case secondary
        /// Raised, red label (Delete).
        case destructive
    }

    var kind: Kind = .secondary
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        TactileButtonBody(configuration: configuration, kind: kind, compact: compact)
    }

    private struct TactileButtonBody: View {
        let configuration: Configuration
        let kind: Kind
        let compact: Bool

        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let pressed = configuration.isPressed && isEnabled
            let lifted = hovering && isEnabled && !pressed
            let shape = Capsule(style: .continuous)

            configuration.label
                .font(.system(size: compact ? 11.5 : 12, weight: .semibold))
                .foregroundStyle(labelColor)
                .padding(.horizontal, compact ? 10 : 13)
                .padding(.vertical, compact ? 4 : 5.5)
                .background(shape.fill(face))
                .overlay(
                    // Lit rim along the top edge; reads as a raised bubble.
                    shape.stroke(
                        LinearGradient(colors: [rimTop, Color.clear], startPoint: .top, endPoint: .center),
                        lineWidth: 1
                    )
                )
                .overlay(CapsuleBorder(color: kind == .primary ? Color.black.opacity(0.08) : Codex.cardBorder))
                .overlay(shape.fill(Color.black.opacity(pressed ? 0.10 : 0)))
                .shadow(color: shadowColor.opacity(pressed ? 0.5 : 1), radius: pressed ? 0.5 : 1, y: pressed ? 0 : 1)
                .shadow(color: lifted ? glowColor : .clear, radius: lifted ? 8 : 0, y: lifted ? 3 : 0)
                .scaleEffect(scale(pressed: pressed, lifted: lifted))
                .offset(y: lift(pressed: pressed, lifted: lifted))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(shape)
                .onHover { hovering = $0 }
                .animation(Bubble.Motion.hover(reduceMotion), value: lifted)
                .animation(Bubble.Motion.press(reduceMotion), value: pressed)
        }

        /// Squash when pressed, grow a little on hover; still with Reduce Motion.
        private func scale(pressed: Bool, lifted: Bool) -> CGFloat {
            if reduceMotion { return 1 }
            if pressed { return 0.95 }
            return lifted ? 1.03 : 1
        }

        /// Sink half a point when pressed, rise a point on hover.
        private func lift(pressed: Bool, lifted: Bool) -> CGFloat {
            if reduceMotion { return 0 }
            if pressed { return 0.5 }
            return lifted ? -1 : 0
        }

        private var face: LinearGradient {
            switch kind {
            case .primary:
                return LinearGradient(
                    colors: [Codex.accent.opacity(0.88), Codex.accent],
                    startPoint: .top,
                    endPoint: .bottom
                )
            case .secondary, .destructive:
                return LinearGradient(colors: [Bubble.faceTop, Bubble.faceBottom], startPoint: .top, endPoint: .bottom)
            }
        }

        private var labelColor: Color {
            switch kind {
            case .primary: return .white
            case .secondary: return Codex.text
            case .destructive: return Color(nsColor: .systemRed)
            }
        }

        private var rimTop: Color {
            kind == .primary ? Color.white.opacity(0.35) : Bubble.rim
        }

        private var shadowColor: Color {
            kind == .primary ? Codex.accent.opacity(0.35) : Color.black.opacity(0.10)
        }

        private var glowColor: Color {
            switch kind {
            case .primary: return Codex.accent.opacity(0.45)
            case .secondary: return Bubble.shadowFar
            case .destructive: return Color(nsColor: .systemRed).opacity(0.25)
            }
        }
    }
}

extension ButtonStyle where Self == TactileButtonStyle {
    static var tactile: TactileButtonStyle { TactileButtonStyle() }
    static var tactilePrimary: TactileButtonStyle { TactileButtonStyle(kind: .primary) }
    static var tactileDestructive: TactileButtonStyle { TactileButtonStyle(kind: .destructive) }
}

// MARK: - Press feedback for custom (focusless) buttons

/// Label-only style that adds the bubble press squash to custom-drawn buttons
/// (rows, chips) without drawing a face of its own.
struct BubblePressStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.98

    func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration, pressedScale: pressedScale)
    }

    private struct PressBody: View {
        let configuration: Configuration
        let pressedScale: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
                .opacity(configuration.isPressed && reduceMotion ? 0.8 : 1)
                .animation(Bubble.Motion.press(reduceMotion), value: configuration.isPressed)
        }
    }
}

extension View {
    /// `focuslessButton()` with the bubble press squash.
    func bubblePressButton(scale: CGFloat = 0.98) -> some View {
        buttonStyle(BubblePressStyle(pressedScale: scale))
            .focusable(false)
            .focusRingSuppressed()
    }
}

// MARK: - Bubble surface

/// The floating card surface: rounded fill, hairline, lit rim, two soft
/// shadows.
struct BubbleSurface: View {
    var cornerRadius: CGFloat = Bubble.cardRadius
    var fill: Color = Codex.surface
    /// Blur of the far shadow; smaller surfaces (sidebar pills) float lower.
    var elevation: CGFloat = 14

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(fill)
            shape.stroke(
                LinearGradient(colors: [Bubble.rim, Color.clear], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
            HairlineBorder(cornerRadius: cornerRadius, color: Codex.cardBorder)
        }
        .shadow(color: Bubble.shadowNear, radius: 1, y: 1)
        .shadow(color: Bubble.shadowFar, radius: elevation, y: elevation * 0.43)
    }
}

// MARK: - External link

/// Small blue "Title ↗" link that opens in the browser.
struct ExternalLinkButton: View {
    let title: String
    let url: URL
    var help: String?

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8.5, weight: .bold))
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Codex.azure)
        }
        .bubblePressButton(scale: 0.96)
        .help(help ?? url.absoluteString)
        .accessibilityHint("Opens in your browser")
    }
}

// MARK: - Chips and meters

/// Small rounded label with an optional symbol ("646 MB", "1.6 GB RAM").
struct BubbleChip: View {
    let text: String
    var systemImage: String?
    var tint: Color = Codex.textSecondary

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule(style: .continuous).fill(Codex.surfaceInset))
        .overlay(CapsuleBorder(color: Codex.cardBorder))
        .fixedSize()
    }
}

/// Five-segment meter for speed / accuracy.
struct BubbleMeter: View {
    let label: String
    let value: Int
    var tint: Color = Codex.accent

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Codex.textTertiary)
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(index <= value ? tint : Codex.surfaceInset)
                        .frame(width: 9, height: 5)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value) of 5")
    }
}

// MARK: - Download → progress → check

/// One control that walks through a download: a capsule "Get" button that
/// morphs into a progress ring (click to stop), a spinning ring while the
/// files are verified, and a drawn checkmark when done.
struct DownloadProgressControl: View {
    enum Phase: Equatable {
        case idle(label: String)
        case downloading(fraction: Double)
        case verifying(fraction: Double)
        case paused(fraction: Double)
        case failed
        case done
    }

    let phase: Phase
    let onStart: () -> Void
    let onStop: () -> Void

    @State private var hovering = false
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let ringSize: CGFloat = 28

    var body: some View {
        Button(action: tap) {
            // One capsule throughout: it hugs the label when there is text and
            // shrinks to a circle (a capsule as wide as it is tall) for the
            // ring and the check, so the change of state reads as a morph.
            content
                .padding(.horizontal, isRing ? 0 : 12)
                .frame(width: isRing ? ringSize : nil, height: ringSize)
                .background(background)
                .contentShape(Capsule(style: .continuous))
        }
        .bubblePressButton(scale: 0.94)
        .onHover { hovering = $0 }
        .scaleEffect(hovering && !reduceMotion && isInteractive ? 1.04 : 1)
        .shadow(color: hovering && isInteractive ? glow : .clear, radius: hovering ? 8 : 0, y: hovering ? 3 : 0)
        .animation(Bubble.Motion.hover(reduceMotion), value: hovering)
        .animation(Bubble.Motion.morph(reduceMotion), value: phaseKey)
        .help(helpText)
        .accessibilityLabel(accessibilityText)
        .disabled(!isInteractive)
    }

    // MARK: Layout

    private var isRing: Bool {
        switch phase {
        case .downloading, .verifying, .done: return true
        case .idle, .paused, .failed: return false
        }
    }

    /// Changes only when the shape should morph, not on every progress tick.
    private var phaseKey: Int {
        switch phase {
        case .idle: return 0
        case .downloading: return 1
        case .verifying: return 2
        case .paused: return 3
        case .failed: return 4
        case .done: return 5
        }
    }

    private var isInteractive: Bool {
        switch phase {
        case .verifying, .done: return false
        default: return true
        }
    }

    private var glow: Color {
        switch phase {
        case .failed: return Codex.amber.opacity(0.4)
        default: return Codex.accent.opacity(0.4)
        }
    }

    // MARK: Pieces

    private var background: some View {
        let shape = Capsule(style: .continuous)
        let raised = !(phase == .done || isRingInProgress)
        return shape
            .fill(fillColor)
            // Soft top light, as on the tactile buttons.
            .overlay(
                shape.fill(LinearGradient(colors: [Color.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center))
                    .opacity(raised ? 1 : 0)
            )
            .overlay(CapsuleBorder(color: raised ? Color.black.opacity(0.08) : Codex.cardBorder))
            .shadow(color: raised ? fillColor.opacity(0.35) : .clear, radius: 1, y: 1)
    }

    private var isRingInProgress: Bool {
        switch phase {
        case .downloading, .verifying: return true
        default: return false
        }
    }

    private var fillColor: Color {
        switch phase {
        case .idle, .paused: return Codex.accent
        case .failed: return Codex.amber
        case .downloading, .verifying: return Codex.surfaceInset
        case .done: return Codex.green
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .idle(let label):
            HStack(spacing: 5) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 10.5, weight: .bold))
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .transition(.opacity)
        case .downloading(let fraction):
            ZStack {
                ring(fraction: fraction)
                // Stop glyph; the ring is the progress.
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Codex.accent)
                    .frame(width: 8, height: 8)
            }
            .frame(width: ringSize, height: ringSize)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        case .verifying(let fraction):
            ZStack {
                Circle()
                    .stroke(Codex.accent.opacity(0.18), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(Codex.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .opacity(reduceMotion ? 0 : 1)
                if reduceMotion {
                    ring(fraction: fraction)
                }
            }
            .padding(3)
            .frame(width: ringSize, height: ringSize)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true }
            }
            .onDisappear { spin = false }
        case .paused(let fraction):
            HStack(spacing: 6) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.35), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: max(0.02, fraction))
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 13, height: 13)
                Text("Resume")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(.white)
            .transition(.opacity)
        case .failed:
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .bold))
                Text("Retry")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(.white)
            .transition(.opacity)
        case .done:
            AnimatedCheckmark()
                .frame(width: 12, height: 10)
                .frame(width: ringSize, height: ringSize)
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        }
    }

    private func ring(fraction: Double) -> some View {
        ZStack {
            Circle()
                .stroke(Codex.accent.opacity(0.18), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.02, fraction))
                .stroke(Codex.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: fraction)
        }
        .padding(3)
    }

    // MARK: Behaviour

    private func tap() {
        switch phase {
        case .idle, .paused, .failed: onStart()
        case .downloading: onStop()
        case .verifying, .done: break
        }
    }

    private var helpText: String {
        switch phase {
        case .idle: return "Download"
        case .downloading(let fraction): return "Downloading \(Int(fraction * 100))% — click to pause"
        case .verifying: return "Verifying checksums…"
        case .paused: return "Resume the download"
        case .failed: return "Try the download again"
        case .done: return "Installed"
        }
    }

    private var accessibilityText: String {
        switch phase {
        case .idle(let label): return "Download, \(label)"
        case .downloading(let fraction): return "Downloading, \(Int(fraction * 100)) percent. Pause"
        case .verifying: return "Verifying download"
        case .paused(let fraction): return "Paused at \(Int(fraction * 100)) percent. Resume"
        case .failed: return "Download failed. Retry"
        case .done: return "Installed"
        }
    }
}

/// A checkmark that draws itself in when it appears (or simply shows, with
/// Reduce Motion).
struct DrawnCheckmark: Shape {
    var progress: CGFloat = 1

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path.trimmedPath(from: 0, to: progress)
    }

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
}

/// `DrawnCheckmark` that animates its stroke from nothing on appear.
struct AnimatedCheckmark: View {
    var color: Color = .white
    var lineWidth: CGFloat = 2.4

    @State private var drawn: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DrawnCheckmark(progress: drawn)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            .onAppear {
                if reduceMotion {
                    drawn = 1
                } else {
                    withAnimation(.easeOut(duration: 0.35).delay(0.08)) { drawn = 1 }
                }
            }
    }
}
