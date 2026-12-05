import AppKit
import SwiftUI
import TypesterCore

/// Animated how-to: a cursor picks up the Alir icon, drags it into a
/// miniature System Settings → Accessibility list, the row slides in and its
/// switch flips on. Loops; with Reduce Motion it shows the finished frame, a
/// dashed path, and all three captions.
struct AccessibilityDragDemo: View {
    /// Uniform scale of the 520 × 232 pt stage.
    var scale: CGFloat = 1
    var showsCaptions = true

    static let stageSize = CGSize(width: 520, height: 232)
    private static let period = 7.4
    private static let restingTime = 4.9

    var body: some View {
        LoopingClock(period: Self.period, restingTime: Self.restingTime) { t, reduced in
            VStack(spacing: 14) {
                DragDemoStage(timeline: DragDemoTimeline(t: t), reduced: reduced)
                    .frame(width: Self.stageSize.width, height: Self.stageSize.height)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: Self.stageSize.width * scale, height: Self.stageSize.height * scale, alignment: .topLeading)

                if showsCaptions {
                    DragDemoCaptions(activeIndex: reduced ? nil : DragDemoTimeline(t: t).captionIndex)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("How to allow \(AppBrand.name): drag the \(AppBrand.name) icon into the Accessibility list in System Settings. Its switch turns on by itself.")
    }
}

// MARK: - Timeline

/// All animated values for one moment of the loop.
private struct DragDemoTimeline {
    let t: Double

    // Key positions in stage coordinates.
    static let cursorStart = CGPoint(x: 336, y: 214)
    static let tile = CGPoint(x: 70, y: 102)
    static let dragControl = CGPoint(x: 178, y: -6)
    static let drop = CGPoint(x: 296, y: 146)
    static let rowIcon = CGPoint(x: 271, y: 145)
    static let cursorRest = CGPoint(x: 344, y: 186)

    var reset: Double { Ease.inOut(Ease.progress(t, 6.4, 7.0)) }

    var cursorOpacity: Double {
        Ease.progress(t, 0.0, 0.3) * (1 - Ease.progress(t, 5.8, 6.2))
    }

    var cursorPosition: CGPoint {
        if t < 1.1 {
            return Ease.lerp(Self.cursorStart, Self.tile, Ease.inOut(Ease.progress(t, 0.3, 1.1)))
        } else if t < 1.3 {
            return Self.tile
        } else if t < 2.6 {
            return Ease.bezier(Self.tile, Self.dragControl, Self.drop, Ease.inOut(Ease.progress(t, 1.3, 2.6)))
        }
        return Ease.lerp(Self.drop, Self.cursorRest, Ease.inOut(Ease.progress(t, 2.9, 3.7)))
    }

    var isPressed: Bool { t >= 1.12 && t < 2.62 }

    var tileScale: CGFloat {
        let bump = Ease.progress(t, 1.1, 1.24) - Ease.progress(t, 1.3, 1.5)
        return 1 - 0.07 * CGFloat(bump)
    }

    var dropProgress: Double { Ease.out(Ease.progress(t, 2.6, 2.86)) }

    var ghostOpacity: Double {
        Ease.progress(t, 1.14, 1.32) * (1 - Ease.progress(t, 2.66, 2.86))
    }

    var ghostPosition: CGPoint {
        t < 2.6 ? cursorPosition : Ease.lerp(Self.drop, Self.rowIcon, dropProgress)
    }

    var ghostScale: CGFloat { 1 - 0.55 * CGFloat(dropProgress) }

    var listHighlight: Double {
        Ease.progress(t, 2.1, 2.36) * (1 - Ease.progress(t, 2.62, 2.85))
    }

    var rowReveal: Double { Ease.out(Ease.progress(t, 2.62, 3.05)) * (1 - reset) }
    var rowContent: Double { Ease.spring(Ease.progress(t, 2.7, 3.5)) }
    var rowOpacity: Double { Ease.progress(t, 2.7, 3.0) * (1 - reset) }

    var toggle: Double { Ease.spring(Ease.progress(t, 3.5, 4.3), damping: 6, frequency: 1.3) * (1 - reset) }

    var pulse: Double { Ease.progress(t, 3.62, 4.6) }

    /// 0 drag · 1 drop · 2 switched on.
    var captionIndex: Int {
        if t < 2.6 || t >= 6.6 { return 0 }
        if t < 3.5 { return 1 }
        return 2
    }
}

// MARK: - Stage

private struct DragDemoStage: View {
    let timeline: DragDemoTimeline
    let reduced: Bool

    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack(alignment: .topLeading) {
            wallpaper

            sourceCard
                .offset(x: 18, y: 30)

            MiniSettingsWindow(timeline: timeline)
                .offset(x: 140, y: 16)

            if reduced {
                DashedDragPath()
                    .stroke(Codex.accent.opacity(0.85), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [4, 4]))
                    .frame(width: DragDemoStage.size.width, height: DragDemoStage.size.height)
            }

            ghost
            cursor
        }
        .frame(width: DragDemoStage.size.width, height: DragDemoStage.size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(HairlineBorder(cornerRadius: 14, color: Codex.cardBorder))
    }

    static let size = AccessibilityDragDemo.stageSize

    private var wallpaper: some View {
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [Color(hex: 0x141A36), Color(hex: 0x241A3E), Color(hex: 0x33192E)]
                    : [Color(hex: 0xDCE5FB), Color(hex: 0xE9DFF8), Color(hex: 0xF8E2EA)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Codex.glowStops[1].opacity(isDark ? 0.35 : 0.22), .clear],
                center: UnitPoint(x: 0.15, y: 0.9),
                startRadius: 0,
                endRadius: 220
            )
            RadialGradient(
                colors: [Codex.glowStops[4].opacity(isDark ? 0.22 : 0.2), .clear],
                center: UnitPoint(x: 0.95, y: 0.05),
                startRadius: 0,
                endRadius: 200
            )
        }
        .frame(width: DragDemoStage.size.width, height: DragDemoStage.size.height)
    }

    /// Stand-in for the onboarding window's draggable tile.
    private var sourceCard: some View {
        VStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Codex.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, dash: [3.5, 3]))
                    .frame(width: 62, height: 62)
                Image(nsImage: AlirAppIcon.image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 46, height: 46)
                    .scaleEffect(timeline.tileScale)
            }
            Text(AppBrand.name)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Codex.text)
            Text("Drag me")
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(Codex.textTertiary)
        }
        .frame(width: 104, height: 144)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Codex.surface.opacity(isDark ? 0.92 : 0.9))
                .shadow(color: .black.opacity(isDark ? 0.4 : 0.12), radius: 10, y: 4)
        )
        .overlay(HairlineBorder(cornerRadius: 10, color: Codex.cardBorder, lineWidth: 0.5))
    }

    private var ghost: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(nsImage: AlirAppIcon.image)
                .resizable()
                .interpolation(.high)
                .frame(width: 38, height: 38)
                .shadow(color: .black.opacity(0.25), radius: 5, y: 3)

            // Finder's green "copy" badge.
            ZStack {
                Circle().fill(Color(hex: 0x30B158))
                Image(systemName: "plus")
                    .font(.system(size: 7, weight: .heavy))
                    .foregroundStyle(.white)
            }
            .frame(width: 13, height: 13)
            .overlay(Circle().stroke(.white, lineWidth: 1))
            .offset(x: 3, y: 3)
            .opacity(1 - timeline.dropProgress)
        }
        .scaleEffect(timeline.ghostScale)
        .opacity(timeline.ghostOpacity * 0.92)
        .position(timeline.ghostPosition)
    }

    private var cursor: some View {
        MacCursorArrow()
            .scaleEffect(timeline.isPressed ? 0.9 : 1, anchor: .topLeading)
            .frame(width: 13, height: 19)
            .offset(x: timeline.cursorPosition.x - 1, y: timeline.cursorPosition.y - 1)
            .opacity(reduced ? 0 : timeline.cursorOpacity)
    }
}

