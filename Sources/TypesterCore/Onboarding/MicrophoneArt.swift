import SwiftUI

/// Microphone step art: a glowing mic with sound rings while macOS asks,
/// turning into a check once access is granted.
struct MicrophoneArt: View {
    let state: PermissionState

    var body: some View {
        LoopingClock(period: 2.4, restingTime: 0.9) { t, reduced in
            ZStack {
                if state == .waiting && !reduced {
                    ForEach(0..<3) { ring in
                        let p = ((t / 2.4) + Double(ring) / 3).truncatingRemainder(dividingBy: 1)
                        Circle()
                            .stroke(Codex.glowStops[ring + 1].opacity(0.55), lineWidth: 1.5)
                            .frame(width: 96, height: 96)
                            .scaleEffect(1 + 0.75 * CGFloat(Ease.out(p)))
                            .opacity(1 - p)
                    }
                }

                Circle()
                    .fill(
                        LinearGradient(
                            colors: state == .denied
                                ? [Codex.amber.opacity(0.9), Codex.amber]
                                : [Codex.glowStops[0], Codex.glowStops[1], Codex.glowStops[3]],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 96, height: 96)
                    .shadow(color: Codex.glowStops[1].opacity(state == .denied ? 0 : 0.45), radius: 18, y: 6)
                    .overlay(
                        Circle()
                            .stroke(LinearGradient(colors: [.white.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    )

                Image(systemName: state == .denied ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 38, weight: .medium))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 2, y: 1)

                if state == .granted {
                    PermissionStatusGlyph(state: .granted, size: 30)
                        .overlay(Circle().stroke(Codex.background, lineWidth: 3))
                        .offset(x: 34, y: 34)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 180, height: 170)
        }
        .animation(OnboardingMotion.snappy, value: state)
        .accessibilityHidden(true)
    }
}
