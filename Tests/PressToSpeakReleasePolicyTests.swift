import XCTest
@testable import TypesterCore

final class VoiceActivityTests: XCTestCase {
    /// Int16 sine at `dBFS` (0 dBFS = full scale peak) for `seconds`.
    private func tone(dBFS: Double, seconds: Double, sampleRate: Double = 16_000, hz: Double = 220) -> Data {
        let frames = Int(seconds * sampleRate)
        let amplitude = 32_767 * pow(10, dBFS / 20)
        var data = Data(count: frames * 2)
        data.withUnsafeMutableBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for i in 0..<frames {
                samples[i] = Int16(amplitude * sin(2 * .pi * hz * Double(i) / sampleRate))
            }
        }
        return data
    }

    private func silence(seconds: Double, sampleRate: Double = 16_000) -> Data {
        Data(count: Int(seconds * sampleRate) * 2)
    }

    func testDigitalSilenceHasNoSpeech() {
        let pcm = silence(seconds: 0.4)
        XCTAssertEqual(VoiceActivity.voicedSeconds(pcm16: pcm, sampleRate: 16_000), 0)
        XCTAssertFalse(VoiceActivity.containsSpeech(pcm16: pcm, sampleRate: 16_000))
    }

    func testEmptyBufferHasNoSpeech() {
        XCTAssertFalse(VoiceActivity.containsSpeech(pcm16: Data(), sampleRate: 16_000))
    }

    /// A quiet room on a laptop mic sits around -60 dBFS.
    func testRoomNoiseIsNotSpeech() {
        let pcm = tone(dBFS: -60, seconds: 0.4)
        XCTAssertFalse(VoiceActivity.containsSpeech(pcm16: pcm, sampleRate: 16_000))
    }

    /// Pressing Fn on a MacBook puts a loud but very short click on the mic.
    func testKeyClickIsTooShortToBeSpeech() {
        var pcm = silence(seconds: 0.1)
        pcm.append(tone(dBFS: -15, seconds: 0.02))
        pcm.append(silence(seconds: 0.1))
        XCTAssertFalse(VoiceActivity.containsSpeech(pcm16: pcm, sampleRate: 16_000))
    }

    /// A short word like "ya" is ~150-250 ms of voiced audio.
    func testShortWordIsSpeech() {
        var pcm = silence(seconds: 0.1)
        pcm.append(tone(dBFS: -20, seconds: 0.2))
        pcm.append(silence(seconds: 0.1))
        XCTAssertTrue(VoiceActivity.containsSpeech(pcm16: pcm, sampleRate: 16_000))
        XCTAssertEqual(VoiceActivity.voicedSeconds(pcm16: pcm, sampleRate: 16_000), 0.2, accuracy: 0.03)
    }

    /// Quiet speakers or a low mic gain must still count, or a real word gets dropped.
    func testQuietSpeechIsStillSpeech() {
        let pcm = tone(dBFS: -40, seconds: 0.3)
        XCTAssertTrue(VoiceActivity.containsSpeech(pcm16: pcm, sampleRate: 16_000))
    }

    /// Providers use 16 kHz and 24 kHz; the detector works in seconds, not samples.
    func testWorksAtOtherSampleRates() {
        let pcm = tone(dBFS: -20, seconds: 0.2, sampleRate: 24_000)
        XCTAssertTrue(VoiceActivity.containsSpeech(pcm16: pcm, sampleRate: 24_000))
        XCTAssertEqual(VoiceActivity.voicedSeconds(pcm16: pcm, sampleRate: 24_000), 0.2, accuracy: 0.03)
    }
}

final class PressToSpeakReleasePolicyTests: XCTestCase {
    typealias Policy = PressToSpeakReleasePolicy

    func testQuickTapWithoutSoundIsDiscarded() {
        XCTAssertEqual(Policy.decision(heldFor: 0.12, heardSpeech: false), .discard)
    }

    /// Under the tap threshold a press is too short to hold a spoken word;
    /// the "sound" is the key click itself.
    func testQuickTapIsDiscardedEvenIfTheMicPickedSomethingUp() {
        XCTAssertEqual(Policy.decision(heldFor: 0.2, heardSpeech: true), .discard)
    }

    func testShortSilentPressIsDiscarded() {
        XCTAssertEqual(Policy.decision(heldFor: 0.6, heardSpeech: false), .discard)
        XCTAssertEqual(Policy.decision(heldFor: 0.99, heardSpeech: false), .discard)
    }

    func testShortPressWithSpeechIsTranscribed() {
        XCTAssertEqual(Policy.decision(heldFor: 0.6, heardSpeech: true), .transcribe)
        XCTAssertEqual(Policy.decision(heldFor: Policy.tapThreshold, heardSpeech: true), .transcribe)
    }

    /// Long holds keep today's behaviour: the detector never gets to drop
    /// a real dictation from someone speaking very softly.
    func testLongHoldIsAlwaysTranscribed() {
        XCTAssertEqual(Policy.decision(heldFor: Policy.silentPressThreshold, heardSpeech: false), .transcribe)
        XCTAssertEqual(Policy.decision(heldFor: 5, heardSpeech: false), .transcribe)
        XCTAssertEqual(Policy.decision(heldFor: 5, heardSpeech: true), .transcribe)
    }

    func testOnlyLongHoldsSkipTheSpeechCheck() {
        XCTAssertTrue(Policy.needsSpeechCheck(heldFor: 0.5))
        XCTAssertFalse(Policy.needsSpeechCheck(heldFor: 0.1))
        XCTAssertFalse(Policy.needsSpeechCheck(heldFor: 2))
    }
}
