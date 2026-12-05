import SwiftUI
import TypesterCore

/// The HUD's colorful voice gradient, drawn as a **masked in-capsule background**.
///
/// Recording: colour rises from the capsule's bottom centre — blue, violet,
/// pink, a touch of orange — and fades out toward the sides and top. It climbs
/// higher as you speak louder, so the gradient *is* the level meter.
/// Transcribing: a calmer bloom plus a colorful beam riding the capsule edge.
///
/// The body is a plain near-white (light) or deep ink (dark) so the caption
/// reads cleanly above the glow.
struct VoiceGlowBeamView: View {
    var frame: VoiceGlowFrame
    /// Seconds, for the gentle sway and breathing of the bloom.
    var time: TimeInterval = 0
    var palette: VoiceGlowPalette = .colorful
    /// Border-beam thickness scale when processing.
    var beamStrength: CGFloat = 1.0
    var isDark: Bool = true

    /// Lowest bloom strength while the glow is active, so a silent pause
    /// still reads as "listening".
    static let ambientFloor: CGFloat = 0.62

    /// Body color under the glow. Also used for the capsule shell while the
    /// glow is shown, so no differently coloured edge can peek out at the
    /// anti-aliased clip.
    static func baseColor(isDark: Bool) -> Color {
        isDark ? Color(hex: 0x16141F) : Color(hex: 0xFCFBFF)
    }

