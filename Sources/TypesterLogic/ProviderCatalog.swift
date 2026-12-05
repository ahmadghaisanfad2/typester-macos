import Foundation

/// User-facing facts about each provider, shared by Settings and onboarding so
/// both show the same order, badge and "Get an API key" links.
public extension STTProviderType {
    /// Display order: the recommended provider first.
    static var displayOrder: [STTProviderType] {
        [.soniox, .deepgram, .openai, .xai, .openrouter, .local]
    }

    /// The provider new users should pick.
    static let recommended: STTProviderType = .soniox

    var isRecommended: Bool { self == Self.recommended }

    /// One line on what the provider is good at.
    var tagline: String {
        switch self {
        case .soniox:
            return "Fast real-time streaming with strong multilingual accuracy, including Indonesian"
        case .deepgram:
            return "Low-latency streaming (Nova-3) with automatic language detection"
        case .openai:
            return "OpenAI transcription models, live or after you stop"
        case .xai:
            return "Grok voice transcription, live or after you stop"
        case .openrouter:
            return "Many transcription models behind one key; text arrives after you stop"
        case .local:
            return "Whisper on your Mac: free, private, no API key. Text arrives after you stop"
        }
    }

    /// Where to create an API key (the CTA in Settings and onboarding).
    var apiKeyURL: URL {
        switch self {
        case .soniox: return URL(string: "https://console.soniox.com")!
        case .deepgram: return URL(string: "https://console.deepgram.com")!
        case .openai: return URL(string: "https://platform.openai.com/api-keys")!
        case .xai: return URL(string: "https://console.x.ai/team/default/api-keys")!
        case .openrouter: return URL(string: "https://openrouter.ai/keys")!
        case .local: return URL(string: "https://github.com/argmaxinc/WhisperKit")!
        }
    }

    /// Pricing page, for the "pay as you go" note next to the key field.
    var pricingURL: URL {
        switch self {
        case .soniox: return URL(string: "https://soniox.com/pricing")!
        case .deepgram: return URL(string: "https://deepgram.com/pricing")!
        case .openai: return URL(string: "https://openai.com/api/pricing")!
        case .xai: return URL(string: "https://x.ai/api")!
        case .openrouter: return URL(string: "https://openrouter.ai/models")!
        case .local: return URL(string: "https://github.com/argmaxinc/WhisperKit")!
        }
    }

    /// What a small top-up buys, shown under the key CTA so cost is not a
    /// reason to skip setup. Based on Soniox's listed $0.12/hour real-time rate;
    /// `nil` where we have no simple figure to quote.
    var costHint: String? {
        switch self {
        case .soniox:
            return "A $1 top-up is enough to start: at $0.12 per hour of live dictation it covers about 8 hours, which lasts weeks of casual use."
        case .deepgram, .openai, .xai, .openrouter, .local:
            return nil
        }
    }

    /// Label for the key CTA.
    var getKeyTitle: String {
        let article = displayName.first.map { "AEIOU".contains($0) } == true ? "an" : "a"
        return "Get \(article) \(displayName) API key"
    }
}

/// Ways to support Alir, shown in Settings → Support.
///
/// Everything is optional: a link that is `nil` is simply not shown, so the
/// pane works before the owner has filled anything in. The QRIS image is a
/// bundled resource (see `qrisResourceName`); QRIS from a GoPay merchant
/// account can be paid from any Indonesian e-wallet or banking app.
public enum DonationConfig {
    /// Bundled PNG of the QRIS (GoPay merchant) code, without extension.
    /// Shown only if the resource exists in the app bundle / Assets folder.
    public static let qrisResourceName = "donate-qris"
    /// Shown under the code; payment apps display the same merchant name.
    public static let qrisMerchantName: String? = "Ahmad Ghaisan Fadfad"

    /// International: GitHub Sponsors (no platform fee for personal accounts)
    /// or Ko-fi. Indonesian web alternatives: Saweria / Trakteer (QRIS,
    /// GoPay, OVO, DANA, bank transfer).
    public static let githubSponsorsURL: URL? = URL(string: "https://github.com/sponsors/ahmadghaisanfad2")
    public static let kofiURL: URL? = nil
    public static let saweriaURL: URL? = nil
    public static let trakteerURL: URL? = nil
}
