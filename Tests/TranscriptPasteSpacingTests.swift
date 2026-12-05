import XCTest
@testable import TypesterCore

final class TranscriptPasteSpacingTests: XCTestCase {
    // MARK: On (default, the behaviour before the setting existed)

    func testOnAppendsOneTrailingSpace() {
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("Hello world.", addTrailingSpace: true), "Hello world. ")
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("Hello world. ", addTrailingSpace: true), "Hello world. ")
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("مرحبا", addTrailingSpace: true), "مرحبا ")
    }

    func testOnIgnoresSessionContinuation() {
        // The previous paste already ended in a space, so nothing goes in front.
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("next", addTrailingSpace: true, continuesSession: true), "next ")
    }

    // MARK: Off

    func testOffAddsNothingAndTrimsTrailingSpaces() {
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("Hello world.", addTrailingSpace: false), "Hello world.")
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("Hello world. \t ", addTrailingSpace: false), "Hello world.")
        // Line breaks the user dictated are kept.
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("Line one\n", addTrailingSpace: false), "Line one\n")
    }

    func testOffSeparatesUtterancesWithinOneSession() {
        // Paste on pause: the second utterance must not glue onto the first.
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("second part", addTrailingSpace: false, continuesSession: true), " second part")
        XCTAssertEqual(TranscriptPasteSpacing.pasteText(" already spaced", addTrailingSpace: false, continuesSession: true), " already spaced")
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("\nnew line", addTrailingSpace: false, continuesSession: true), "\nnew line")
    }

    func testOffDoesNotSpaceBeforePunctuation() {
        for text in [", then", ". Next", "?", "…", "، ثم", "؟"] {
            XCTAssertEqual(TranscriptPasteSpacing.pasteText(text, addTrailingSpace: false, continuesSession: true), text, text)
        }
    }

    func testEmptyTextStaysEmpty() {
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("", addTrailingSpace: true), "")
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("", addTrailingSpace: false, continuesSession: true), "")
        XCTAssertEqual(TranscriptPasteSpacing.pasteText("   ", addTrailingSpace: false, continuesSession: true), "")
    }

    func testSettingDefaultsToOn() {
        // A fresh install (no stored value) keeps the old always-a-space paste.
        XCTAssertTrue(SettingsStore.defaultAddSpaceAfterTranscription)
    }
}
