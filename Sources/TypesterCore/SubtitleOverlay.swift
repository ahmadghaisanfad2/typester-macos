import Cocoa
import SwiftUI
import TypesterCore

enum SubtitlePresentationPhase: Equatable {
    case hidden
    /// Resting state of the floating pill: a small idle capsule on screen,
    /// click to start dictation. Only used when `showFloatingPill` is on.
    case collapsed
    case visible
    case dismissing
}

// MARK: - Metrics

/// Every size the HUD draws with, in one place, so the controller (window
/// sizing) and the view (capsule layout) can never disagree.
enum HUDMetrics {
    /// Distance from each window edge to the capsule. Room for the shadow; the
    /// anchor policy subtracts it so the *capsule* keeps a constant gap from
    /// the Dock / screen edge.
    static let insets = PillInsets(top: 22, left: 30, bottom: 30, right: 30)
    /// Deliberately slim: the resting pill is a hairline handle, not a lozenge.
    static let restingCapsule = CGSize(width: 42, height: 14)
    static let expandedHeight: CGFloat = 40
    /// Width while hovered, so the Stop / Cancel pair has room. Otherwise the
    /// capsule hugs its content: at the start that is just the app icon and
    /// name, centred, and it grows from there as words arrive.
    static let hoverMinCapsuleWidth: CGFloat = 176
    /// Never narrower than this, so a one-letter word still makes a capsule.
    static let compactMinCapsuleWidth: CGFloat = 72
    /// Leading padding when the target app icon is shown — the icon sits in the
    /// capsule's round end, so it can be closer to the edge than text.
    static let iconLeadingPadding: CGFloat = 10
    static let textLeadingPadding: CGFloat = 18
    static let trailingPadding: CGFloat = 18
    static let iconSize: CGFloat = 20
    static let iconGap: CGFloat = 9
    /// Width of the soft fade where older words slide out on the left.
    static let fadeWidth: CGFloat = 28

    static let captionNSFont = NSFont.systemFont(ofSize: 15, weight: .medium)
    static let captionFont = Font.system(size: 15, weight: .medium)
    static let labelNSFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let labelFont = Font.system(size: 13, weight: .medium)

    /// Widest the capsule may grow on a screen of this width. Stable for the
    /// whole session: it sizes the fixed stage window.
    static func maxCapsuleWidth(screenWidth: CGFloat) -> CGFloat {
        min(720, max(360, (screenWidth * 0.4).rounded()))
    }

    /// The window the expanded capsule lives in. Fixed for the whole
    /// dictation, so the HUD never moves or resizes while words arrive.
    static func stageWindowSize(maxCapsuleWidth: CGFloat) -> CGSize {
        CGSize(
            width: maxCapsuleWidth + insets.left + insets.right,
            height: expandedHeight + insets.top + insets.bottom
        )
    }

    static var restingWindowSize: CGSize {
        CGSize(
            width: restingCapsule.width + insets.left + insets.right,
            height: restingCapsule.height + insets.top + insets.bottom
        )
    }

    static func leadingPadding(hasIcon: Bool) -> CGFloat {
        hasIcon ? iconLeadingPadding : textLeadingPadding
    }

    /// Horizontal space the capsule spends on everything but the text.
    static func chromeWidth(hasIcon: Bool) -> CGFloat {
        leadingPadding(hasIcon: hasIcon) + (hasIcon ? iconSize + iconGap : 0) + trailingPadding
    }

    /// Single-line width of `string` in `font`, matching SwiftUI's `Text`
    /// layout for the same system font. Measuring synchronously (instead of a
    /// GeometryReader/preference round-trip) lets the capsule width change in
    /// the *same* animation transaction as the text, so both glide together.
    static func width(of string: String, font: NSFont) -> CGFloat {
        guard !string.isEmpty else { return 0 }
        return ceil((string as NSString).size(withAttributes: [.font: font]).width)
    }
}

/// What the capsule shows besides the glow.
enum HUDContent: Equatable {
    case caption
    case label(String, shimmer: Bool)
}

// MARK: - View model

final class SubtitleViewModel: ObservableObject {
    @Published private(set) var finalText: String = ""
    @Published private(set) var interimText: String = ""
    /// Visible tail of the transcript, rebuilt once per text update.
    @Published private(set) var caption: CaptionState = .empty
    @Published var isActive: Bool = false
    @Published var targetAppName: String = ""
    @Published var targetAppIcon: NSImage?
    /// Widest the capsule may grow; fixed for a session (it sizes the window).
    @Published var maxCapsuleWidth: CGFloat = 600
    /// Edge the HUD is anchored to; the capsule hugs that side of the window.
    @Published var edge: PillEdge = .bottom
    /// Voice-glow mic level + processing flags; sampled on a TimelineView so
    /// 60 Hz levels never go through `@Published`.
    let voiceGlow = VoiceGlowTargetBox()
    /// When false, hide live transcript text; the app name and glow still show.
    @Published var showStreamPreview: Bool = true
    /// True while waiting for the provider to finalize / return the transcript.
    @Published var isProcessing: Bool = false
    @Published var processingLabel: String = "Transcribing"
    /// True while the pointer is over the capsule.
    @Published var isHovering: Bool = false
    /// Window/content lifecycle. Kept separate from recording state so
    /// dismissal can finish visually before the window is ordered out.
    @Published var presentationPhase: SubtitlePresentationPhase = .hidden
    /// Capsule target: the expanded caption (true) or the resting pill.
    /// Animated by the controller; the view derives every size from it.
    @Published var expanded = false
    /// True while the window is at its fixed stage size. Lags `expanded` on
    /// collapse, so the shrinking capsule is never clipped by its window.
    @Published var stageWindow = false