/// The static drag path drawn for Reduce Motion.
private struct DashedDragPath: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let start = CGPoint(x: DragDemoTimeline.tile.x + 30, y: DragDemoTimeline.tile.y - 18)
        let end = CGPoint(x: DragDemoTimeline.rowIcon.x - 10, y: DragDemoTimeline.rowIcon.y - 2)
        path.move(to: start)
        path.addQuadCurve(to: end, control: CGPoint(x: 190, y: 4))
        // Arrow head.
        path.move(to: CGPoint(x: end.x - 8, y: end.y - 7))
        path.addLine(to: end)
        path.addLine(to: CGPoint(x: end.x - 9.5, y: end.y + 2.5))
        return path
    }
}

// MARK: - Mini System Settings window

private struct MiniSettingsWindow: View {
    let timeline: DragDemoTimeline

    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    static let size = CGSize(width: 366, height: 200)
    static let sidebarWidth: CGFloat = 108
    static let rowHeight: CGFloat = 24

    private var sidebarColor: Color { isDark ? Color(hex: 0x2B2A30) : Color(hex: 0xE8E7EC) }
    private var contentColor: Color { isDark ? Color(hex: 0x1F1F22) : Color(hex: 0xF5F5F7) }
    private var cardColor: Color { isDark ? Color(hex: 0x2A2A2E) : .white }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: Self.sidebarWidth)
                .background(sidebarColor)
            Rectangle()
                .fill(Codex.hairline)
                .frame(width: 0.5)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(contentColor)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(HairlineBorder(cornerRadius: 10, color: isDark ? .white.opacity(0.14) : .black.opacity(0.12), lineWidth: 0.5))
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(contentColor)
                .shadow(color: .black.opacity(isDark ? 0.55 : 0.2), radius: 18, y: 8)
                .shadow(color: .black.opacity(isDark ? 0.3 : 0.08), radius: 2, y: 1)
        )
    }

    // MARK: Sidebar

    private struct SidebarItem: Identifiable {
        let symbol: String
        let title: String
        let color: Color
        var id: String { title }
    }

    private let sidebarItems: [SidebarItem] = [
        SidebarItem(symbol: "wifi", title: "Wi‑Fi", color: Codex.Tile.blue),
        SidebarItem(symbol: "antenna.radiowaves.left.and.right", title: "Bluetooth", color: Codex.Tile.blue),
        SidebarItem(symbol: "network", title: "Network", color: Codex.Tile.blue),
        SidebarItem(symbol: "bell.badge.fill", title: "Notifications", color: Color(hex: 0xFF3B30)),
        SidebarItem(symbol: "speaker.wave.2.fill", title: "Sound", color: Codex.Tile.pink),
        SidebarItem(symbol: "moon.fill", title: "Focus", color: Codex.Tile.indigo),
        SidebarItem(symbol: "gearshape.fill", title: "General", color: Codex.Tile.gray),
        SidebarItem(symbol: "hand.raised.fill", title: "Privacy & Security", color: Codex.Tile.blue),
        SidebarItem(symbol: "dock.rectangle", title: "Desktop & Dock", color: Color(hex: 0x1C1C1E))
    ]

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            TrafficLights()
                .padding(.leading, 10)
                .padding(.top, 9)

            HStack(spacing: 3) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 6, weight: .semibold))
                Text("Search")
                    .font(.system(size: 7))
            }
            .foregroundStyle(Codex.textTertiary)
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, minHeight: 14, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Codex.sidebarField))
            .padding(.horizontal, 8)
            .padding(.top, 9)
            .padding(.bottom, 5)

            ForEach(sidebarItems) { item in
                let selected = item.title == "Privacy & Security"
                HStack(spacing: 5) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 2.6, style: .continuous)
                            .fill(item.color.gradient)
                        Image(systemName: item.symbol)
                            .font(.system(size: 5.6, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 10.5, height: 10.5)

                    Text(item.title)
                        .font(.system(size: 7.4, weight: selected ? .medium : .regular))
                        .foregroundStyle(selected ? Color.white : Codex.text)
                        .lineLimit(1)
                }
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, minHeight: 15.5, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(selected ? Codex.accent : .clear)
                )
                .padding(.horizontal, 5)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Content

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left")
                Image(systemName: "chevron.right")
                    .opacity(0.45)
                Text("Accessibility")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Codex.text)
                    .padding(.leading, 3)
            }
            .font(.system(size: 7, weight: .semibold))
            .foregroundStyle(Codex.textSecondary)
            .padding(.top, 9)
            .padding(.leading, 10)

            Text("Allow the apps below to control your computer.")
                .font(.system(size: 6.6))
                .foregroundStyle(Codex.textSecondary)
                .padding(.top, 10)
                .padding(.leading, 10)

            list
                .padding(.top, 7)
                .padding(.horizontal, 8)

            HStack(spacing: 0) {
                Image(systemName: "plus")
                    .frame(width: 14, height: 11)
                Rectangle().fill(Codex.hairline).frame(width: 0.5, height: 8)
                Image(systemName: "minus")
                    .frame(width: 14, height: 11)
            }
            .font(.system(size: 6, weight: .semibold))
            .foregroundStyle(Codex.textSecondary)
            .background(RoundedRectangle(cornerRadius: 3).fill(cardColor))
            .overlay(HairlineBorder(cornerRadius: 3, color: Codex.cardBorder, lineWidth: 0.5))
            .padding(.top, 5)
            .padding(.leading, 8)
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            AppRow(icon: Self.scriptEditorIcon, name: "Script Editor", toggle: 0)
            separator
            AppRow(icon: Self.shortcutsIcon, name: "Shortcuts", toggle: 1)
            separator
            AppRow(icon: Self.terminalIcon, name: "Terminal", toggle: 1)

            // The row the drop inserts.
            VStack(spacing: 0) {
                separator
                AppRow(
                    icon: AlirAppIcon.image,
                    name: AppBrand.name,
                    toggle: timeline.toggle,
                    pulse: timeline.pulse,
                    emphasized: true
                )
                .scaleEffect(0.86 + 0.14 * CGFloat(timeline.rowContent), anchor: .leading)
                .opacity(timeline.rowOpacity)
            }
            .frame(height: (Self.rowHeight + 0.5) * CGFloat(timeline.rowReveal), alignment: .top)
            .clipped()
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(cardColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Codex.accent.opacity(0.08 * timeline.listHighlight))
        )
        .overlay(HairlineBorder(cornerRadius: 6, color: Codex.cardBorder, lineWidth: 0.5))
        .overlay(
            HairlineBorder(cornerRadius: 6, color: Codex.accent, lineWidth: 1.6)
                .opacity(timeline.listHighlight)
        )
    }

    private var separator: some View {
        Rectangle()
            .fill(Codex.hairline)
            .frame(height: 0.5)
            .padding(.leading, 28)
    }

    static let terminalIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/Utilities/Terminal.app")
    static let shortcutsIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/Shortcuts.app")
    static let scriptEditorIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/Utilities/Script Editor.app")
}

