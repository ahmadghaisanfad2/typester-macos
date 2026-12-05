import SwiftUI

/// Row of thumbnail choices (System / Light / Dark, …): the selected one is
/// ringed in the accent color with its label emphasized beneath.
struct ThumbnailPicker<Option: Hashable, Thumbnail: View>: View {
    let options: [(label: String, value: Option)]
    @Binding var selection: Option
    var thumbnailSize = CGSize(width: 96, height: 62)
    @ViewBuilder let thumbnail: (Option) -> Thumbnail

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            ForEach(options, id: \.value) { option in
                ThumbnailChoice(
                    label: option.label,
                    isSelected: option.value == selection,
                    size: thumbnailSize,
                    action: { selection = option.value },
                    thumbnail: { thumbnail(option.value) }
                )
            }
        }
    }
}

private struct ThumbnailChoice<Thumbnail: View>: View {
    let label: String
    let isSelected: Bool
    let size: CGSize
    let action: () -> Void
    @ViewBuilder let thumbnail: () -> Thumbnail

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let radius: CGFloat = 9

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                thumbnail()
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(HairlineBorder(cornerRadius: radius, color: Codex.cardBorder))
                    .padding(3)
                    .overlay(
                        HairlineBorder(
                            cornerRadius: radius + 3,
                            color: isSelected ? Codex.accent : (hovering ? Codex.hairline : Color.clear),
                            lineWidth: isSelected ? 2.5 : 1.5
                        )
                    )

                Text(label)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Codex.text : Codex.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .focuslessButton()
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : Codex.Motion.quick, value: isSelected)
        .animation(reduceMotion ? nil : Codex.Motion.quick, value: hovering)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Appearance thumbnails

/// Miniature window illustration for the theme picker. Colors are fixed (not
/// appearance-adaptive) so each thumbnail always shows its own theme.
struct AppearanceThumbnail: View {
    let appearance: AppAppearanceThumbnailStyle

    var body: some View {
        switch appearance {
        case .light:
            MiniWindowScene(dark: false)
        case .dark:
            MiniWindowScene(dark: true)
        case .split:
            ZStack {
                MiniWindowScene(dark: false)
                MiniWindowScene(dark: true)
                    .mask(
                        GeometryReader { proxy in
                            Rectangle()
                                .frame(width: proxy.size.width / 2)
                                .offset(x: proxy.size.width / 2)
                        }
                    )
            }
        }
    }
}

enum AppAppearanceThumbnailStyle {
    case light, dark, split
}

private struct MiniWindowScene: View {
    let dark: Bool

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack(alignment: .topLeading) {
                // Desktop wallpaper.
                LinearGradient(
                    colors: dark
                        ? [Color(hex: 0x23264A), Color(hex: 0x3B2350)]
                        : [Color(hex: 0x9CC4F5), Color(hex: 0xD9C6F2)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Window.
                HStack(spacing: 0) {
                    // Sidebar with traffic lights and rows.
                    VStack(alignment: .leading, spacing: h * 0.06) {
                        HStack(spacing: 2) {
                            Circle().fill(Color(hex: 0xFF5F57))
                            Circle().fill(Color(hex: 0xFEBC2E))
                            Circle().fill(Color(hex: 0x28C840))
                        }
                        .frame(width: w * 0.13, height: h * 0.06)
                        .padding(.bottom, h * 0.02)

                        ForEach(0..<3, id: \.self) { index in
                            HStack(spacing: 2.5) {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(index == 0 ? Color(hex: 0x0A84FF) : Color(hex: dark ? 0x5A5A60 : 0xB8B8BE))
                                    .frame(width: h * 0.07, height: h * 0.07)
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(Color(hex: dark ? 0x58585E : 0xC4C4CA))
                                    .frame(width: w * 0.12, height: h * 0.035)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, w * 0.04)
                    .padding(.top, h * 0.07)
                    .frame(width: w * 0.3, alignment: .leading)
                    .frame(maxHeight: .infinity)
                    .background(Color(hex: dark ? 0x2E2E31 : 0xE9E9EC))

                    // Content with two cards.
                    VStack(alignment: .leading, spacing: h * 0.06) {
                        ForEach(0..<2, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(Color(hex: dark ? 0x3A3A3E : 0xFFFFFF))
                                .frame(height: h * 0.24)
                                .overlay(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(Color(hex: dark ? 0x606066 : 0xD2D2D7))
                                        .frame(width: w * 0.22, height: h * 0.035)
                                        .padding(.leading, w * 0.03)
                                }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(w * 0.04)
                    .padding(.top, h * 0.06)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(hex: dark ? 0x232325 : 0xF6F6F7))
                }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .shadow(color: Color.black.opacity(0.25), radius: 2, y: 1)
                .frame(width: w * 0.86, height: h * 0.78)
                .offset(x: w * 0.14, y: h * 0.22)
            }
        }
    }
}