    var hasText: Bool {
        !finalText.isEmpty || !interimText.isEmpty
    }

    var hasIcon: Bool { targetAppIcon != nil }

    /// Join style for finalized deltas, matching the active provider. Soniox
    /// tokens carry their own word-boundary spacing; Deepgram spans do not.
    private var joinStyle: TranscriptTokenJoinStyle {
        SettingsStore.shared.sttProvider.transcriptJoinStyle
    }

    /// Space between finalized and interim text so words never glue together.
    /// Concatenate providers already carry their own spacing.
    var interimJoiner: String? {
        guard joinStyle == .spaceBetweenUnpadded else { return nil }
        guard !finalText.isEmpty, !interimText.isEmpty,
              !finalText.hasSuffix(" "), !interimText.hasPrefix(" ") else { return nil }
        return " "
    }

    var content: HUDContent {
        if showStreamPreview, !caption.chunks.isEmpty { return .caption }
        if isProcessing { return .label(processingLabel, shimmer: true) }
        return .label(targetAppName.isEmpty ? "Listening" : targetAppName, shimmer: false)
    }

    /// Width the content wants, before clamping to the capsule's range.
    var contentWidth: CGFloat {
        switch content {
        case .caption:
            return caption.naturalWidth
        case .label(let text, _):
            return HUDMetrics.width(of: text, font: HUDMetrics.labelNSFont)
        }
    }

    /// Widest the text area can be inside the widest capsule.
    var maxViewportWidth: CGFloat {
        max(0, maxCapsuleWidth - HUDMetrics.chromeWidth(hasIcon: hasIcon))
    }

    /// Size the capsule is heading for right now.
    var targetCapsuleSize: CGSize {
        guard expanded else { return HUDMetrics.restingCapsule }
        let wanted = HUDMetrics.chromeWidth(hasIcon: hasIcon) + contentWidth
        let floor = (isHovering && isActive) ? HUDMetrics.hoverMinCapsuleWidth : HUDMetrics.compactMinCapsuleWidth
        let width = min(maxCapsuleWidth, max(floor, wanted))
        return CGSize(width: width.rounded(.up), height: HUDMetrics.expandedHeight)
    }

    /// Reset for a new dictation. The controller animates `presentationPhase`
    /// and `expanded` afterwards, so the capsule grows from its resting state.
    func prepareSession(appName: String, appIcon: NSImage?) {
        finalText = ""
        interimText = ""
        caption = .empty
        isProcessing = false
        processingLabel = "Transcribing"
        isHovering = false
        targetAppName = appName
        targetAppIcon = appIcon
        voiceGlow.reset()
        voiceGlow.setActive(true)
        showStreamPreview = SettingsStore.shared.showStreamPreview
        isActive = true
    }

    func beginDismissal() {
        guard presentationPhase != .hidden else { return }
        isActive = false
        isHovering = false
        voiceGlow.setActive(false)
        presentationPhase = .dismissing
        expanded = false
    }

    /// Start morphing back into the resting pill. Text is kept until the
    /// collapse lands (`collapse()`), so the caption fades with the capsule
    /// instead of blinking out first.
    func beginCollapse() {
        isActive = false
        isHovering = false
        voiceGlow.setActive(false)
        presentationPhase = .collapsed
        expanded = false
    }

    func finishHide() {
        presentationPhase = .hidden
        expanded = false
        clearSession()
    }

    /// The resting pill, fully reset. Used once a collapse has landed and
    /// whenever the floating pill is (re)shown.
    func collapse() {
        presentationPhase = .collapsed
        expanded = false
        clearSession()
    }

    private func clearSession() {
        isActive = false
        finalText = ""
        interimText = ""
        caption = .empty
        isProcessing = false
        processingLabel = "Transcribing"
        isHovering = false
        targetAppName = ""
        targetAppIcon = nil
        voiceGlow.reset()
    }

    /// Finals are accepted while processing too: real-time providers flush
    /// their last words *after* the user stops, and the caption stays on
    /// screen through "Transcribing", so those words should land.
    func updateFinal(_ text: String) {
        guard showStreamPreview else { return }
        finalText = TranscriptJoinPolicy.join(left: finalText, right: text, style: joinStyle)
        interimText = ""
        rebuildCaption()
    }

    func updateInterim(_ text: String) {
        guard showStreamPreview, text != interimText else { return }
        interimText = text
        rebuildCaption()
    }

    /// Post-stop waiting state: the edge beam runs; any caption stays put so
    /// nothing jumps, and an empty capsule says "Transcribing".
    func showProcessing(label: String = "Transcribing") {
        isProcessing = true
        processingLabel = label
        if !interimText.isEmpty {
            interimText = ""
            rebuildCaption()
        }
        voiceGlow.setProcessing(true)
        voiceGlow.setActive(true)
    }

