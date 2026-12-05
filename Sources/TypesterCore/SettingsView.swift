import SwiftUI
import AppKit
import TypesterCore

/// The Settings window: a System Settings–style sidebar on the left (search
/// plus grouped panes) and the selected pane's cards on the right, under a
/// top bar with back/forward history and the centered pane title.
///
/// Building blocks live in `Settings/Components`, panes in `Settings/Panes`.
struct SettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @StateObject private var navigator = SettingsNavigator(initial: SettingsView.initialPane)
    @StateObject private var permissions = SettingsPermissionsModel()
    @StateObject private var updates = SettingsUpdateController()
    @StateObject private var keyDrafts = APIKeyDrafts()
    @StateObject private var hotkeyStatus = HotkeyRegistrationStatus()
    @ObservedObject private var openRouterModels = OpenRouterModelsStore.shared
    @State private var searchText = ""
    @State private var contentScrolled = false

    /// `TYPESTER_PANE=<pane>` opens a specific pane (screenshots, QA).
    private static var initialPane: SettingsPane {
        if let requested = SettingsPaneRequest.take() { return requested }
        return ProcessInfo.processInfo.environment["TYPESTER_PANE"]
            .flatMap(SettingsPane.init(environmentValue:)) ?? .general
    }

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(
                navigator: navigator,
                searchText: $searchText,
                attention: permissions.allGranted ? [] : [.permissions]
            )

            Rectangle()
                .fill(Codex.hairline)
                .frame(width: 1)

            paneScroller
                .background(Codex.background)
        }
        .ignoresSafeArea()
        .frame(minWidth: 760, minHeight: 560)
        .tint(Codex.accent)
        .focusRingSuppressed()
        .environmentObject(navigator)
        .environment(\.settingsHighlightedAnchor, navigator.highlightedAnchor)
        .onAppear {
            // The key fields deliberately start empty: showing a stored secret
            // would read it out of the Keychain on every visit, and that read is
            // what raises the login-password prompt.
            permissions.refresh()
            // Offscreen snapshots must not touch the login item.
            if ProcessInfo.processInfo.environment["TYPESTER_SNAPSHOT"] == nil {
                settings.syncLaunchAtLoginStatus()
            }
            if settings.sttProvider == .openrouter {
                openRouterModels.ensureLoaded()
            }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            permissions.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .updateCheckRequested)) { _ in
            navigator.select(.general, anchor: .about)
            updates.checkForUpdates()
        }
        .onReceive(NotificationCenter.default.publisher(for: .updateInstallRequested)) { _ in
            updates.handleInstallRequest()
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsPaneRequested)) { _ in
            if let pane = SettingsPaneRequest.take() {
                navigator.select(pane)
            }
        }
    }

    // MARK: Content

    private var paneScroller: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    pane(navigator.current)
                }
                .frame(maxWidth: Codex.Metrics.contentMaxWidth, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 6)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
                .background(alignment: .top) { ScrollOffsetReader() }
            }
            .coordinateSpace(name: ScrollOffsetReader.space)
            .onPreferenceChange(ScrollOffsetReader.Key.self) { offset in
                let scrolled = offset < -1
                if scrolled != contentScrolled { contentScrolled = scrolled }
            }
            // The bar sits above the scroll view (and stays clickable) while
            // content scrolls beneath it.
            .safeAreaInset(edge: .top, spacing: 0) {
                SettingsTopBar(navigator: navigator, showsDivider: contentScrolled)
            }
            // A fresh scroll view per pane starts at the top.
            .id(navigator.current)
            .onChangeCompat(of: navigator.scrollRequest) { request in
                guard let request else { return }
                // Let the newly selected pane lay out before scrolling.
                DispatchQueue.main.async {
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(request.anchor, anchor: .top)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func pane(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general:
            GeneralPane(updates: updates)
        case .appearance:
            AppearancePane()
        case .shortcuts:
            KeyboardShortcutsPane(status: hotkeyStatus)
        case .provider:
            ProviderPane(drafts: keyDrafts)
        case .models:
            ModelsPane()
        case .dictation:
            DictationPane()
        case .dictionary:
            DictionaryPane()
        case .permissions:
            PermissionsPane(permissions: permissions)
        case .support:
            SupportPane()
        }
    }
}

// MARK: - Top bar

/// 52pt bar over the content column, level with the traffic lights: a
/// back/forward capsule on the left and the pane title centered.
struct SettingsTopBar: View {
    @ObservedObject var navigator: SettingsNavigator
    /// Hairline under the bar once content scrolls beneath it.
    var showsDivider: Bool = false

    var body: some View {
        ZStack {
            Text(navigator.current.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Codex.text)
                .accessibilityAddTraits(.isHeader)

            HStack {
                HistoryButtons(navigator: navigator)
                Spacer()
            }
            .padding(.horizontal, 16)
        }
        .frame(height: Codex.Metrics.topBarHeight)
        .frame(maxWidth: .infinity)
        .background(Codex.background)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Codex.hairline)
                .frame(height: 1)
                .opacity(showsDivider ? 1 : 0)
        }
        .animation(Codex.Motion.quick, value: showsDivider)
    }
}

/// Reports how far the pane content has scrolled (0 at rest, negative when
/// scrolled down), for the top bar's divider.
private struct ScrollOffsetReader: View {
    static let space = "settings.scroll"

    struct Key: PreferenceKey {
        static var defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = nextValue()
        }
    }

    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: Key.self,
                value: proxy.frame(in: .named(Self.space)).minY
            )
        }
        .frame(height: 0)
    }
}

private struct HistoryButtons: View {
    @ObservedObject var navigator: SettingsNavigator

    var body: some View {
        HStack(spacing: 0) {
            HistoryButton(
                systemImage: "chevron.left",
                label: "Back",
                enabled: navigator.canGoBack,
                shortcut: "["
            ) { navigator.goBack() }

            Rectangle()
                .fill(Codex.hairline)
                .frame(width: 1, height: 14)

            HistoryButton(
                systemImage: "chevron.right",
                label: "Forward",
                enabled: navigator.canGoForward,
                shortcut: "]"
            ) { navigator.goForward() }
        }
        .background(Capsule(style: .continuous).fill(Codex.surfaceInset))
        .overlay(CapsuleBorder(color: Codex.cardBorder))
    }
}

private struct HistoryButton: View {
    let systemImage: String
    let label: String
    let enabled: Bool
    let shortcut: KeyEquivalent
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(enabled ? Codex.textSecondary : Codex.textTertiary.opacity(0.6))
                .frame(width: 30, height: 24)
                .background(
                    Capsule(style: .continuous)
                        .fill(hovering && enabled ? Codex.hover : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .focuslessButton()
        .disabled(!enabled)
        .keyboardShortcut(shortcut, modifiers: .command)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
