import SwiftUI

// MARK: - Steps

enum OnboardingStep: Int, CaseIterable, Comparable {
    case welcome
    case provider
    case microphone
    case accessibility
    case done

    /// Numbered steps shown in the progress header.
    static let setupSteps: [OnboardingStep] = [.provider, .microphone, .accessibility]

    /// Maps `PermissionSetup.StartStep` raw values (1 key · 2 mic · 3 AX).
    /// A missing key means a fresh start, which opens on the welcome page.
    init(initialStep: Int) {
        switch initialStep {
        case 2: self = .microphone
        case 3: self = .accessibility
        default: self = .welcome
        }
    }

    var progressTitle: String {
        switch self {
        case .provider: return "Provider"
        case .microphone: return "Microphone"
        case .accessibility: return "Accessibility"
        case .welcome, .done: return ""
        }
    }

    static func < (lhs: OnboardingStep, rhs: OnboardingStep) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

// MARK: - Progress header

/// "① Provider — ② Microphone — ③ Accessibility", checked as each completes.
struct OnboardingProgressHeader: View {
    let current: OnboardingStep
    let isComplete: (OnboardingStep) -> Bool

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(OnboardingStep.setupSteps.enumerated()), id: \.element) { index, step in
                if index > 0 {
                    Capsule()
                        .fill(isComplete(OnboardingStep.setupSteps[index - 1]) ? Codex.green.opacity(0.7) : Codex.hairline)
                        .frame(width: 26, height: 2)
                }
                item(step, number: index + 1)
            }
        }
        .animation(OnboardingMotion.snappy, value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \((OnboardingStep.setupSteps.firstIndex(of: current) ?? 0) + 1) of 3: \(current.progressTitle)")
    }

    private func item(_ step: OnboardingStep, number: Int) -> some View {
        let done = isComplete(step) && step != current
        let active = step == current
        return HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(done ? Codex.green : (active ? Codex.accent : Codex.surfaceInset))
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .heavy))
                        .foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Text("\(number)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(active ? Color.white : Codex.textTertiary)
                }
            }
            .frame(width: 18, height: 18)

            Text(step.progressTitle)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Codex.text : Codex.textSecondary)
        }
    }
}

// MARK: - Step title

struct OnboardingTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 7) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Codex.text)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(Codex.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 470)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Brand button

/// Primary action in Alir's blue → violet, used for the one forward action.
struct BrandButtonStyle: ButtonStyle {
    var minWidth: CGFloat = 120

    func makeBody(configuration: Configuration) -> some View {
        BrandButtonBody(configuration: configuration, minWidth: minWidth)
    }

    private struct BrandButtonBody: View {
        let configuration: Configuration
        let minWidth: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isEnabled ? Color.white : Codex.textTertiary)
                .padding(.horizontal, 18)
                .frame(minWidth: minWidth, minHeight: 32)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            isEnabled
                                ? AnyShapeStyle(LinearGradient(
                                    colors: [Codex.glowStops[0], Codex.glowStops[1]],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ))
                                : AnyShapeStyle(Codex.surfaceInset)
                        )
                )
                .overlay(
                    // Top highlight for a little depth.
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [.white.opacity(isEnabled ? 0.35 : 0), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: Codex.glowStops[1].opacity(isEnabled ? 0.35 : 0), radius: 8, y: 3)
                .brightness(configuration.isPressed ? -0.08 : 0)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }
}

// MARK: - Permission state

enum PermissionState: Equatable {
    case waiting
    case granted
    case denied
}

/// A status capsule that morphs from a spinner into a drawn checkmark.
struct PermissionStatusPill: View {
    let state: PermissionState
    let waitingText: String
    let grantedText: String
    var deniedText: String = "Not allowed"

    var body: some View {
        HStack(spacing: 7) {
            PermissionStatusGlyph(state: state, size: 16)
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(color)
                .contentTransition(.opacity)
        }
        .padding(.leading, 7)
        .padding(.trailing, 11)
        .padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.12)))
        .animation(OnboardingMotion.snappy, value: state)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        switch state {
        case .waiting: return waitingText
        case .granted: return grantedText
        case .denied: return deniedText
        }
    }

    private var color: Color {
        switch state {
        case .waiting: return Codex.textSecondary
        case .granted: return Codex.green
        case .denied: return Codex.amber
        }
    }
}

/// Spinner → filled circle with a checkmark that draws itself.
struct PermissionStatusGlyph: View {
    let state: PermissionState
    var size: CGFloat = 16

    @State private var checkProgress: CGFloat = 0
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch state {
            case .waiting:
                Circle()
                    .stroke(Codex.hairline, lineWidth: size * 0.13)
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(Codex.accent, style: StrokeStyle(lineWidth: size * 0.13, lineCap: .round))
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .onAppear {
                        guard !reduceMotion, OnboardingDebug.frozenAnimationTime == nil else { return }
                        withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true }
                    }
            case .granted:
                Circle()
                    .fill(Codex.green)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                CheckmarkShape()
                    .trim(from: 0, to: checkProgress)
                    .stroke(.white, style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round, lineJoin: .round))
                    .padding(size * 0.27)
            case .denied:
                Circle().fill(Codex.amber)
                Image(systemName: "exclamationmark")
                    .font(.system(size: size * 0.55, weight: .heavy))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .onAppear { if state == .granted { checkProgress = 1 } }
        .onChangeCompat(of: state) { newState in
            if newState == .granted {
                checkProgress = 0
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35).delay(0.12)) { checkProgress = 1 }
            }
        }
    }
}

struct CheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.04))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.08))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.1))
        return path
    }
}

/// Big success mark used when a step completes: ring burst + drawn check.
struct SuccessBurst: View {
    var size: CGFloat = 64

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(Codex.green.opacity(0.35), lineWidth: 2)
                .scaleEffect(appeared ? 1.55 : 0.8)
                .opacity(appeared ? 0 : 0.9)
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Codex.green.opacity(0.95), Codex.green],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: Codex.green.opacity(0.45), radius: 12, y: 4)
                .scaleEffect(appeared ? 1 : 0.5)
            CheckmarkShape()
                .trim(from: 0, to: appeared ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: size * 0.075, lineCap: .round, lineJoin: .round))
                .padding(size * 0.3)
        }
        .frame(width: size, height: size)
        .onAppear {
            if reduceMotion || OnboardingDebug.suppressSideEffects {
                appeared = true
            } else {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.62)) { appeared = true }
            }
        }
        .accessibilityHidden(true)
    }
}
