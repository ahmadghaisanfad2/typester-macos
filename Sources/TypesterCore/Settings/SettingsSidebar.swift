import SwiftUI

/// Left column: search field under the traffic lights, then grouped pane rows
/// with colored icon tiles. While searching, it lists matching panes with
/// their matching settings beneath; clicking one jumps straight to it.
struct SettingsSidebar: View {
    @ObservedObject var navigator: SettingsNavigator
    @Binding var searchText: String
    /// Panes that want attention (e.g. a missing permission) get a dot.
    var attention: Set<SettingsPane> = []

    @FocusState private var searchFocused: Bool
    @Namespace private var selectionNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var results: [SettingsSearchResult] {
        SettingsSearchIndex.results(for: searchText)
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarSearchField(text: $searchText, focused: $searchFocused, onSubmit: openFirstResult)
                .padding(.horizontal, 12)
                // Clears the traffic lights, which sit in the 52pt title bar.
                .padding(.top, Codex.Metrics.topBarHeight)
                .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if isSearching {
                        searchResults
                    } else {
                        paneList
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        }
        .frame(width: Codex.Metrics.sidebarWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Codex.sidebar)
        .background(
            // ⌘F focuses search, like every other Mac settings window.
            Button("Search Settings") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
    }

    // MARK: Pane list

    @ViewBuilder
    private var paneList: some View {
        ForEach(SettingsPaneGroup.allCases, id: \.self) { group in
            if let title = group.title {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Codex.textTertiary)
                    .padding(.horizontal, 10)
                    .padding(.top, 14)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(group.panes) { pane in
                SidebarPaneRow(
                    pane: pane,
                    isSelected: navigator.current == pane,
                    needsAttention: attention.contains(pane),
                    namespace: selectionNamespace
                ) {
                    select(pane)
                }
            }
        }
    }

    // MARK: Search results

    @ViewBuilder
    private var searchResults: some View {
        if results.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Codex.textTertiary)
                Text("No Results")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Codex.textSecondary)
                Text("Try another word, like “shortcut” or “key”.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Codex.textTertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        } else {
            ForEach(results) { result in
                SidebarPaneRow(
                    pane: result.pane,
                    isSelected: navigator.current == result.pane && result.entries.isEmpty,
                    needsAttention: attention.contains(result.pane),
                    namespace: selectionNamespace
                ) {
                    select(result.pane)
                }
                ForEach(result.entries.prefix(5)) { entry in
                    SidebarResultRow(title: entry.title) {
                        navigator.select(entry.pane, anchor: entry.anchor)
                    }
                }
            }
        }
    }

    private func select(_ pane: SettingsPane) {
        if reduceMotion {
            navigator.select(pane)
        } else {
            withAnimation(Codex.Motion.quick) { navigator.select(pane) }
        }
    }

    private func openFirstResult() {
        guard let first = results.first else { return }
        if let entry = first.entries.first, !first.paneMatched {
            navigator.select(entry.pane, anchor: entry.anchor)
        } else {
            select(first.pane)
        }
    }
}

// MARK: - Rows

private struct SidebarPaneRow: View {
    let pane: SettingsPane
    let isSelected: Bool
    let needsAttention: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                IconTile(systemImage: pane.systemImage, style: .filled(pane.tileColor), size: 24)
                Text(pane.title)
                    .font(.system(size: 13.5))
                    .foregroundStyle(Codex.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if needsAttention {
                    Circle()
                        .fill(Codex.amber)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background {
                if isSelected {
                    // The selected pane floats as a small raised bubble.
                    BubbleSurface(cornerRadius: 10, fill: Codex.surface, elevation: 5)
                        .matchedGeometryEffect(id: "selection", in: namespace)
                } else if hovering {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Codex.hover)
                }
            }
            .contentShape(Rectangle())
        }
        .bubblePressButton(scale: 0.97)
        .onHover { hovering = $0 }
        .accessibilityLabel(needsAttention ? "\(pane.title), needs attention" : pane.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct SidebarResultRow: View {
    let title: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Codex.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 42)
            .padding(.trailing, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering ? Codex.hover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .focuslessButton()
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityHint("Jumps to this setting")
    }
}

// MARK: - Search field

private struct SidebarSearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Codex.textTertiary)
                .accessibilityHidden(true)

            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(focused)
                .onSubmit(onSubmit)
                .onExitCommand { text = "" }
                .accessibilityLabel("Search settings")

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Codex.textTertiary)
                }
                .focuslessButton()
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Codex.sidebarField)
        )
        .overlay(
            HairlineBorder(cornerRadius: 8, color: focused.wrappedValue ? Codex.accent.opacity(0.7) : Color.clear, lineWidth: 1.5)
        )
        .animation(Codex.Motion.quick, value: focused.wrappedValue)
    }
}