    /// The bright beam head: white on dark; the palette's own blue on light,
    /// where white would vanish.
    private var headHex: UInt32 { isDark ? palette.core : palette.mid }

    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    var body: some View {
        Canvas { context, size in
            guard size.width > 4, size.height > 4 else { return }

            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .color(Self.baseColor(isDark: isDark))
            )

            let intensity = CGFloat(min(1, frame.intensity))
            let level = CGFloat(min(1, frame.level))
            let isBeam = frame.beamPhase != nil && !accessibilityReduceMotion
            let phase = CGFloat(frame.beamPhase ?? 0.5)
            let drift = accessibilityReduceMotion ? 0 : time

            drawBottomBloom(
                context: context,
                size: size,
                strength: max(intensity, Self.ambientFloor),
                level: isBeam ? 0.25 : level,
                time: drift
            )

            if isBeam {
                drawEdgeBeam(
                    context: context,
                    size: size,
                    phase: Float(phase),
                    intensity: max(intensity, Self.ambientFloor)
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Bottom bloom

    /// One soft colour lobe of the bloom, placed relative to the capsule's
    /// bottom centre.
    private struct Lobe {
        let hex: UInt32
        /// Horizontal offset from the centre, as a fraction of the width.
        let dx: CGFloat
        /// Horizontal radius, as a fraction of the width (capped for wide capsules).
        let spread: CGFloat
        /// Height relative to the bloom's current rise.
        let height: CGFloat
        let speed: Double
        let offset: Double
    }

    /// Blue on the left through violet and pink to a touch of orange on the
    /// right, all hugging the bottom centre.
    private static let lobes: [Lobe] = [
        Lobe(hex: 0x5B8CFF, dx: -0.17, spread: 0.20, height: 0.78, speed: 0.9, offset: 0.0),
        Lobe(hex: 0x7C5CFF, dx: -0.06, spread: 0.22, height: 0.98, speed: 0.7, offset: 1.9),
        Lobe(hex: 0xC45CFF, dx: 0.03, spread: 0.20, height: 1.0, speed: 0.8, offset: 3.3),
        Lobe(hex: 0xFF6B9D, dx: 0.13, spread: 0.20, height: 0.82, speed: 0.65, offset: 4.6),
        Lobe(hex: 0xFFB86B, dx: 0.23, spread: 0.14, height: 0.58, speed: 1.0, offset: 5.8)
    ]

    /// Hues the edge beam cycles through while transcribing.
    static var beamHexes: [UInt32] { lobes.map(\.hex) }

    /// Colour rises from the bottom centre and fades out toward the sides and
    /// the top; the louder you speak, the higher it climbs. The rest of the
    /// capsule stays its plain body colour.
    private func drawBottomBloom(
        context: GraphicsContext,
        size: CGSize,
        strength: CGFloat,
        level: CGFloat,
        time: TimeInterval
    ) {
        let peak: CGFloat = isDark ? 0.95 : 0.88
        let breath = CGFloat(0.5 + 0.5 * sin(time * 1.7))
        // Fraction of the capsule height the colour reaches.
        let rise = 0.95 + 0.9 * level + 0.08 * breath
        let reachY = size.height * rise
        // Keep the bloom a bottom-centre glow even on a very wide capsule.
        let widthBasis = min(size.width, size.height * 16)
        let alpha = peak * strength

        for lobe in Self.lobes {
            let wobble = CGFloat(sin(time * lobe.speed + lobe.offset))
            let centerX = size.width / 2 + widthBasis * (lobe.dx + 0.025 * wobble)
            let radiusY = max(1, reachY * lobe.height)
            let radiusX = max(1, widthBasis * lobe.spread * (1.0 + 0.35 * level))
            fillEllipticalGlow(
                context: context,
                center: CGPoint(x: centerX, y: size.height + radiusY * 0.12),
                radiusX: radiusX,
                radiusY: radiusY,
                color: Color(hex: lobe.hex),
                alpha: alpha
            )
        }

        // Bright core right at the bottom centre that pulses with the voice.
        let coreHex: UInt32 = isDark ? palette.core : 0xFFFFFF
        fillEllipticalGlow(
            context: context,
            center: CGPoint(x: size.width / 2, y: size.height + 2),
            radiusX: widthBasis * 0.13 * (0.7 + 0.5 * level),
            radiusY: max(1, size.height * (0.32 + 0.35 * level)),
            color: Color(hex: coreHex),
            alpha: (isDark ? 0.55 : 0.7) * strength * (0.35 + 0.65 * level)
        )
    }

    /// A radial glow squashed into an ellipse: full colour at the centre,
    /// fading smoothly to nothing at the rim.
    private func fillEllipticalGlow(
        context: GraphicsContext,
        center: CGPoint,
        radiusX: CGFloat,
        radiusY: CGFloat,
        color: Color,
        alpha: CGFloat
    ) {
        var ctx = context
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: radiusX / radiusY, y: 1)
        let r = radiusY
        ctx.fill(
            Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: color.opacity(Double(alpha)), location: 0),
                    .init(color: color.opacity(Double(alpha * 0.75)), location: 0.45),
                    .init(color: color.opacity(0), location: 1)
                ]),
                center: .zero,
                startRadius: 0,
                endRadius: r
            )
        )
    }

    // MARK: - Border beam on capsule edges (transcribing)

    private func drawEdgeBeam(
        context: GraphicsContext,
        size: CGSize,
        phase: Float,
        intensity: CGFloat
    ) {
        let width = Float(size.width)
        let height = Float(size.height)
        // Ride the true capsule edge (tiny inset so clip does not eat the glow).
        let inset = Float(1.5)
        let sampler = VoiceBorderBeamSampler(width: width, height: height, inset: inset)
        let edgeRect = CGRect(
            x: CGFloat(inset),
            y: CGFloat(inset),
            width: CGFloat(max(1, sampler.innerWidth)),
            height: CGFloat(max(1, sampler.innerHeight))
        )
        let path = Path(roundedRect: edgeRect, cornerRadius: CGFloat(sampler.radius), style: .continuous)

        // The bloom's own five hues; the palette's mint and lime looked foreign
        // on the edge.
        let lobes = Self.beamHexes
        let railAlpha = intensity * 0.55 * CGFloat(max(0.5, beamStrength))

        // Continuous colorful rail along the entire edge.
        context.stroke(
            path,
            with: .linearGradient(
                Gradient(colors: lobes.map {
                    Color(hex: $0).opacity(Double(railAlpha))
                }),
                startPoint: CGPoint(x: edgeRect.minX, y: edgeRect.midY),
                endPoint: CGPoint(x: edgeRect.maxX, y: edgeRect.midY)
            ),
            style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
        )

        // Soft outer bloom hugging the edge (reads as glow on the rim, not inside).
        context.stroke(
            path,
            with: .linearGradient(
                Gradient(colors: lobes.map {
                    Color(hex: $0).opacity(Double(intensity * 0.22))
                }),
                startPoint: CGPoint(x: edgeRect.minX, y: edgeRect.midY),
                endPoint: CGPoint(x: edgeRect.maxX, y: edgeRect.midY)
            ),
            style: StrokeStyle(lineWidth: 8, lineCap: .round)
        )

        // Traveling head + trail along the edge path.
        let trailCount = 18
        let span: Float = 0.16
        let samples = sampler.trail(phase: phase, count: trailCount, span: span)
        let bloom = max(5, size.height * 0.2) * CGFloat(max(0.5, beamStrength))

        for sample in samples {
            let u = CGFloat(sample.u)
            let colorHex = lobes[min(lobes.count - 1, Int(u * CGFloat(lobes.count - 1) + 0.5))]
            let opacity = intensity * Double(0.3 + 0.65 * pow(Double(u), 1.15)) * Double(beamStrength)
            let radius = bloom * (0.4 + 0.6 * u)
            let color = Color(hex: colorHex).opacity(min(0.95, opacity))
            let center = CGPoint(x: CGFloat(sample.x), y: CGFloat(sample.y))
            context.fill(
                Path(ellipseIn: CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )),
                with: .radialGradient(
                    Gradient(colors: [color, color.opacity(0)]),
                    center: center,
                    startRadius: 0,
                    endRadius: max(1, radius)
                )
            )
        }

        if let head = samples.last {
            let headColor = Color(hex: headHex).opacity(Double(min(1, intensity * beamStrength)))
            let r = bloom * 0.4
            let center = CGPoint(x: CGFloat(head.x), y: CGFloat(head.y))
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                with: .radialGradient(
                    Gradient(colors: [headColor, headColor.opacity(0)]),
                    center: center,
                    startRadius: 0,
                    endRadius: max(1, r)
                )
            )
        }
    }
}

// MARK: - In-capsule background helper

extension VoiceGlowBeamView {
    /// Glow that fills the parent capsule and is clipped by it (no outer bleed).
    static func capsuleBackground(
        frame: VoiceGlowFrame,
        time: TimeInterval,
        palette: VoiceGlowPalette = .colorful,
        isDark: Bool = true,
        reduceMotion: Bool
    ) -> some View {
        var adjusted = frame
        if reduceMotion, frame.beamPhase != nil {
            // Steady colour, no travelling beam.
            adjusted.beamPhase = nil
            adjusted.level = max(adjusted.level, VoiceGlowConfig.default.processingLevel)
            adjusted.intensity = max(adjusted.intensity, 0.45)
        }
        return VoiceGlowBeamView(
            frame: adjusted,
            time: time,
            palette: palette,
            isDark: isDark
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