    func clearProcessing() {
        isProcessing = false
        voiceGlow.setProcessing(false)
        // The caption stays visible briefly after processing; keep glow until hide.
        voiceGlow.setActive(isActive)
    }

    func clearText() {
        finalText = ""
        interimText = ""
        caption = .empty
    }

    /// Overall mic level 0…1 for the Voice glow; main thread, ~60 Hz.
    func updateLevel(_ level: Float) {
        voiceGlow.update(level: level)
    }

    private func rebuildCaption() {
        let rebuilt = CaptionBuilder.build(
            final: finalText,
            joiner: interimJoiner,
            interim: interimText,
            viewportWidth: maxViewportWidth,
            measure: { HUDMetrics.width(of: $0, font: HUDMetrics.captionNSFont) }
        )
        if rebuilt != caption { caption = rebuilt }
    }
}

// MARK: - Palette

/// Appearance-dependent colors for the HUD. The window inherits the app's
/// appearance (see `AppearanceController`), so this follows Settings → Theme.
struct HUDPalette {
    let isDark: Bool

    var primaryText: Color { isDark ? Color.white.opacity(0.96) : Color(hex: 0x0E0F12).opacity(0.92) }
    // Read on the colour glow, so stronger than on a flat plate.
    var interimText: Color { isDark ? Color.white.opacity(0.64) : Color(hex: 0x0E0F12).opacity(0.58) }
    var labelText: Color { isDark ? Color.white.opacity(0.86) : Color(hex: 0x0E0F12).opacity(0.78) }

    /// Body of the capsule when the glow is not drawn (resting pill).
    var shellGradient: LinearGradient {
        let colors = isDark
            ? [Color(hex: 0x2A2C31), Color(hex: 0x16171B), Color(hex: 0x0A0B0E)]
            : [Color.white, Color(hex: 0xF7F8FA), Color(hex: 0xEEF0F3)]
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    /// Hairline rim: a top-lit glass edge on dark, a soft outline on light so
    /// a white capsule still reads on white documents.
    var rimGradient: LinearGradient {
        let colors = isDark
            ? [Color.white.opacity(0.18), Color.white.opacity(0.05), Color.white.opacity(0.02)]
            : [Color.black.opacity(0.07), Color.black.opacity(0.09), Color.black.opacity(0.13)]
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    /// Rim over the colour glow: a faint light edge only. The plain rim's dark
    /// outline (light mode) read as a thin grey line around the colours.
    var glowRimGradient: LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(isDark ? 0.22 : 0.45), Color.white.opacity(0.04)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var ambientShadow: Color { Color.black.opacity(isDark ? 0.34 : 0.13) }
    var keyShadow: Color { Color.black.opacity(isDark ? 0.24 : 0.08) }

    /// Resting pill opacity: faint until hovered so it never competes with work.
    var restingOpacity: Double { isDark ? 0.36 : 0.66 }
    var hoverOpacity: Double { 0.95 }

    var actionFill: Color { isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.06) }
    var actionPrimaryFill: Color { isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.10) }
    var actionStroke: Color { isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.08) }
    var actionForeground: Color { isDark ? Color.white.opacity(0.96) : Color(hex: 0x0E0F12).opacity(0.9) }
}

// MARK: - View

struct SubtitleView: View {
    @ObservedObject var viewModel: SubtitleViewModel
    var onToggle: (() -> Void)?
    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var palette: HUDPalette { HUDPalette(isDark: colorScheme == .dark) }

