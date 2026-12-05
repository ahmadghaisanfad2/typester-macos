import AppKit
import SwiftUI

// MARK: - Debug overrides

/// Environment hooks for rendering a specific onboarding state to PNG.
///
/// - `TYPESTER_ONBOARDING_STEP=welcome|provider|microphone|accessibility|done`
/// - `TYPESTER_ONBOARDING_ANIM_T=<seconds>` freezes every illustration clock.
/// - `TYPESTER_ONBOARDING_GRANTS=mic,ax` fakes granted permissions (`none` for neither).
/// - `TYPESTER_REDUCE_MOTION=1` renders the Reduce Motion variants.
///
/// While `TYPESTER_SNAPSHOT` is set, onboarding never opens system prompts,
/// System Settings, or moves its window.
enum OnboardingDebug {
    private static var env: [String: String] { ProcessInfo.processInfo.environment }

    static var forcedStep: OnboardingStep? {
        guard let raw = env["TYPESTER_ONBOARDING_STEP"]?.lowercased() else { return nil }
        if let index = Int(raw) { return OnboardingStep(rawValue: index) }
        return OnboardingStep.allCases.first { "\($0)" == raw }
    }

    static var frozenAnimationTime: Double? {
        env["TYPESTER_ONBOARDING_ANIM_T"].flatMap(Double.init)
    }

    /// `nil` when real permission state should be used.
    static var fakedGrants: Set<String>? {
        guard let raw = env["TYPESTER_ONBOARDING_GRANTS"] else { return nil }
        return Set(raw.lowercased().split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) })
    }

    /// `TYPESTER_ONBOARDING_STEP=recovery` renders the post-update
    /// Accessibility recovery panel in the onboarding window instead.
    static var previewsRecoveryPanel: Bool {
        env["TYPESTER_ONBOARDING_STEP"]?.lowercased() == "recovery"
    }

    /// `TYPESTER_REDUCE_MOTION=1` previews the Reduce Motion rendering.
    static var forceReducedMotion: Bool {
        env["TYPESTER_REDUCE_MOTION"] == "1"
    }

    static var suppressSideEffects: Bool {
        env["TYPESTER_SNAPSHOT"] != nil
    }
}

// MARK: - Motion

enum OnboardingMotion {
    /// Step-to-step page transition.
    static let page = Animation.spring(response: 0.5, dampingFraction: 0.88)
    /// Small state changes (badges, toggles).
    static let snappy = Animation.spring(response: 0.32, dampingFraction: 0.7)
}

/// Easing math for clock-driven illustrations. Everything maps into 0…1.
enum Ease {
    static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }

    /// Where `t` sits inside `[start, end]`, clamped to 0…1.
    static func progress(_ t: Double, _ start: Double, _ end: Double) -> Double {
        clamp((t - start) / (end - start))
    }

    static func inOut(_ x: Double) -> Double {
        let x = clamp(x)
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    static func out(_ x: Double) -> Double {
        1 - pow(1 - clamp(x), 3)
    }

    /// Damped spring from 0 to 1 with a little overshoot.
    static func spring(_ x: Double, damping: Double = 6.5, frequency: Double = 1.6) -> Double {
        let x = clamp(x)
        guard x < 1 else { return 1 }
        return 1 - exp(-damping * x) * cos(2 * .pi * frequency * x)
    }

    static func lerp(_ a: CGFloat, _ b: CGFloat, _ p: Double) -> CGFloat {
        a + (b - a) * CGFloat(p)
    }

    static func lerp(_ a: CGPoint, _ b: CGPoint, _ p: Double) -> CGPoint {
        CGPoint(x: lerp(a.x, b.x, p), y: lerp(a.y, b.y, p))
    }

    /// Point on a quadratic Bézier.
    static func bezier(_ a: CGPoint, _ control: CGPoint, _ b: CGPoint, _ p: Double) -> CGPoint {
        let t = CGFloat(clamp(p))
        let u = 1 - t
        return CGPoint(
            x: u * u * a.x + 2 * u * t * control.x + t * t * b.x,
            y: u * u * a.y + 2 * u * t * control.y + t * t * b.y
        )
    }
}

/// Drives a looping illustration from the display clock (macOS 13 friendly:
/// no PhaseAnimator / KeyframeAnimator). With Reduce Motion the content is
/// rendered once at `restingTime` — the illustration's explanatory frame —
/// and `reduced` is true so it can add static cues (arrows, all captions).
struct LoopingClock<Content: View>: View {
    let period: Double
    let restingTime: Double
    @ViewBuilder var content: (_ time: Double, _ reduced: Bool) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        if reduceMotion || OnboardingDebug.forceReducedMotion {
            content(restingTime, true)
        } else if let frozen = OnboardingDebug.frozenAnimationTime {
            content(frozen.truncatingRemainder(dividingBy: period), false)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                content(context.date.timeIntervalSince(start).truncatingRemainder(dividingBy: period), false)
            }
        }
    }
}

// MARK: - Window access

/// Hands the hosting `NSWindow` to SwiftUI code that needs to place it.
struct WindowAccessor: NSViewRepresentable {
    var onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ReportingView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ReportingView: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self] in
                guard self != nil else { return }
                self?.onWindow?(window)
            }
        }
    }
}

// MARK: - Haptics

enum OnboardingHaptics {
    /// A short "level change" tick on Force Touch trackpads; silent elsewhere.
    static func success() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
}

// MARK: - App icon

enum AlirAppIcon {
    /// The live app icon (the rebrand redraws it; never hard-code an asset).
    static var image: NSImage { NSApp.applicationIconImage ?? NSImage() }

    /// True when running from a real `.app` bundle that System Settings can accept.
    static var runsFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }
}
