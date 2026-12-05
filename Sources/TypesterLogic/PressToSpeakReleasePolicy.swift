import Foundation

/// Decides what releasing the press-to-speak key should do.
///
/// A quick tap still opened the mic and the provider connection, and the
/// fraction of a second of room noise it captured came back as a filler word
/// ("ya") that was pasted into the frontmost app. Short presses are now
/// discarded unless speech was actually heard; long holds behave as before.
public enum PressToSpeakReleasePolicy {
    public enum Decision: Equatable, Sendable {
        case transcribe
        case discard
    }

    /// Below this the press is a tap: too short to hold a spoken word, and any
    /// sound on the mic is the key click itself.
    public static let tapThreshold: TimeInterval = 0.25

    /// Below this a press is only transcribed when speech was heard. At or
    /// above it the result is always transcribed, so someone speaking very
    /// softly never loses a real dictation to the detector.
    public static let silentPressThreshold: TimeInterval = 1.0

    /// Whether the decision depends on the captured audio, so callers only
    /// scan the buffer when it matters.
    public static func needsSpeechCheck(heldFor duration: TimeInterval) -> Bool {
        duration >= tapThreshold && duration < silentPressThreshold
    }

    /// `heldFor` is the time from activation to release, in seconds.
    public static func decision(heldFor duration: TimeInterval, heardSpeech: Bool) -> Decision {
        if duration < tapThreshold { return .discard }
        if duration < silentPressThreshold && !heardSpeech { return .discard }
        return .transcribe
    }
}

/// Energy-based check for whether captured PCM contains speech.
///
/// Deliberately simple: 20 ms windows whose RMS reaches `thresholdDBFS` count
/// as voiced, and speech needs at least `minimumVoicedSeconds` of them. The
/// threshold sits well above a quiet room (about -60 dBFS) and well below soft
/// speech (about -40 dBFS); the minimum filters out the short click of the key.
public enum VoiceActivity {
    public static let windowSeconds: Double = 0.02
    public static let thresholdDBFS: Double = -48
    public static let minimumVoicedSeconds: Double = 0.08

    /// Seconds of 16-bit mono PCM whose windowed RMS reaches the threshold.
    public static func voicedSeconds(pcm16 data: Data, sampleRate: Double) -> Double {
        let sampleCount = data.count / MemoryLayout<Int16>.size
        guard sampleCount > 0, sampleRate > 0 else { return 0 }
        let windowSize = max(1, Int(sampleRate * windowSeconds))
        let threshold = 32_768 * pow(10, thresholdDBFS / 20)
        let thresholdSquared = threshold * threshold

        var voicedSamples = 0
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            var start = 0
            while start < sampleCount {
                let end = min(start + windowSize, sampleCount)
                var sumSquares = 0.0
                for i in start..<end {
                    let s = Double(samples[i])
                    sumSquares += s * s
                }
                if sumSquares / Double(end - start) >= thresholdSquared {
                    voicedSamples += end - start
                }
                start = end
            }
        }
        return Double(voicedSamples) / sampleRate
    }

    public static func containsSpeech(pcm16 data: Data, sampleRate: Double) -> Bool {
        voicedSeconds(pcm16: data, sampleRate: sampleRate) >= minimumVoicedSeconds
    }
}
