import SwiftUI

/// Rounded-square icon tile.
///
/// `.filled` is the saturated System Settings tile used in the sidebar (white
/// glyph on a color with a soft top sheen); `.neutral` is the quiet grey tile
/// that leads rows inside cards.
struct IconTile: View {
    enum Style {
        case filled(Color)
        case neutral
    }

    let systemImage: String
    var style: Style = .neutral
    var size: CGFloat = 26

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        ZStack {
            switch style {
            case .filled(let color):
                shape.fill(color)
                // Soft sheen: lighter at the top, like macOS app tiles.
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.white.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.54, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .shadow(color: Color.black.opacity(0.12), radius: 0.5, y: 0.5)
            case .neutral:
                shape.fill(Codex.tileNeutral)
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.5, weight: .medium))
                    .foregroundStyle(Codex.tileNeutralGlyph)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