private struct AppRow: View {
    let icon: NSImage
    let name: String
    let toggle: Double
    var pulse: Double = 0
    var emphasized = false

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 15, height: 15)
            Text(name)
                .font(.system(size: 7.8, weight: emphasized ? .semibold : .regular))
                .foregroundStyle(Codex.text)
            Spacer(minLength: 0)
            MiniSwitch(progress: toggle)
                .background(
                    Capsule()
                        .stroke(Codex.accent, lineWidth: 1.2)
                        .scaleEffect(1 + 0.7 * CGFloat(pulse))
                        .opacity(pulse > 0 && pulse < 1 ? 0.6 * (1 - pulse) : 0)
                )
        }
        .padding(.horizontal, 7)
        .frame(height: MiniSettingsWindow.rowHeight)
    }
}

/// A tiny macOS switch; `progress` may overshoot 1 for a springy knob.
private struct MiniSwitch: View {
    let progress: Double

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let on = Ease.clamp(progress)
        let width: CGFloat = 21
        let height: CGFloat = 12
        let knob: CGFloat = height - 2
        let travel = width - knob - 2
        ZStack(alignment: .leading) {
            Capsule()
                .fill(colorScheme == .dark ? Color(hex: 0x4A4A4F) : Color(hex: 0xE1E1E5))
            Capsule()
                .fill(Codex.accent)
                .opacity(on)
            Circle()
                .fill(.white)
                .shadow(color: .black.opacity(0.22), radius: 0.8, y: 0.5)
                .frame(width: knob, height: knob)
                .offset(x: 1 + travel * CGFloat(min(progress, 1.08)))
        }
        .frame(width: width, height: height)
    }
}

