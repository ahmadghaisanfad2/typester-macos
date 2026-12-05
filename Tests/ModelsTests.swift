import XCTest
@testable import TypesterCore

final class ModelsTests: XCTestCase {

    // MARK: - ShortcutKeys tests

    func testShortcutKeysCodable() throws {
        let original = ShortcutKeys(
            modifiers: 256,
            keyCode: 0,
            isTripleTap: false,
            tapModifier: nil
        )

        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ShortcutKeys.self, from: encoded)

        XCTAssertEqual(original, decoded)
    }

    func testShortcutKeysEquatable() {
        let keys1 = ShortcutKeys(modifiers: 256, keyCode: 1, isTripleTap: false, tapModifier: nil)
        let keys2 = ShortcutKeys(modifiers: 256, keyCode: 1, isTripleTap: false, tapModifier: nil)
        let keys3 = ShortcutKeys(modifiers: 512, keyCode: 1, isTripleTap: false, tapModifier: nil)

        XCTAssertEqual(keys1, keys2)
        XCTAssertNotEqual(keys1, keys3)
    }

    func testShortcutKeysDefaultTripleCmd() {
        let defaultKeys = ShortcutKeys.defaultTripleCmd

        XCTAssertEqual(defaultKeys.modifiers, 0)
        XCTAssertEqual(defaultKeys.keyCode, 0)
        XCTAssertTrue(defaultKeys.isTripleTap)
        XCTAssertEqual(defaultKeys.tapModifier, "command")
        XCTAssertEqual(defaultKeys.tapCount, 3)
    }

    func testShortcutKeysTripleTapCodable() throws {
        let original = ShortcutKeys(
            modifiers: 0,
            keyCode: 0,
            isTripleTap: true,
            tapModifier: "option",
            tapCount: 3
        )

        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ShortcutKeys.self, from: encoded)

        XCTAssertEqual(original, decoded)
        XCTAssertTrue(decoded.isTripleTap)
        XCTAssertEqual(decoded.tapModifier, "option")
        XCTAssertEqual(decoded.tapCount, 3)
    }

    func testShortcutKeysLegacyDecodeDefaultsTapCountToThree() throws {
        let json = """
        {"modifiers":0,"keyCode":0,"isTripleTap":true,"tapModifier":"command"}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(ShortcutKeys.self, from: json)
        XCTAssertEqual(decoded.tapCount, 3)
    }

    func testShortcutKeysSingleRightOption() throws {
        let original = ShortcutKeys(
            modifiers: 0,
            keyCode: 0,
            isTripleTap: true,
            tapModifier: "rightOption",
            tapCount: 1
        )
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ShortcutKeys.self, from: encoded)
        XCTAssertEqual(decoded.tapModifier, "rightOption")
        XCTAssertEqual(decoded.tapCount, 1)
    }

    // MARK: - ActivationMode tests

    func testActivationModeRawValues() {
        XCTAssertEqual(ActivationMode.hotkey.rawValue, "hotkey")
        XCTAssertEqual(ActivationMode.pressToSpeak.rawValue, "pressToSpeak")
    }

    func testActivationModeCodable() throws {
        let original = ActivationMode.pressToSpeak

        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ActivationMode.self, from: encoded)

        XCTAssertEqual(original, decoded)
    }

    func testActivationModeAllCases() {
        let allCases = ActivationMode.allCases
        XCTAssertEqual(allCases.count, 2)
        XCTAssertTrue(allCases.contains(.hotkey))
        XCTAssertTrue(allCases.contains(.pressToSpeak))
    }

    // MARK: - SupportedLanguage tests

    func testSupportedLanguageInit() {
        let lang = SupportedLanguage(code: "en", name: "English", flag: "🇺🇸")
        XCTAssertEqual(lang.code, "en")
        XCTAssertEqual(lang.name, "English")
        XCTAssertEqual(lang.flag, "🇺🇸")
        XCTAssertFalse(lang.isPopular)
    }

    func testSupportedLanguageIsPopularDefault() {
        let lang = SupportedLanguage(code: "test", name: "Test", flag: "🏳️")
        XCTAssertFalse(lang.isPopular)

        let popularLang = SupportedLanguage(code: "en", name: "English", flag: "🇺🇸", isPopular: true)
        XCTAssertTrue(popularLang.isPopular)
    }

    func testSupportedLanguagesUniqueCodesExist() {
        let codes = supportedLanguages.map { $0.code }
        let uniqueCodes = Set(codes)
        XCTAssertEqual(codes.count, uniqueCodes.count, "Language codes should be unique")
    }

    func testSupportedLanguagesHasPopular() {
        let popularLanguages = supportedLanguages.filter { $0.isPopular }
        XCTAssertGreaterThan(popularLanguages.count, 0, "Should have at least one popular language")
    }

    // MARK: - PressToSpeakKey tests

    func testPressToSpeakKeyRawValues() {
        XCTAssertEqual(PressToSpeakKey.fn.rawValue, "fn")
        XCTAssertEqual(PressToSpeakKey.leftCommand.rawValue, "leftCommand")
        XCTAssertEqual(PressToSpeakKey.rightCommand.rawValue, "rightCommand")
        XCTAssertEqual(PressToSpeakKey.leftOption.rawValue, "leftOption")
        XCTAssertEqual(PressToSpeakKey.rightOption.rawValue, "rightOption")
    }

    func testPressToSpeakKeyDisplayName() {
        XCTAssertEqual(PressToSpeakKey.fn.displayName, "Fn")
        XCTAssertEqual(PressToSpeakKey.leftCommand.displayName, "Left ⌘")
        XCTAssertEqual(PressToSpeakKey.rightCommand.displayName, "Right ⌘")
        XCTAssertEqual(PressToSpeakKey.leftOption.displayName, "Left ⌥")
        XCTAssertEqual(PressToSpeakKey.rightOption.displayName, "Right ⌥")
    }

    func testPressToSpeakKeyCodable() throws {
        for key in PressToSpeakKey.allCases {
            let encoded = try JSONEncoder().encode(key)
            let decoded = try JSONDecoder().decode(PressToSpeakKey.self, from: encoded)
            XCTAssertEqual(key, decoded)
        }
    }

    func testPressToSpeakKeyAllCases() {
        let allCases = PressToSpeakKey.allCases
        // Fn + left/right ⌘ ⌥ ⌃ ⇧
        XCTAssertEqual(allCases.count, 9)
        XCTAssertTrue(allCases.contains(.leftControl))
        XCTAssertTrue(allCases.contains(.rightShift))
    }

    // MARK: - STTProviderType tests

    func testSTTProviderTypeRawValues() {
        XCTAssertEqual(STTProviderType.soniox.rawValue, "soniox")
        XCTAssertEqual(STTProviderType.deepgram.rawValue, "deepgram")
        XCTAssertEqual(STTProviderType.openai.rawValue, "openai")
        XCTAssertEqual(STTProviderType.openrouter.rawValue, "openrouter")
        XCTAssertEqual(STTProviderType.xai.rawValue, "xai")
    }

    func testSTTProviderTypeDisplayName() {
        XCTAssertEqual(STTProviderType.soniox.displayName, "Soniox")
        XCTAssertEqual(STTProviderType.deepgram.displayName, "Deepgram")
        XCTAssertEqual(STTProviderType.openai.displayName, "OpenAI")
        XCTAssertEqual(STTProviderType.openrouter.displayName, "OpenRouter")
        XCTAssertEqual(STTProviderType.xai.displayName, "xAI")
    }

    func testSTTProviderTypeModelID() {
        let previous = SettingsStore.shared.sonioxMode
        defer { SettingsStore.shared.sonioxMode = previous }
        SettingsStore.shared.sonioxMode = .realtime
        XCTAssertEqual(STTProviderType.soniox.modelID, SettingsStore.shared.sonioxModelID(for: .realtime))
        XCTAssertEqual(STTProviderType.deepgram.modelID, "nova-3")
        XCTAssertEqual(STTProviderType.openrouter.modelID, SettingsStore.shared.openrouterModelID)
        XCTAssertEqual(STTProviderType.xai.modelID, "grok-voice-transcribe-2.0")
    }

    func testSTTProviderTypeAudioSampleRate() {
        XCTAssertEqual(STTProviderType.soniox.audioSampleRate, 16_000)
        XCTAssertEqual(STTProviderType.deepgram.audioSampleRate, 16_000)
        XCTAssertEqual(STTProviderType.openai.audioSampleRate, 24_000)
        XCTAssertEqual(STTProviderType.openrouter.audioSampleRate, 16_000)
        XCTAssertEqual(STTProviderType.xai.audioSampleRate, 16_000)
    }

    func testSTTProviderTypeCodable() throws {
        let original = STTProviderType.deepgram

        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(STTProviderType.self, from: encoded)

        XCTAssertEqual(original, decoded)
    }

    func testSTTProviderTypeAllCases() {
        let allCases = STTProviderType.allCases
        XCTAssertEqual(allCases.count, 6)
        XCTAssertTrue(allCases.contains(.soniox))
        XCTAssertTrue(allCases.contains(.deepgram))
        XCTAssertTrue(allCases.contains(.openai))
        XCTAssertTrue(allCases.contains(.openrouter))
        XCTAssertTrue(allCases.contains(.xai))
        XCTAssertTrue(allCases.contains(.local))
    }

    func testOnlyLocalNeedsNoAPIKey() {
        for provider in STTProviderType.allCases {
            XCTAssertEqual(provider.requiresAPIKey, provider != .local, provider.rawValue)
        }
        XCTAssertFalse(SettingsStore.shared.hasAPIKey(for: .local))
        XCTAssertTrue(STTProviderType.displayOrder.contains(.local))
    }

    func testSTTProviderTypeIsBatchTranscription() {
        let previousMode = SettingsStore.shared.sonioxMode
        let previousXaiMode = SettingsStore.shared.xaiMode
        defer {
            SettingsStore.shared.sonioxMode = previousMode
            SettingsStore.shared.xaiMode = previousXaiMode
        }

        SettingsStore.shared.sonioxMode = .realtime
        SettingsStore.shared.xaiMode = .realtime
        XCTAssertFalse(STTProviderType.soniox.isBatchTranscription)
        XCTAssertFalse(STTProviderType.xai.isBatchTranscription)
        SettingsStore.shared.sonioxMode = .async
        SettingsStore.shared.xaiMode = .async
        XCTAssertTrue(STTProviderType.soniox.isBatchTranscription)
        XCTAssertTrue(STTProviderType.xai.isBatchTranscription)
        XCTAssertFalse(STTProviderType.deepgram.isBatchTranscription)
        XCTAssertFalse(STTProviderType.openai.isBatchTranscription)
        XCTAssertTrue(STTProviderType.openrouter.isBatchTranscription)
        XCTAssertTrue(STTProviderType.local.isBatchTranscription)
    }

    // MARK: - XaiTranscribeMode tests

    func testXaiTranscribeModeRawValues() {
        XCTAssertEqual(XaiTranscribeMode.realtime.rawValue, "realtime")
        XCTAssertEqual(XaiTranscribeMode.async.rawValue, "async")
    }

    func testXaiTranscribeModeAllCases() {
        XCTAssertEqual(XaiTranscribeMode.allCases.count, 2)
        XCTAssertTrue(XaiTranscribeMode.allCases.contains(.realtime))
        XCTAssertTrue(XaiTranscribeMode.allCases.contains(.async))
    }

    func testXaiTranscribeModeModelID() {
        XCTAssertEqual(XaiTranscribeMode.realtime.modelID, "grok-voice-transcribe-2.0")
        XCTAssertEqual(XaiTranscribeMode.async.modelID, "grok-voice-transcribe-2.0")
    }

    // MARK: - OpenAITranscribeModel tests

    func testOpenAITranscribeModelRawValues() {
        XCTAssertEqual(OpenAITranscribeModel.gptLiveTranscribe.rawValue, "gpt-live-transcribe")
        XCTAssertEqual(OpenAITranscribeModel.gptTranscribe.rawValue, "gpt-transcribe")
        XCTAssertEqual(OpenAITranscribeModel.gpt4oTranscribe.rawValue, "gpt-4o-transcribe")
        XCTAssertEqual(OpenAITranscribeModel.gpt4oMiniTranscribe.rawValue, "gpt-4o-mini-transcribe")
    }

    func testOpenAITranscribeModelAllCases() {
        XCTAssertEqual(OpenAITranscribeModel.allCases.count, 4)
    }

    func testOpenAITranscribeModelSupportsDelay() {
        XCTAssertTrue(OpenAITranscribeModel.gptLiveTranscribe.supportsDelay)
        XCTAssertFalse(OpenAITranscribeModel.gptTranscribe.supportsDelay)
    }

    // MARK: - TranscriptStyle tests

    func testTranscriptStyleRawValues() {
        XCTAssertEqual(TranscriptStyle.minimal.rawValue, "minimal")
        XCTAssertEqual(TranscriptStyle.casual.rawValue, "casual")
        XCTAssertEqual(TranscriptStyle.neutral.rawValue, "neutral")
        XCTAssertEqual(TranscriptStyle.formal.rawValue, "formal")
    }

    func testTranscriptStyleAllCases() {
        XCTAssertEqual(TranscriptStyle.allCases.count, 4)
    }

    func testTranscriptStyleCodable() throws {
        let encoded = try JSONEncoder().encode(TranscriptStyle.casual)
        let decoded = try JSONDecoder().decode(TranscriptStyle.self, from: encoded)
        XCTAssertEqual(decoded, .casual)
    }

    func testTranscriptStyleSonioxInstructions() {
        XCTAssertNotNil(TranscriptStyle.minimal.sonioxInstructions)
        XCTAssertNotNil(TranscriptStyle.casual.sonioxInstructions)
        XCTAssertNil(TranscriptStyle.neutral.sonioxInstructions)
        XCTAssertNotNil(TranscriptStyle.formal.sonioxInstructions)
    }

    func testTranscriptStyleProviderHints() {
        XCTAssertFalse(TranscriptStyle.minimal.deepgramPunctuation.punctuate)
        XCTAssertFalse(TranscriptStyle.minimal.deepgramPunctuation.smartFormat)
        XCTAssertTrue(TranscriptStyle.casual.deepgramPunctuation.punctuate)
        XCTAssertTrue(TranscriptStyle.formal.deepgramPunctuation.smartFormat)

        XCTAssertFalse(TranscriptStyle.minimal.usesInverseTextNormalization)
        XCTAssertTrue(TranscriptStyle.casual.usesInverseTextNormalization)

        XCTAssertTrue(TranscriptStyle.minimal.transcriptionPrompt.contains("unpunctuated"))
        XCTAssertTrue(TranscriptStyle.neutral.transcriptionPrompt.contains("proper punctuation"))
    }
}
