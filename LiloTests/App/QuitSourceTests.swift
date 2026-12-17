import AppKit
import XCTest
@testable import Lilo

@MainActor
final class QuitSourceTests: XCTestCase {
    func testAnAppleEventNamesTheAppThatSentIt() {
        XCTAssertEqual(QuitSource.describe(isAppleEvent: true, sender: "com.example.app", eventType: .keyDown, isQuitKey: false),
                       "an Apple Event from com.example.app")
        XCTAssertEqual(QuitSource.describe(isAppleEvent: true, sender: nil, eventType: nil, isQuitKey: false),
                       "an Apple Event from an unknown process")
    }

    func testAKeyIsNeverNamedBeyondBeingTheQuitKey() {
        XCTAssertEqual(QuitSource.describe(isAppleEvent: false, sender: nil, eventType: .keyDown, isQuitKey: true), "the Q key")
        XCTAssertEqual(QuitSource.describe(isAppleEvent: false, sender: nil, eventType: .keyDown, isQuitKey: false), "another key")
    }

    func testWithoutAnEventTheRequestCameFromLilo() {
        XCTAssertEqual(QuitSource.describe(isAppleEvent: false, sender: nil, eventType: .leftMouseUp, isQuitKey: false), "a click")
        XCTAssertEqual(QuitSource.describe(isAppleEvent: false, sender: nil, eventType: nil, isQuitKey: false), "Lilo itself")
    }

    func testOnlyAToolLiloOffersReachesTheLog() {
        XCTAssertEqual(QuitSource.describe(tool: "computer", secondsAgo: 2.4, known: ["computer"]), "agent tool computer ran 2 s before")
        XCTAssertEqual(QuitSource.describe(tool: "a secret a client sent", secondsAgo: 2, known: ["computer"]), "no agent tool ran")
        XCTAssertEqual(QuitSource.describe(tool: nil, secondsAgo: nil, known: ["computer"]), "no agent tool ran")
    }

    /// The guard that keeps the background agent host alive: only the user's hand (⌘Q, a menu or Dock
    /// click) or a system quit goes through; a bare Apple Event or a programmatic terminate does not.
    func testOnlyAUserGestureIsAUserInitiatedQuit() {
        XCTAssertTrue(QuitSource.isUserInitiatedQuit(eventType: .keyDown, isQuitKey: true), "⌘Q quits")
        XCTAssertFalse(QuitSource.isUserInitiatedQuit(eventType: .keyDown, isQuitKey: false), "another key is no quit")
        XCTAssertTrue(QuitSource.isUserInitiatedQuit(eventType: .leftMouseDown, isQuitKey: false), "a menu or Dock click quits")
        XCTAssertTrue(QuitSource.isUserInitiatedQuit(eventType: .rightMouseUp, isQuitKey: false))
        XCTAssertFalse(QuitSource.isUserInitiatedQuit(eventType: nil, isQuitKey: false), "a bare Apple Event or programmatic terminate keeps the host")
        XCTAssertFalse(QuitSource.isUserInitiatedQuit(eventType: .otherMouseDown, isQuitKey: true), "a gesture that is not a quit click keeps the host")
    }
}