    var body: some View {
        capsule
            .padding(HUDMetrics.insets.edgeInsets)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: anchorAlignment)
    }

    /// The capsule hugs the anchored edge of its window. Both window sizes are
    /// anchored on that same edge, so swapping the resting window for the
    /// stage window never moves the capsule on screen.
    private var anchorAlignment: Alignment {
        switch viewModel.edge {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .leading
        case .right: return .trailing
        }
    }

    private var size: CGSize { viewModel.targetCapsuleSize }
    private var isExpanded: Bool { viewModel.expanded }
    private var showsActions: Bool { isExpanded && viewModel.isHovering && viewModel.isActive }
    private var glowVisible: Bool { isExpanded && (viewModel.isActive || viewModel.isProcessing) }

    private var shellOpacity: Double {
        switch viewModel.presentationPhase {
        case .hidden, .dismissing:
            return 0
        case .visible:
            return 1
        case .collapsed:
            if isExpanded { return 1 }
            return viewModel.isHovering ? palette.hoverOpacity : palette.restingOpacity
        }
    }

    private var capsule: some View {
        ZStack {
            shell
            if glowVisible {
                glow.transition(.opacity)
            }
            rim
            if isExpanded {
                content
                    .opacity(showsActions ? 0 : 1)
                    .blur(radius: showsActions ? 3 : 0)
                    .transition(contentTransition)
            }
            if showsActions {
                actions.transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Capsule(style: .continuous))
        .onHover { hovering in
            guard hovering != viewModel.isHovering else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                viewModel.isHovering = hovering
            }
        }
        .gesture(
            SpatialTapGesture().onEnded { value in
                handleTap(at: value.location)
            }
        )
        .contextMenu {
            if viewModel.isActive {
                Button("Stop Dictation") { onStop?() }
                Button("Cancel Dictation") { onCancel?() }
            }
            Button("Hide Pill") { SettingsStore.shared.showFloatingPill = false }
        }
        .help(isExpanded ? "Dictating — hover for Stop or Cancel" : "Click to start dictation")
        .opacity(shellOpacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isExpanded ? "Alir dictation" : "Start dictation")
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            if isExpanded { onStop?() } else { onToggle?() }
        }
        .accessibilityAction(named: "Cancel dictation") { onCancel?() }
    }

    private var accessibilityValue: String {
        switch viewModel.content {
        case .caption:
            return viewModel.caption.chunks.map(\.text).joined()
        case .label(let text, _):
            return text
        }
    }

    /// Words arrive after the capsule has mostly inflated, and leave quickly
    /// on collapse so the shrinking shell never squeezes text.
    private var contentTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.06)),
            removal: .opacity.animation(.easeIn(duration: 0.08))
        )
    }

    // MARK: Layers

    private var shellShadowScale: CGFloat { isExpanded ? 1 : 0.42 }

    private var shell: some View {
        // Under the glow the shell takes the glow's own base colour: the glow
        // is clipped with anti-aliasing, and a near-black shell showed through
        // that edge as a thin dark ring.
        Capsule(style: .continuous)
            .fill(glowVisible
                  ? AnyShapeStyle(VoiceGlowBeamView.baseColor(isDark: palette.isDark))
                  : AnyShapeStyle(palette.shellGradient))
            .shadow(color: palette.ambientShadow, radius: 14 * shellShadowScale, y: 6 * shellShadowScale)
            .shadow(color: palette.keyShadow, radius: 3 * shellShadowScale, y: 1.5 * shellShadowScale)
            .allowsHitTesting(false)
    }

    private var rim: some View {
        Capsule(style: .continuous)
            .strokeBorder(glowVisible ? palette.glowRimGradient : palette.rimGradient, lineWidth: 1)
            .allowsHitTesting(false)
    }

    private var glow: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !glowVisible)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            VoiceGlowBeamView.capsuleBackground(
                frame: viewModel.voiceGlow.frame(at: time),
                time: time,
                palette: .colorful,
                isDark: palette.isDark,
                reduceMotion: reduceMotion
            )
        }
        .clipShape(Capsule(style: .continuous))
        .allowsHitTesting(false)
    }

    // MARK: Content

    private var content: some View {
        HStack(spacing: HUDMetrics.iconGap) {
            if let icon = viewModel.targetAppIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: HUDMetrics.iconSize, height: HUDMetrics.iconSize)
                    .accessibilityHidden(true)
            }
            ZStack(alignment: .leading) {
                switch viewModel.content {
                case .caption:
                    CaptionTicker(
                        chunks: viewModel.caption.chunks,
                        naturalWidth: viewModel.caption.naturalWidth,
                        viewportWidth: viewportWidth,
                        palette: palette,
                        reduceMotion: reduceMotion
                    )
                    .transition(.opacity)
                case .label(let text, let shimmer):
                    HUDLabel(text: text, shimmer: shimmer && !reduceMotion, palette: palette)
                        .frame(width: viewportWidth, alignment: .leading)
                        .transition(.opacity)
                }
            }
            .frame(width: viewportWidth, height: size.height)
        }
        .padding(.leading, HUDMetrics.leadingPadding(hasIcon: viewModel.hasIcon))
        .padding(.trailing, HUDMetrics.trailingPadding)
        // Fill the *animating* capsule (not the target size) and clip to it:
        // while the capsule grows around a new word, the word is revealed by
        // the growing edge instead of spilling past the shell.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .clipShape(Capsule(style: .continuous))
        .allowsHitTesting(false)
    }

    private var viewportWidth: CGFloat {
        max(0, size.width - HUDMetrics.chromeWidth(hasIcon: viewModel.hasIcon))
    }

    // MARK: Actions

    /// Stop and Cancel, drawn as a centred pair. The visuals are inert — the
    /// capsule is the single interactive surface and routes taps by point
    /// (a second hit-testable layer used to steal hover and flicker).
    private var actions: some View {
        let rects = PillActionsLayout.actionRects(in: size)
        return ZStack(alignment: .topLeading) {
            actionVisual(rects.stop, systemImage: "stop.fill", title: "Stop", isPrimary: true)
            actionVisual(rects.cancel, systemImage: "xmark", title: "Cancel", isPrimary: false)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func actionVisual(_ rect: CGRect, systemImage: String, title: String, isPrimary: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
            if rect.width >= 72 {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
        }
        .foregroundStyle(palette.actionForeground)
        .frame(width: rect.width, height: rect.height)
        .background(isPrimary ? palette.actionPrimaryFill : palette.actionFill, in: Capsule())
        .overlay(Capsule().strokeBorder(palette.actionStroke, lineWidth: 0.5))
        .offset(x: rect.minX, y: rect.minY)
    }

    private func handleTap(at point: CGPoint) {
        guard isExpanded else {
            onToggle?()
            return
        }
        guard showsActions else { return }
        switch PillActionsLayout.action(at: point, in: size) {
        case .stop: onStop?()
        case .cancel: onCancel?()
        case nil: break
        }
    }
}

// MARK: - Caption ticker

/// The live transcript as a one-line ticker.
///
/// The words are laid out at their natural width and pinned to the trailing
/// edge of a clipped viewport. While they fit, the capsule grows around them
/// (centred on screen); once it is at full width, each new word pushes the
/// line left — older words glide out under a soft fade. Both motions ride the
/// same spring as the text update, so the HUD stays centred and calm.
struct CaptionTicker: View {
    let chunks: [CaptionChunk]
    let naturalWidth: CGFloat
    let viewportWidth: CGFloat
    let palette: HUDPalette
    let reduceMotion: Bool

    private var overflows: Bool { naturalWidth > viewportWidth + 0.5 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(chunks) { chunk in
                Text(chunk.text)
                    .foregroundStyle(chunk.isFinal ? palette.primaryText : palette.interimText)
                    .transition(wordTransition)
            }
        }
        .font(HUDMetrics.captionFont)
        .lineLimit(1)
        .fixedSize()
        // Trailing once the line overflows (new words push it left); leading
        // while it fits, so a short line sits right after the icon. At the
        // switch the two alignments coincide, so nothing jumps.
        .frame(width: viewportWidth, alignment: overflows ? .trailing : .leading)
        .clipped()
        .mask(leadingFade)
    }

    /// New words fade in from a slight blur and offset; words that scroll out
    /// of the tail window are already off-screen, so they just go.
    private var wordTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .modifier(
                active: WordAppearance(progress: 0),
                identity: WordAppearance(progress: 1)
            ),
            removal: .identity
        )
    }

    private var leadingFade: some View {
        HStack(spacing: 0) {
            ZStack {
                LinearGradient(
                    colors: [.black.opacity(0), .black],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                Color.black.opacity(overflows ? 0 : 1)
            }
            .frame(width: min(HUDMetrics.fadeWidth, viewportWidth))
            Color.black
        }
    }
}

