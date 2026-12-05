import SwiftUI
import TypesterCore

/// Static preview of the floating pill on a light and a dark "desktop", with
/// the pill resting against the chosen edge. The colorful gradient glow is
/// the pill's identity; nothing here animates.
struct FloatingPillPreview: View {
    var edge: PillEdge = .bottom
    var visible: Bool = true

    var body: some View {
        HStack(spacing: 10) {
            PreviewStage(dark: false, edge: edge, visible: visible)
            PreviewStage(dark: true, edge: edge, visible: visible)
        }
        .frame(height: 118)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(visible
            ? "Preview of the floating pill at the \(edge.displayName.lowercased()) edge, in light and dark appearance"
            : "Floating pill is hidden")
    }
}

private struct PreviewStage: View {
    let dark: Bool
    let edge: PillEdge
    let visible: Bool

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(
                    colors: dark
                        ? [Color(hex: 0x17181F), Color(hex: 0x262033)]
                        : [Color(hex: 0xEEF1F7), Color(hex: 0xE6E1F2)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Text((dark ? "Dark" : "Light") + (visible ? "" : " · Hidden"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(dark ? Color.white.opacity(0.45) : Color.black.opacity(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(8)

                StaticGlowPill(dark: dark, vertical: edge == .left || edge == .right)
                    .opacity(visible ? 1 : 0.4)
                    .position(pillCenter(in: size))
            }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(HairlineBorder(cornerRadius: 9, color: Codex.cardBorder))
        }
    }

    private func pillCenter(in size: CGSize) -> CGPoint {
        let inset: CGFloat = 20
        switch edge {
        case .bottom: return CGPoint(x: size.width / 2, y: size.height - inset)
        case .top: return CGPoint(x: size.width / 2, y: inset)
        case .left: return CGPoint(x: inset, y: size.height / 2)
        case .right: return CGPoint(x: size.width - inset, y: size.height / 2)
        }
    }
}

/// The collapsed pill: a glassy capsule with a soft blue → violet → pink →
/// amber glow along its lower edge.
struct StaticGlowPill: View {
    var dark: Bool
    var vertical: Bool = false

    var body: some View {
        let length: CGFloat = 92
        let thickness: CGFloat = 26
        let gradient = LinearGradient(
            colors: Codex.glowStops,
            startPoint: vertical ? .top : .leading,
            endPoint: vertical ? .bottom : .trailing
        )

        ZStack {
            // Outer bloom.
            Capsule(style: .continuous)
                .fill(gradient)
                .opacity(dark ? 0.55 : 0.4)
                .blur(radius: 9)
                .offset(x: vertical ? 2 : 0, y: vertical ? 0 : 3)

            // Body.
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: dark
                            ? [Color(hex: 0x2A2B31), Color(hex: 0x0E0F13)]
                            : [Color.white, Color(hex: 0xF1F1F5)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            // Colored band rising from the lower edge.
            Capsule(style: .continuous)
                .fill(gradient)
                .opacity(dark ? 0.85 : 0.7)
                .mask(
                    LinearGradient(
                        colors: [Color.clear, Color.black],
                        startPoint: vertical ? .leading : .top,
                        endPoint: vertical ? .trailing : .bottom
                    )
                )

            // Rim.
            Capsule(style: .continuous)
                .stroke(gradient, lineWidth: 1.2)
                .opacity(dark ? 0.9 : 0.8)
        }
        .frame(width: vertical ? thickness : length, height: vertical ? length * 0.7 : thickness)
        .shadow(color: Color.black.opacity(dark ? 0.4 : 0.12), radius: 4, y: 2)
    }
}