/// Real-looking close / minimise / zoom buttons.
struct TrafficLights: View {
    var diameter: CGFloat = 7.5
    var spacing: CGFloat = 4.5

    var body: some View {
        HStack(spacing: spacing) {
            light(0xFF5F57, edge: 0xE14640)
            light(0xFEBC2E, edge: 0xDFA023)
            light(0x28C840, edge: 0x1AAB29)
        }
    }

    private func light(_ fill: UInt32, edge: UInt32) -> some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [Color(hex: fill), Color(hex: fill).opacity(0.88)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(Circle().stroke(Color(hex: edge), lineWidth: 0.5))
            .frame(width: diameter, height: diameter)
    }
}

/// The macOS arrow pointer, tip at the top-left of its frame.
private struct MacCursorArrow: View {
    var body: some View {
        ZStack {
            CursorShape()
                .fill(.black)
            CursorShape()
                .stroke(.white, style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
        }
        .frame(width: 13, height: 19)
        .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
    }

    private struct CursorShape: Shape {
        func path(in rect: CGRect) -> Path {
            let sx = rect.width / 13
            let sy = rect.height / 19
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy) }
            var path = Path()
            path.move(to: p(1, 1))
            path.addLine(to: p(1, 16))
            path.addLine(to: p(4.6, 12.6))
            path.addLine(to: p(7.1, 18.2))
            path.addLine(to: p(9.5, 17.2))
            path.addLine(to: p(7.1, 11.7))
            path.addLine(to: p(12, 11.7))
            path.closeSubpath()
            return path
        }
    }
}

// MARK: - Captions

private struct DragDemoCaptions: View {
    /// `nil` highlights every step (Reduce Motion).
    let activeIndex: Int?

    private let captions = ["Drag the \(AppBrand.name) icon", "Drop it in the list", "It switches on"]

    var body: some View {
        HStack(spacing: 18) {
            ForEach(Array(captions.enumerated()), id: \.offset) { index, caption in
                let active = activeIndex == nil || activeIndex == index
                HStack(spacing: 6) {
                    Text("\(index + 1)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(active ? Color.white : Codex.textTertiary)
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(active ? Codex.accent : Codex.surfaceInset))
                    Text(caption)
                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? Codex.text : Codex.textTertiary)
                }
                .animation(.easeOut(duration: 0.25), value: active)
            }
        }
        .accessibilityHidden(true)
    }
}
