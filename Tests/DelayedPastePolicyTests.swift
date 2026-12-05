import XCTest
@testable import TypesterCore

final class DelayedPastePolicyTests: XCTestCase {
    func testNoTargetPastesNowLikeBefore() {
        XCTAssertEqual(DelayedPastePolicy.action(target: nil, frontmost: 42, targetIsRunning: false), .pasteNow)
    }

    func testSameAppStillInFrontPastesNow() {
        XCTAssertEqual(DelayedPastePolicy.action(target: 42, frontmost: 42, targetIsRunning: true), .pasteNow)
    }

    func testSwitchedAwayBringsTheDictatedAppBack() {
        XCTAssertEqual(DelayedPastePolicy.action(target: 42, frontmost: 7, targetIsRunning: true), .refocusThenPaste)
    }

    func testDictatedAppQuitCopiesInsteadOfTypingElsewhere() {
        XCTAssertEqual(DelayedPastePolicy.action(target: 42, frontmost: 7, targetIsRunning: false), .copyToClipboard)
        XCTAssertEqual(DelayedPastePolicy.action(target: 42, frontmost: nil, targetIsRunning: false), .copyToClipboard)
    }
}
