import AppKit
import XCTest
@testable import Lilo

@MainActor
final class HeadlessTests: XCTestCase {
    func testTheBackgroundFlagStartsTheAgentHost() {
        XCTAssertTrue(Headless.requested(arguments: ["/Applications/Lilo.app/Contents/MacOS/Lilo", "--background"], environment: [:]))
        XCTAssertFalse(Headless.requested(arguments: ["/Applications/Lilo.app/Contents/MacOS/Lilo"], environment: [:]))
        XCTAssertFalse(Headless.requested(arguments: ["--background"], environment: [:]), "the executable's own path is no flag")
    }

    #if DEBUG
    func testADebugBuildAlsoReadsTheEnvironment() {
        XCTAssertTrue(Headless.requested(arguments: ["Lilo"], environment: ["LILO_HEADLESS": "1"]))
        XCTAssertFalse(Headless.requested(arguments: ["Lilo"], environment: ["LILO_HEADLESS": "0"]))
    }
    #endif

    /// Entering hides the window from the user without closing it; leaving gives it back. The test host keeps
    /// its own activation policy either way.
    func testTheBackgroundConcealsTheWindowUntilLeft() {
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { @MainActor in
            Headless.isOn = false
            window.close()
        }
        let policy = NSApp.activationPolicy()

        Headless.enter(concealing: window)
        XCTAssertTrue(Headless.isOn)
        XCTAssertEqual(window.alphaValue, 0)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertTrue(window.collectionBehavior.contains(.transient))

        Headless.leave(revealing: [window])
        XCTAssertFalse(Headless.isOn)
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertFalse(window.ignoresMouseEvents)
        XCTAssertFalse(window.collectionBehavior.contains(.transient))
        XCTAssertEqual(NSApp.activationPolicy(), policy)
    }

    /// The Settings > Agents "keep the host running" switch: with it on, closing the last window
    /// enters the background host instead of quitting the app.
    func testClosingTheLastWindowWithTheBackgroundHostEnabledEntersHeadless() async throws {
        let context = try await TemporaryBrowserContext()
        let profileId = try context.context.profileManager!.createProfile(name: "P").id
        let space = try context.context.spaceManager!.createSpace(name: "S", profileId: profileId)
        let controller = makeTestWindow(context.context, showing: space.id, size: NSSize(width: 800, height: 600))
        addTeardownBlock { @MainActor in
            context.tearDown()
        }

        // Off: closing the window goes through, and AppKit would quit the app.
        XCTAssertNil(context.context.settingsStore?.get(Headless.keepRunningKey))
        XCTAssertTrue(controller.windowShouldClose(controller.window!))
        XCTAssertFalse(Headless.isOn)

        // With both switches on, the window hides instead of closing.
        context.context.settingsStore?.set("agentControlEnabled", value: "true")
        context.context.settingsStore?.set(Headless.keepRunningKey, value: "true")
        XCTAssertFalse(controller.windowShouldClose(controller.window!))
        XCTAssertTrue(Headless.isOn)
        XCTAssertEqual(controller.window!.alphaValue, 0)
        XCTAssertTrue(controller.window!.ignoresMouseEvents)

        Headless.leave(revealing: [])
        XCTAssertFalse(Headless.isOn)
    }

    /// A second window closes normally even with the host running in the background.
    func testTheBackgroundHostSwitchOnlyHoldsTheLastWindow() async throws {
        let context = try await TemporaryBrowserContext()
        let profileId = try context.context.profileManager!.createProfile(name: "P").id
        let space = try context.context.spaceManager!.createSpace(name: "S", profileId: profileId)
        let first = makeTestWindow(context.context, showing: space.id, size: NSSize(width: 800, height: 600))
        let second = makeTestWindow(context.context, showing: space.id, size: NSSize(width: 800, height: 600))
        addTeardownBlock { @MainActor in
            context.tearDown()
        }
        context.context.settingsStore?.set("agentControlEnabled", value: "true")
        context.context.settingsStore?.set(Headless.keepRunningKey, value: "true")

        XCTAssertTrue(first.windowShouldClose(first.window!), "another window still serves the user")
        XCTAssertFalse(Headless.isOn)
        XCTAssertTrue(second.windowShouldClose(second.window!))
        XCTAssertFalse(Headless.isOn)
    }
}