/// Blur-fade-slide used for a word as it arrives.
private struct WordAppearance: ViewModifier {
    var progress: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(Double(progress))
            .blur(radius: (1 - progress) * 4)
            .offset(x: (1 - progress) * 6)
    }
}

/// App name / "Transcribing" label, with an optional travelling shimmer.
private struct HUDLabel: View {
    let text: String
    let shimmer: Bool
    let palette: HUDPalette

    var body: some View {
        let label = Text(text)
            .font(HUDMetrics.labelFont)
            .lineLimit(1)
            .fixedSize()
        if shimmer {
            label
                .foregroundStyle(palette.labelText)
                .overlay {
                    TimelineView(.animation) { context in
                        let period = 1.6
                        let phase = context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: period) / period
                        GeometryReader { proxy in
                            let width = proxy.size.width
                            LinearGradient(
                                colors: [.clear, palette.primaryText, .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: max(24, width * 0.45))
                            .offset(x: -width * 0.45 + CGFloat(phase) * width * 1.45)
                        }
                    }
                    .mask(label)
                }
        } else {
            label.foregroundStyle(palette.labelText)
        }
    }
}

// MARK: - Window

/// HUD panel that never activates the app and never takes key focus.
///
/// Clicking the pill must not disturb the app the user is dictating into: if
/// the app becomes frontmost the field loses focus, the transcript is captured
/// against the wrong app, and the paste goes nowhere. `.nonactivatingPanel` is
/// what stops AppKit from activating the app on a click; the key overrides keep
/// the panel from taking focus even so.
final class DictationHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Controller

final class SubtitleOverlay {
    static let shared = SubtitleOverlay()

    let viewModel = SubtitleViewModel()
    private var window: NSWindow?
    /// Finishes a collapse / dismissal once the capsule animation has landed.
    private var pendingSettle: DispatchWorkItem?
    private let spaceObserver = SpaceFollowingWindow.SpaceObserver()
    private var screenParametersToken: NSObjectProtocol?
    private var mouseMonitors: [Any] = []
    var onToggle: (() -> Void)?
    var onStop: (() -> Void)?
    var onCancel: (() -> Void)?

    /// Capsule grow / shrink. Critically damped enough to never wobble, quick
    /// enough to feel immediate.
    private static let morphAnimation: Animation = .spring(response: 0.26, dampingFraction: 0.9)
    /// Must outlast `morphAnimation` so the window is not resized mid-morph.
    private static let morphSettleDelay: TimeInterval = 0.38
    /// Text updates: soft enough to read as a glide, and it retargets smoothly
    /// when the next interim lands before the last one settled.
    private static let captionAnimation: Animation = .spring(response: 0.3, dampingFraction: 0.92)

    private init() {}

    private var isFloatingPillEnabled: Bool { SettingsStore.shared.showFloatingPill }

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func animate(_ animation: Animation, _ changes: () -> Void) {
        if reduceMotion {
            changes()
        } else {
            withAnimation(animation, changes)
        }
    }

    private func cancelPendingSettle() {
        pendingSettle?.cancel()
        pendingSettle = nil
    }

