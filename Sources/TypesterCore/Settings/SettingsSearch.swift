import Foundation
import TypesterCore

/// A searchable setting: what the user sees (title) plus extra words they
/// might type, and where it lives.
struct SettingsSearchEntry: Identifiable, Hashable {
    let pane: SettingsPane
    let title: String
    let anchor: SettingsAnchor
    var keywords: [String] = []

    var id: String { "\(pane.rawValue).\(anchor.rawValue).\(title)" }

    func matches(_ query: String) -> Bool {
        title.localizedStandardContains(query)
            || keywords.contains { $0.localizedStandardContains(query) }
    }
}

/// Search results for one pane, as shown in the sidebar.
struct SettingsSearchResult: Identifiable {
    let pane: SettingsPane
    /// The pane's own title matched.
    let paneMatched: Bool
    let entries: [SettingsSearchEntry]

    var id: SettingsPane { pane }
}

enum SettingsSearchIndex {
    /// Every setting title in every pane. Keep in step with the pane views.
    static let entries: [SettingsSearchEntry] = {
        var list: [SettingsSearchEntry] = [
            // General
            .init(pane: .general, title: "Check for Updates", anchor: .about, keywords: ["update", "version", "release", "upgrade", "about"]),
            .init(pane: .general, title: "Release Notes", anchor: .about, keywords: ["changelog", "github"]),
            .init(pane: .general, title: "Open at login", anchor: .startup, keywords: ["launch", "startup", "login item", "boot"]),
            .init(pane: .general, title: "Show in Dock", anchor: .startup, keywords: ["dock", "menu bar", "icon"]),
            .init(pane: .general, title: "Dictation sounds", anchor: .sounds, keywords: ["sound", "tone", "beep", "audio feedback"]),
            .init(pane: .general, title: "Sound volume", anchor: .sounds, keywords: ["volume", "loudness"]),

            // Appearance
            .init(pane: .appearance, title: "Theme", anchor: .theme, keywords: ["dark mode", "light mode", "system", "appearance", "color scheme"]),
            .init(pane: .appearance, title: "Show floating pill", anchor: .floatingPill, keywords: ["pill", "overlay", "hud", "button", "always on top"]),
            .init(pane: .appearance, title: "Pill position", anchor: .floatingPill, keywords: ["edge", "top", "bottom", "left", "right", "dock"]),
            .init(pane: .appearance, title: "Live preview", anchor: .liveCaptions, keywords: ["stream", "interim", "caption", "subtitle", "real-time text"]),

            // Keyboard Shortcuts
            .init(pane: .shortcuts, title: "Activation mode", anchor: .trigger, keywords: ["hold key", "hotkey", "push to talk", "press to speak", "trigger"]),
            .init(pane: .shortcuts, title: "Push key", anchor: .trigger, keywords: ["fn", "hold", "push to talk", "modifier"]),
            .init(pane: .shortcuts, title: "Dictation shortcut", anchor: .trigger, keywords: ["hotkey", "keyboard", "triple command", "toggle"]),
            .init(pane: .shortcuts, title: "Cancel dictation", anchor: .actions, keywords: ["escape", "esc", "abort", "stop"]),
            .init(pane: .shortcuts, title: "Reset all shortcuts", anchor: .actions, keywords: ["default", "restore"]),

            // Provider
            .init(pane: .provider, title: "Speech-to-text provider", anchor: .provider, keywords: ["stt", "engine", "service", "transcription"]),
            .init(pane: .provider, title: "Model", anchor: .provider, keywords: ["mode", "real-time", "async", "batch", "model name"]),
            .init(pane: .provider, title: "API key", anchor: .apiKey, keywords: ["key", "token", "secret", "keychain", "credentials"]),
            .init(pane: .provider, title: "Get an API key", anchor: .apiKey, keywords: ["sign up", "account", "console", "create key"]),
            .init(pane: .provider, title: "Pricing", anchor: .apiKey, keywords: ["cost", "price", "pay as you go", "billing"]),
            .init(pane: .provider, title: "Recommended provider", anchor: .provider, keywords: ["soniox", "best", "indonesian"]),
            .init(pane: .provider, title: "Local model", anchor: .localModel, keywords: ["offline", "on-device", "whisper", "private", "no api key"]),

            // Models
            .init(pane: .models, title: "This Mac", anchor: .thisMac, keywords: ["memory", "ram", "disk", "chip", "apple silicon", "intel", "hardware"]),
            .init(pane: .models, title: "Download a model", anchor: .localModels, keywords: ["whisper", "offline", "on-device", "local", "download", "install", "delete", "turbo"]),
            .init(pane: .models, title: "Add existing model", anchor: .existingModels, keywords: ["whisper.cpp", "ggml", "bin", "existing", "import", "file", "reuse", "own model"]),
            .init(pane: .models, title: "Cleanup models", anchor: .cleanupModels, keywords: ["cleanup", "clean up", "qwen", "llm", "ai", "grammar", "punctuation", "filler"]),
            .init(pane: .models, title: "Nemotron & Parakeet", anchor: .unavailableModels, keywords: ["nvidia", "nemotron", "parakeet"]),

            // Dictation
            .init(pane: .dictation, title: "Paste on pause", anchor: .transcription, keywords: ["endpoint", "utterance", "auto paste"]),
            .init(pane: .dictation, title: "Copy transcript to clipboard", anchor: .transcription, keywords: ["clipboard", "copy", "pasteboard"]),
            .init(pane: .dictation, title: "Remove filler words", anchor: .transcription, keywords: ["um", "uh", "filler", "hesitation"]),
            .init(pane: .dictation, title: "Add a space after transcription", anchor: .transcription, keywords: ["space", "trailing space", "spacing", "join"]),
            .init(pane: .dictation, title: "Punctuation", anchor: .transcription, keywords: ["style", "transcript style", "casual", "minimal"]),
            .init(pane: .dictation, title: "Clean up dictation", anchor: .cleanup, keywords: ["cleanup", "clean up", "llm", "ai", "grammar", "fix", "filler", "qwen", "on-device"]),
            .init(pane: .dictation, title: "Cloud cleanup", anchor: .cleanup, keywords: ["cloud", "api", "openai", "openrouter", "xai", "grok", "gpt", "gemini"]),
            .init(pane: .dictation, title: "Focus on my voice", anchor: .voiceFocus, keywords: ["speaker", "noise", "voice isolation", "diarization"]),
            .init(pane: .dictation, title: "macOS mic mode", anchor: .voiceFocus, keywords: ["microphone mode", "voice isolation", "wide spectrum"]),

            // Dictionary
            .init(pane: .dictionary, title: "Learn from corrections", anchor: .learning, keywords: ["automatic learning", "learning", "auto correct"]),
            .init(pane: .dictionary, title: "Show learned toast", anchor: .learning, keywords: ["toast", "notification", "hud"]),
            .init(pane: .dictionary, title: "Domain", anchor: .context, keywords: ["context", "subject"]),
            .init(pane: .dictionary, title: "Topic", anchor: .context, keywords: ["context", "subject"]),
            .init(pane: .dictionary, title: "Dictionary terms", anchor: .terms, keywords: ["words", "vocabulary", "names", "jargon", "add term"]),
            .init(pane: .dictionary, title: "Corrections", anchor: .corrections, keywords: ["replace", "fix", "taught", "wrong word"]),

            // Permissions
            .init(pane: .permissions, title: "Microphone", anchor: .permissions, keywords: ["mic", "audio", "privacy", "access"]),
            .init(pane: .permissions, title: "Accessibility", anchor: .permissions, keywords: ["paste", "privacy", "security", "trust", "access"]),

            // Support
            .init(pane: .support, title: "Donate", anchor: .supportAbout, keywords: ["support", "tip", "sponsor", "donasi", "dukung"]),
            .init(pane: .support, title: "QRIS", anchor: .donateQRIS, keywords: ["gopay", "ovo", "dana", "shopeepay", "bank", "indonesia", "scan"]),
            .init(pane: .support, title: "GitHub Sponsors", anchor: .donateLinks, keywords: ["ko-fi", "kofi", "saweria", "trakteer", "international"])
        ]

        list += HotkeyAction.allCases.map {
            SettingsSearchEntry(pane: .shortcuts, title: $0.title, anchor: .actions, keywords: [$0.subtitle, "shortcut", "hotkey"])
        }
        list += STTProviderType.allCases.map {
            SettingsSearchEntry(pane: .provider, title: $0.displayName, anchor: .provider, keywords: ["provider"])
        }
        return list
    }()

    /// Panes (in sidebar order) that match `query`, each with its matching
    /// settings. A blank query returns nothing; callers show the full sidebar.
    static func results(for rawQuery: String) -> [SettingsSearchResult] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        return SettingsPane.allCases.compactMap { pane in
            let paneMatched = pane.title.localizedStandardContains(query)
            var seen = Set<String>()
            let entries = entries
                .filter { $0.pane == pane && $0.matches(query) }
                .filter { seen.insert($0.title).inserted }
            guard paneMatched || !entries.isEmpty else { return nil }
            return SettingsSearchResult(pane: pane, paneMatched: paneMatched, entries: entries)
        }
    }
}
