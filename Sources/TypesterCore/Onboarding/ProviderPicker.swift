import SwiftUI
import TypesterCore

/// Provider list for onboarding: recommended first, one tagline each, a
/// "Key saved" tag where a key already exists (answered from defaults, not
/// the Keychain), or "Model ready" once Local has a model.
struct ProviderPicker: View {
    @Binding var selection: STTProviderType
    let isReady: (STTProviderType) -> Bool

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(STTProviderType.displayOrder.enumerated()), id: \.element) { index, provider in
                if index > 0 {
                    Rectangle()
                        .fill(Codex.hairline)
                        .frame(height: 1)
                        .padding(.leading, 40)
                }
                ProviderRow(
                    provider: provider,
                    isSelected: provider == selection,
                    isReady: isReady(provider)
                ) {
                    withAnimation(Codex.Motion.quick) { selection = provider }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Codex.Metrics.cardRadius, style: .continuous))
        .background(BubbleSurface(cornerRadius: Codex.Metrics.cardRadius))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Transcription provider")
    }
}

private struct ProviderRow: View {
    let provider: STTProviderType
    let isSelected: Bool
    let isReady: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                RadioDot(isOn: isSelected)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(provider.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Codex.text)
                        if provider.isRecommended {
                            RecommendedBadge()
                        }
                        if isReady {
                            Label(readyText, systemImage: "checkmark")
                                .labelStyle(.titleAndIcon)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Codex.green)
                        }
                    }
                    Text(provider.tagline)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Codex.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Codex.Metrics.rowInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Rectangle().fill(isSelected ? Codex.accent.opacity(0.07) : (hovering ? Codex.hover : .clear))
            )
            .contentShape(Rectangle())
        }
        .bubblePressButton(scale: 0.99)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(provider.displayName)\(provider.isRecommended ? ", recommended" : "")\(isReady ? ", \(readyText.lowercased())" : ""). \(provider.tagline)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var readyText: String {
        provider.requiresAPIKey ? "Key saved" : "Model ready"
    }
}

private struct RadioDot: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(isOn ? Codex.accent : Codex.surface)
            Circle()
                .stroke(isOn ? Codex.accent : Codex.keycapEdge, lineWidth: 1)
            Circle()
                .fill(.white)
                .frame(width: 6, height: 6)
                .scaleEffect(isOn ? 1 : 0.2)
                .opacity(isOn ? 1 : 0)
        }
        .frame(width: 16, height: 16)
        .animation(OnboardingMotion.snappy, value: isOn)
    }
}

struct RecommendedBadge: View {
    var body: some View {
        Text("Recommended")
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(
                    LinearGradient(
                        colors: [Codex.glowStops[0], Codex.glowStops[2]],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            )
    }
}
