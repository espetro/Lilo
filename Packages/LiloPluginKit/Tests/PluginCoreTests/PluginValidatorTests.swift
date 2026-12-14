import XCTest
@testable import PluginCore
import TestingSupport

final class PluginValidatorTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilo-plugin-validator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // The handshake validation runs the real connectors sidecar, which is JXA: macOS only.
    #if os(macOS)
    func testValidateHandshakesAPluginWithoutTouchingItsSupportState() async throws {
        // #filePath: <repo>/Packages/LiloPluginKit/Tests/PluginCoreTests/<this file>
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("connectors", isDirectory: true)
        try FileManager.default.copyItem(at: repo.appendingPathComponent("Plugins/connectors"), to: folder)

        let report = try await PluginValidator.validate(pluginRoot: folder)
        XCTAssertEqual(report.id, "app.lilo.connectors")
        XCTAssertEqual(report.declaredTools, ["detect", "configure"])
        XCTAssertEqual(report.handshakeTools, ["detect", "configure"])
        XCTAssertEqual(report.warnings, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("support").path))
    }
    #endif

    func testValidateReportsAHandshakeManifestMismatchAsAWarning() async throws {
        let folder = root.appendingPathComponent("stub", isDirectory: true)
        try StubPlugin.write(at: folder)

        let report = try await PluginValidator.validate(pluginRoot: folder)
        XCTAssertEqual(report.id, "app.lilo.test.stub")
        XCTAssertEqual(report.declaredTools, [])
        XCTAssertEqual(report.handshakeTools, ["stub_ping"])
        XCTAssertEqual(report.warnings.count, 1)
    }

    func testValidateFailsAManifestBeforeSpawning() async throws {
        let folder = root.appendingPathComponent("broken", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "not json".write(to: folder.appendingPathComponent(PluginManifest.fileName), atomically: true, encoding: .utf8)

        do {
            _ = try await PluginValidator.validate(pluginRoot: folder)
            XCTFail("expected validation to fail")
        } catch let error as PluginManifestError {
            XCTAssertEqual(error, .invalidJSON)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}