    private func settle(after delay: TimeInterval, _ work: @escaping () -> Void) {
        cancelPendingSettle()
        let item = DispatchWorkItem { [weak self] in
            self?.pendingSettle = nil
            work()
        }
        pendingSettle = item
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : delay), execute: item)
    }

    // MARK: Floating pill presence

    /// Match the on-screen presence to the `showFloatingPill` / `pillEdge`
    /// settings: rest as the small pill when enabled, disappear when disabled.
    func refreshFloatingPresence() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.isFloatingPillEnabled {
                let wasHidden = self.window?.isVisible != true
                self.ensureWindow()
                if self.viewModel.presentationPhase == .hidden {
                    self.cancelPendingSettle()
                    self.viewModel.collapse()
                    self.viewModel.stageWindow = false
                }
                self.beginFollowing()
                self.repositionWindow()
                guard let window = self.window else { return }
                if wasHidden {
                    window.alphaValue = 0
                    window.orderFrontRegardless()
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.2
                        window.animator().alphaValue = 1
                    }
                } else {
                    // May be mid-fade from a dismissal that is now cancelled.
                    window.animator().alphaValue = 1
                    window.orderFrontRegardless()
                }
            } else if self.viewModel.presentationPhase == .collapsed {
                self.dismissPill()
            }
        }
    }

    /// Setting turned off while resting: fade the pill out and order it away.
    private func dismissPill() {
        guard let window else {
            viewModel.finishHide()
            return
        }
        cancelPendingSettle()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self else { return }
            // Dictation may have started, or the pill been switched back on
            // (⌃⌥P twice), while the fade ran.
            guard self.viewModel.presentationPhase == .collapsed,
                  !self.isFloatingPillEnabled else {
                window.alphaValue = 1
                return
            }
            self.viewModel.finishHide()
            self.spaceObserver.stop()
            window.orderOut(nil)
            window.alphaValue = 1
        })
    }

    // MARK: Session lifecycle

    func show(appName: String, appIcon: NSImage?) {
        DispatchQueue.main.async {
            self.cancelPendingSettle()
            self.ensureWindow()
            self.viewModel.maxCapsuleWidth = self.currentMaxCapsuleWidth()
            self.viewModel.prepareSession(appName: appName, appIcon: appIcon)
            self.beginFollowing()

            // Switch to the fixed stage window first, with the capsule still at
            // its resting size (same screen position — both windows are
            // anchored to the same edge). The window then never changes again
            // until the session ends: words only move things *inside* it.
            self.viewModel.stageWindow = true
            self.repositionWindow()
            if let window = self.window {
                window.alphaValue = 1
                window.orderFrontRegardless()
                SpaceFollowingWindow.reaffirmWithTransitionPasses(window) {
                    self.repositionWindow()
                }
            }

            // Grow on the next turn, once the resting frame has been drawn in
            // the new window, so the morph has a real starting point.
            DispatchQueue.main.async {
                guard self.viewModel.stageWindow, self.viewModel.isActive else { return }
                self.animate(Self.morphAnimation) {
                    self.viewModel.presentationPhase = .visible
                    self.viewModel.expanded = true
                }
                // The capsule just claimed more of the window; a pointer
                // already resting there should hover it without moving first.
                self.updatePointerPassthrough()
            }
        }
    }

    func hide() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.window != nil else {
                self.viewModel.finishHide()
                return
            }

            if self.isFloatingPillEnabled {
                // Morph back into the resting pill; the stage window stays
                // until the capsule has finished shrinking, so nothing clips.
                self.animate(Self.morphAnimation) { self.viewModel.beginCollapse() }
                self.settle(after: Self.morphSettleDelay) { [weak self] in
                    self?.finishCollapse()
                }
                return
            }

            // No resting pill: the capsule shrinks and fades, then the window goes.
            self.animate(Self.morphAnimation) { self.viewModel.beginDismissal() }
            self.settle(after: Self.morphSettleDelay) { [weak self] in
                guard let self else { return }
                // The pill may have been enabled while the caption faded out;
                // rest as the pill instead of ordering the window away.
                if self.isFloatingPillEnabled {
                    self.finishCollapse()
                    return
                }
                self.viewModel.stageWindow = false
                self.viewModel.finishHide()
                self.spaceObserver.stop()
                self.window?.orderOut(nil)
            }
        }
    }

    /// Hand the window back to pill size once the collapse has landed.
    private func finishCollapse() {
        guard !viewModel.expanded else { return }
        viewModel.collapse()
        viewModel.stageWindow = false
        repositionWindow()
        if isFloatingPillEnabled {
            window?.orderFrontRegardless()
        }
    }

    // MARK: Live updates

    func updateFinal(_ text: String) {
        DispatchQueue.main.async {
            guard self.viewModel.showStreamPreview else { return }
            self.animate(Self.captionAnimation) { self.viewModel.updateFinal(text) }
        }
    }

    func updateInterim(_ text: String) {
        DispatchQueue.main.async {
            guard self.viewModel.showStreamPreview else { return }
            self.animate(Self.captionAnimation) { self.viewModel.updateInterim(text) }
        }
    }

    func showProcessing(label: String = "Transcribing") {
        DispatchQueue.main.async {
            self.animate(Self.captionAnimation) { self.viewModel.showProcessing(label: label) }
        }
    }

    func showReconnecting() {
        showProcessing(label: "Reconnecting…")
    }

    func clearProcessing() {
        DispatchQueue.main.async {
            self.animate(Self.captionAnimation) { self.viewModel.clearProcessing() }
        }
    }

    func clearText() {
        DispatchQueue.main.async {
            self.animate(Self.captionAnimation) { self.viewModel.clearText() }
        }
    }

    /// Overall mic level 0…1 for the Voice glow; any thread, coalesced to main.
    func updateLevel(_ level: Float) {
        if Thread.isMainThread {
            viewModel.updateLevel(level)
        } else {
            DispatchQueue.main.async {
                self.viewModel.updateLevel(level)
            }
        }
    }

    // MARK: Debug

    /// Debug aid: renders the overlay's content to PNG for visual checks.
    func snapshotForDebug(to path: String) {
        guard let window = window else { return }
        AppDelegate.snapshot(window: window, to: path)
    }

    /// Debug aid: renders the HUD's content *offscreen* at the size the
    /// controller picked. A plain `NSHostingView` is not layer-backed, so
    /// `cacheDisplay` actually draws it — unlike the live window, which renders
    /// through layers and comes out blank without a WindowServer session.
    func snapshotContentForDebug(to path: String) {
        let size = window?.frame.size ?? .zero
        guard size.width > 1, size.height > 1 else { return }
        // The live window clears hover as soon as the pointer is elsewhere, so
        // the hover actions can only be rendered by forcing the state here.
        if ProcessInfo.processInfo.environment["TYPESTER_FORCE_HOVER"] != nil {
            viewModel.isHovering = true
        }
        Debug.log(
            "snapshot: size=\(Int(size.width))x\(Int(size.height))"
                + " expanded=\(viewModel.expanded)"
                + " hovering=\(viewModel.isHovering)"
                + " stageWindow=\(viewModel.stageWindow)"
        )
        let view = SubtitleView(
            viewModel: viewModel,
            onToggle: {},
            onStop: {},
            onCancel: {}
        )
        .environment(\.colorScheme, NSApp.effectiveAppearance.isDark ? .dark : .light)
        AppDelegate.snapshot(view: view, size: size, to: path)
    }

    /// Debug aid for `TYPESTER_PILL_MODE=collapsed`: rest as the small pill
    /// without touching the user's settings.
    func demoCollapsedPill() {
        DispatchQueue.main.async {
            self.cancelPendingSettle()
            self.ensureWindow()
            self.viewModel.collapse()
            self.viewModel.stageWindow = false
            self.beginFollowing()
            self.repositionWindow()
            self.window?.orderFrontRegardless()
        }
    }

    // MARK: Window plumbing

    private func ensureWindow() {
        guard window == nil else { return }

        viewModel.maxCapsuleWidth = currentMaxCapsuleWidth()
        let hosting = NSHostingView(
            rootView: SubtitleView(
                viewModel: viewModel,
                onToggle: { [weak self] in self?.onToggle?() },
                onStop: { [weak self] in self?.onStop?() },
                onCancel: { [weak self] in self?.onCancel?() }
            )
        )

        let window = DictationHUDPanel(
            contentRect: NSRect(origin: .zero, size: HUDMetrics.restingWindowSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        SpaceFollowingWindow.configure(window)
        // A panel hides itself whenever its app deactivates by default — and a
        // non-activating panel's app is permanently deactivated by design, so
        // without this it would work only while the app happened to be
        // frontmost and vanish in real use.
        window.hidesOnDeactivate = false
        window.acceptsMouseMovedEvents = true
        window.ignoresMouseEvents = false
        // Never let AppKit animate frame changes: the window only ever swaps
        // between two sizes while the capsule sits still inside it.
        window.animationBehavior = .none
        hosting.wantsLayer = true
        hosting.layer?.masksToBounds = false
        // The window's size is ours alone (resting or stage). Without this the
        // hosting view would impose its content's min/ideal size on it.
        hosting.sizingOptions = []
        window.contentView = hosting

        self.window = window
        installPointerPassthrough()
        Debug.log(
            "HUD window configured: nonactivatingPanel="
                + "\(window.styleMask.contains(.nonactivatingPanel))"
                + " canBecomeKey=\(window.canBecomeKey)"
                + " hidesOnDeactivate=\(window.hidesOnDeactivate)"
                + " level=\(window.level.rawValue)"
        )
    }

    /// The window is larger than the capsule (shadow room, and the fixed stage
    /// while dictating), so it only takes the mouse while the pointer is over
    /// the capsule itself. Everywhere else clicks fall through to the app
    /// underneath — without relying on AppKit's per-pixel alpha hit-testing,
    /// which layer-backed SwiftUI content does not reliably get.
    ///
    /// Two monitors cover both states: the global one sees moves while the
    /// window ignores the mouse (events go to other apps), the local one sees
    /// moves while it accepts them. Mouse monitors need no Accessibility grant.
    private func installPointerPassthrough() {
        guard mouseMonitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.updatePointerPassthrough()
        }) {
            mouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.updatePointerPassthrough()
            return event
        }) {
            mouseMonitors.append(local)
        }
    }

    private func updatePointerPassthrough() {
        guard let window, window.isVisible else { return }
        let overCapsule = capsuleScreenRect(in: window.frame)
            .insetBy(dx: -2, dy: -2)
            .contains(NSEvent.mouseLocation)
        if window.ignoresMouseEvents == overCapsule {
            window.ignoresMouseEvents = !overCapsule
        }
    }

    /// Where the capsule sits on screen, mirroring `SubtitleView`'s layout:
    /// inset by the shadow room and aligned to the anchored edge.
    private func capsuleScreenRect(in frame: NSRect) -> NSRect {
        let insets = HUDMetrics.insets
        let size = viewModel.targetCapsuleSize
        let content = NSRect(
            x: frame.minX + insets.left,
            y: frame.minY + insets.bottom,
            width: max(0, frame.width - insets.left - insets.right),
            height: max(0, frame.height - insets.top - insets.bottom)
        )
        let x: CGFloat
        let y: CGFloat
        switch viewModel.edge {
        case .bottom:
            x = content.midX - size.width / 2
            y = content.minY
        case .top:
            x = content.midX - size.width / 2
            y = content.maxY - size.height
        case .left:
            x = content.minX
            y = content.midY - size.height / 2
        case .right:
            x = content.maxX - size.width
            y = content.midY - size.height / 2
        }
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func beginFollowing() {
        beginSpaceFollowing()
        beginScreenParameterFollowing()
    }

    private func beginSpaceFollowing() {
        spaceObserver.start(
            shouldReassert: { [weak self] in
                guard let self, self.window != nil else { return false }
                // Reassert for the whole on-screen lifecycle, including the
                // resting pill — not only the fully visible phase.
                return self.viewModel.presentationPhase != .hidden || self.viewModel.isActive
            },
            handler: { [weak self] in
                guard let self, let window = self.window else { return }
                SpaceFollowingWindow.reaffirmWithTransitionPasses(window) {
                    self.repositionWindow()
                }
            }
        )
    }

    /// Re-anchor when the Dock is resized / moved / toggled, or the display
    /// changes. Notification-driven — no polling, no timers.
    private func beginScreenParameterFollowing() {
        guard screenParametersToken == nil else { return }
        screenParametersToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.window != nil else { return }
            guard self.viewModel.presentationPhase != .hidden else { return }
            let width = self.currentMaxCapsuleWidth()
            if abs(self.viewModel.maxCapsuleWidth - width) > 0.5 {
                self.viewModel.maxCapsuleWidth = width
            }
            self.repositionWindow()
        }
    }

    private func currentMaxCapsuleWidth() -> CGFloat {
        HUDMetrics.maxCapsuleWidth(screenWidth: (NSScreen.main ?? NSScreen.screens.first)?.frame.width ?? 1440)
    }

    /// Place the window for the current state. Called on show/collapse, on
    /// Space changes and screen changes — never per word.
    private func repositionWindow() {
        guard let window = window,
              let screen = NSScreen.main ?? NSScreen.screens.first else { return }

        let edge = SettingsStore.shared.pillEdge
        if viewModel.edge != edge { viewModel.edge = edge }

        let size = viewModel.stageWindow
            ? HUDMetrics.stageWindowSize(maxCapsuleWidth: viewModel.maxCapsuleWidth)
            : HUDMetrics.restingWindowSize

        let origin = PillAnchorPolicy.origin(
            windowSize: size,
            screen: (frame: screen.frame, visibleFrame: screen.visibleFrame),
            dock: DockPreferencesReader.current(),
            edge: edge,
            insets: HUDMetrics.insets
        )
        // Whole points: a fractional origin makes the capsule's hairline rim
        // shimmer as it is resampled on every frame.
        let newFrame = NSRect(
            x: origin.x.rounded(),
            y: origin.y.rounded(),
            width: size.width,
            height: size.height
        )
        guard window.frame != newFrame else { return }

        Debug.log("Overlay reposition: x=\(Int(newFrame.minX)) y=\(Int(newFrame.minY)) w=\(Int(size.width)) h=\(Int(size.height)) stage=\(viewModel.stageWindow)")
        window.setFrame(newFrame, display: true)
        updatePointerPassthrough()
    }
}

private extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

/// The Dock's own preferences. `NSScreen.visibleFrame` cannot be trusted for an
/// auto-hiding Dock (macOS reports it as if it were absent, and never updates
/// when it reveals), so the pill reserves the Dock's configured band instead.
enum DockPreferencesReader {
    static func current() -> DockPreferences {
        guard let dock = UserDefaults(suiteName: "com.apple.dock") else {
            return .fallback
        }
        let tile = dock.double(forKey: "tilesize")
        let large = dock.double(forKey: "largesize")
        return DockPreferences(
            autohide: dock.bool(forKey: "autohide"),
            orientation: dock.string(forKey: "orientation") ?? "bottom",
            tileSize: tile > 0 ? CGFloat(tile) : DockPreferences.fallback.tileSize,
            magnification: dock.bool(forKey: "magnification"),
            largeSize: large > 0 ? CGFloat(large) : DockPreferences.fallback.largeSize
        )
    }
}

extension PillInsets {
    var edgeInsets: EdgeInsets {
        EdgeInsets(top: top, leading: left, bottom: bottom, trailing: right)
    }

    var nsEdgeInsets: NSEdgeInsets {
        NSEdgeInsets(top: top, left: left, bottom: bottom, right: right)
    }
}
