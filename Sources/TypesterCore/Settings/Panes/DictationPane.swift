import SwiftUI
import AVFoundation
import TypesterCore

struct DictationPane: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var cleanupModels = LocalModelStore.cleanup
    @EnvironmentObject private var navigator: SettingsNavigator

    var body: some View {
        SettingsGroup("Trigger") {
            SettingsNavigationRow(
                title: "Dictation shortcut",
                subtitle: settings.activationMode == .pressToSpeak
                    ? "Hold the key and speak; release to paste."
                    : "Press to start recording; press again to stop.",
                systemImage: "command",
                value: triggerSummary,
                showsDivider: false
            ) {
                navigator.select(.shortcuts, anchor: .trigger)
            }
        }

        SettingsGroup(
            "Transcription",
            footer: settings.sttProvider.isBatchTranscription
                ? "Paste on pause is unavailable for batch providers (no live endpoints while recording)."
                : "Paste on pause off (recommended): keep streaming while you speak and paste only when you stop. On: paste each time a short pause is detected.",
            anchor: .transcription
        ) {
            SettingsToggleRow(
                title: "Paste on pause",
                subtitle: "Paste each utterance as soon as you pause.",
                systemImage: "pause.circle",
                isOn: $settings.pasteOnPause,
                disabled: settings.sttProvider.isBatchTranscription
            )
            SettingsToggleRow(
                title: "Copy transcript to clipboard",
                subtitle: "Keep each transcript on your clipboard so you can press ⌘V to paste it again — handy when no text field was focused.",
                systemImage: "doc.on.clipboard",
                isOn: $settings.copyTranscriptToClipboard
            )
            SettingsToggleRow(
                title: "Remove filler words",
                subtitle: "Strip hesitation sounds like “uh”, “um”, “you know” before pasting.",
                systemImage: "scissors",
                isOn: $settings.removeFillerWords
            )
            SettingsToggleRow(
                title: "Add a space after transcription",
                subtitle: "End each paste with a space so the next dictation starts as a new word. Off: nothing is added after the text.",
                systemImage: "space",
                isOn: $settings.addSpaceAfterTranscription
            )
            SettingsRow(
                "Punctuation",
                subtitle: "How much punctuation to keep. \(settings.transcriptStyle.helpText)",
                systemImage: "textformat",
                showsDivider: false
            ) {
                Picker("Punctuation", selection: $settings.transcriptStyle) {
                    ForEach(TranscriptStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
        }

        SettingsGroup(
            "Cleanup",
            footer: "Runs on this Mac after transcription and before the text is typed. If the model is slow or unsure, the transcript is typed as is.",
            anchor: .cleanup
        ) {
            CleanupToggleRow(
                title: "Clean up with on-device AI",
                subtitle: "Fix punctuation, drop filler words and correct obvious slips, in the language you spoke. Never translates."
            )
            SettingsNavigationRow(
                title: "Cleanup model",
                subtitle: cleanupModels.activeModel == nil ? "Download one to use cleanup." : nil,
                systemImage: "text.badge.checkmark",
                value: cleanupModels.activeModel?.name ?? "None",
                showsDivider: false
            ) {
                navigator.select(.models, anchor: .cleanupModels)
            }
        }

        SettingsGroup(
            "Voice focus",
            footer: "On: Soniox and Deepgram keep only the first speaker after you start dictating. Alir leaves the mic path untouched — Apple voice processing records silence on some Macs, so pick Voice Isolation under macOS mic mode when you want noise isolation.",
            anchor: .voiceFocus
        ) {
            SettingsToggleRow(
                title: "Focus on my voice",
                subtitle: "Reduce other people’s speech in dictation. Keeps only the first speaker after you start dictating (Soniox and Deepgram).",
                systemImage: "person.wave.2",
                isOn: $settings.focusOnMyVoice,
                showsDivider: settings.focusOnMyVoice
            )

            if settings.focusOnMyVoice {
                SettingsRow(
                    "macOS mic mode",
                    subtitle: "Voice Isolation in Control Center works best. Alir cannot turn it on for you.",
                    systemImage: "mic.badge.plus",
                    showsDivider: false
                ) {
                    HStack(spacing: 10) {
                        Text(activeMicrophoneModeLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(Codex.textSecondary)
                        Button("Mic Modes…") {
                            AVCaptureDevice.showSystemUserInterface(.microphoneModes)
                        }
                        .buttonStyle(.pill)
                        .help("Open the macOS microphone mode menu")
                    }
                }
            }
        }
    }

    private var triggerSummary: String {
        switch settings.activationMode {
        case .pressToSpeak:
            return "Hold \(settings.pressToSpeakKey.displayName)"
        case .hotkey:
            return KeyboardShortcutsPane.describe(settings.shortcutKeys)
        }
    }

    private var activeMicrophoneModeLabel: String {
        switch AVCaptureDevice.activeMicrophoneMode {
        case .voiceIsolation: return "Voice Isolation"
        case .wideSpectrum: return "Wide Spectrum"
        case .standard: return "Standard"
        @unknown default: return "Unknown"
        }
    }
}
