import AppKit
import SwiftUI
import TypesterCore

/// Welcome-step hero: the floating dictation capsule with Alir's flowing
/// gradient (deep blue → violet → pink → orange) while spoken words drift
/// into the caption, the way the live caption looks while you dictate.
struct DictationHeroAnimation: View {
    static let phrases = [
        "Let’s move the launch to Thursday.",
        "Remind me to call Mom after lunch.",
        "Halo, aku sampai jam tujuh ya."
    ]
    private static let phraseDuration = 4.6
    private static var period: Double { phraseDuration * Double(phrases.count) }

    var body: some View {
        LoopingClock(period: Self.period, restingTime: 3.2) { t, reduced in
            HeroFrame(t: t, reduced: reduced, phraseDuration: Self.phraseDuration, period: Self.period)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(AppBrand.name)'s dictation caption: your words appear as you speak.")
    }
}

private struct HeroFrame: View {
    let t: Double
    let reduced: Bool
    let phraseDuration: Double
    let period: Double

    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    static let capsuleSize = CGSize(width: 392, height: 54)

    /// 0…1 around one loop, so every cyclic motion closes seamlessly.
    private var loop: Double { t / period }

    var body: some View {
        ZStack {
            ambientBlobs
            capsule
        }
    }

    // MARK: Ambient

    /// Soft colored light behind the capsule. Radial gradients rather than a
    /// blur filter, so it renders identically everywhere (snapshots included).
    private var ambientBlobs: some View {
        let stops = Codex.glowStops
        let strength = isDark ? 0.55 : 0.34
        return ZStack {
            blob(stops[0], x: -130, y: 4, phase: 0, strength: strength)
            blob(stops[2], x: 0, y: -6, phase: 0.33, strength: strength * 0.9)
            blob(stops[4], x: 130, y: 6, phase: 0.66, strength: strength)
        }
        .allowsHitTesting(false)
    }

    private func blob(_ color: Color, x: CGFloat, y: CGFloat, phase: Double, strength: Double) -> some View {
        let angle = 2 * Double.pi * (loop + phase)
        let wobble = reduced ? 0 : 1.0
        return Ellipse()
            .fill(
                RadialGradient(
                    colors: [color.opacity(strength), color.opacity(strength * 0.35), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: 150
                )
            )
            .frame(width: 300, height: 190)
            .offset(
                x: x + CGFloat(sin(angle) * 24 * wobble),
                y: y + CGFloat(cos(angle * 2) * 10 * wobble)
            )
    }

    // MARK: Capsule

    private var bodyColor: Color { isDark ? Color(hex: 0x0B0C10) : Color(hex: 0xFCFCFE) }

    /// Gradient stops repeated so the sliding fill wraps without a seam.
    private var flowingStops: [Color] {
        let stops = Codex.glowStops
        return stops + stops + [stops[0]]
    }

    /// Two full gradient cycles per loop.
    private var flowShift: CGFloat { CGFloat((loop * 2).truncatingRemainder(dividingBy: 1)) }

    private var flowingFill: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            LinearGradient(colors: flowingStops, startPoint: .leading, endPoint: .trailing)
                .frame(width: w * 2)
                .offset(x: -w * flowShift)
        }
    }

    private var capsule: some View {
        let size = Self.capsuleSize
        let shape = Capsule(style: .continuous)
        return ZStack {
            shape.fill(bodyColor)

            // Inner bloom rising from the bottom edge.
            flowingFill
                .frame(width: size.width, height: size.height)
                .mask(
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.35), .black],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .opacity(isDark ? 0.62 : 0.34)
                .clipShape(shape)

            // Edge beam riding around the capsule.
            shape
                .stroke(
                    AngularGradient(
                        colors: flowingStops + [.white.opacity(isDark ? 0.9 : 0.5), Codex.glowStops[0]],
                        center: .center,
                        angle: .degrees(360 * Double(flowShift))
                    ),
                    lineWidth: 1.4
                )
                .opacity(isDark ? 0.9 : 0.75)
            shape.stroke(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06), lineWidth: 0.5)

            captionRow
                .padding(.horizontal, 16)
        }
        .frame(width: size.width, height: size.height)
        .shadow(color: Codex.glowStops[1].opacity(isDark ? 0.45 : 0.3), radius: 22, y: 4)
        .shadow(color: .black.opacity(isDark ? 0.5 : 0.12), radius: 14, y: 8)
    }

    // MARK: Caption

    private static let notesIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/Notes.app")

    private var phraseIndex: Int {
        min(Int(t / phraseDuration), DictationHeroAnimation.phrases.count - 1)
    }

    private var local: Double { t - Double(phraseIndex) * phraseDuration }

    private var captionRow: some View {
        let words = DictationHeroAnimation.phrases[phraseIndex].split(separator: " ").map(String.init)
        let fadeOut = reduced ? 0 : Ease.inOut(Ease.progress(local, 3.95, 4.4))
        let textColor = isDark ? Color.white : Color(hex: 0x1D1D1F)
        let typedAll = reduced || local > 0.35 + Double(words.count) * 0.21

        return HStack(spacing: 10) {
            Image(nsImage: Self.notesIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: 24, height: 24)
                .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)

            HStack(spacing: 4) {
                // Only words that have started appear, so the caret trails the
                // last spoken word like the live caption does.
                ForEach(Array(words.enumerated()).filter { reduced || local >= wordStart($0.offset) }, id: \.offset) { index, word in
                    let start = wordStart(index)
                    let p = reduced ? 1 : Ease.out(Ease.progress(local, start, start + 0.34))
                    Text(word)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(textColor)
                        .opacity(p)
                        .blur(radius: CGFloat(1 - p) * 3)
                        .offset(y: CGFloat(1 - p) * 5)
                }

                // Live-caption caret.
                RoundedRectangle(cornerRadius: 1)
                    .fill(
                        LinearGradient(colors: [Codex.glowStops[1], Codex.glowStops[3]], startPoint: .top, endPoint: .bottom)
                    )
                    .frame(width: 2, height: 17)
                    .opacity(reduced ? 0 : caretOpacity(typedAll: typedAll))
            }
            .lineLimit(1)
            .fixedSize()
            .opacity(1 - fadeOut)
            .offset(y: CGFloat(-4 * fadeOut))

            Spacer(minLength: 0)
        }
    }

    private func wordStart(_ index: Int) -> Double {
        0.2 + Double(index) * 0.21
    }

    private func caretOpacity(typedAll: Bool) -> Double {
        guard typedAll else { return 1 }
        // Blink once typing is done.
        return (local * 1.8).truncatingRemainder(dividingBy: 1) < 0.55 ? 1 : 0
    }
}
