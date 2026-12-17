import XCTest
@testable import PluginCore
import TestingSupport

final class PluginManifestTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilo-plugin-manifest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func plugin(_ name: String = "stub") -> URL {
        root.appendingPathComponent(name, isDirectory: true)
    }

    func testLoadsAValidManifest() throws {
        let manifest = try StubPlugin.write(at: plugin(), manifest: [
            "capabilities": ["tabs:read", "files:plugin-dir"],
            "contributes": [
                "tools": [["name": "t", "description": "d", "inputSchema": ["type": "object"]]],
                "settings": [["name": "apiKey", "type": "password", "title": "API key"]]
            ]
        ])
        XCTAssertEqual(manifest.id, "app.lilo.test.stub")
        XCTAssertEqual(manifest.capabilities, [.tabsRead, .filesPluginDir])
        XCTAssertEqual(manifest.contributes.settings.first?.type, .password)
        // Absent `consent` means `read`: the least privilege.
        XCTAssertNil(manifest.contributes.tools.first?.consent)
        XCTAssertEqual(manifest.contributes.tools.first?.consentTier, .read)
    }

    func testLoadsDeclaredSkillsOnlyWhenTheirDocumentExists() throws {
        let folder = plugin("skilled")
        let document = folder.appendingPathComponent("skills/lilo-checks/SKILL.md")
        try FileManager.default.createDirectory(at: document.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Checks".write(to: document, atomically: true, encoding: .utf8)
        let manifest = try StubPlugin.write(at: folder, manifest: [
            "contributes": ["skills": ["lilo-checks"]]
        ])
        XCTAssertEqual(manifest.contributes.skills, ["lilo-checks"])

        XCTAssertThrowsError(try StubPlugin.write(at: plugin("missing-skill"), manifest: [
            "contributes": ["skills": ["lilo-missing"]]
        ])) {
            guard case PluginManifestError.invalidField(let field) = $0 else {
                return XCTFail("expected invalidField, got \($0)")
            }
            XCTAssertEqual(field, "contributes.skills.lilo-missing")
        }
    }

    func testRejectsBadSkillNamesAndTypes() throws {
        for (index, skill) in ["Upper", "../outside", "bad space"].enumerated() {
            XCTAssertThrowsError(try StubPlugin.write(at: plugin("bad-skill-\(index)"), manifest: [
                "contributes": ["skills": [skill]]
            ])) {
                guard case PluginManifestError.invalidField(let field) = $0 else {
                    return XCTFail("expected invalidField for \(skill), got \($0)")
                }
                XCTAssertEqual(field, "contributes.skills.\(skill)")
            }
        }
        XCTAssertThrowsError(try StubPlugin.write(at: plugin("bad-skills-type"), manifest: [
            "contributes": ["skills": "lilo-checks"]
        ])) {
            guard case PluginManifestError.invalidField(let field) = $0 else {
                return XCTFail("expected invalidField, got \($0)")
            }
            XCTAssertEqual(field, "contributes.skills")
        }
    }


    func testLoadsDeclaredPanelsOnlyWithTheCapabilityAndAValidCatalog() throws {
        let folder = plugin("paneled")
        let panels = folder.appendingPathComponent("panels", isDirectory: true)
        try FileManager.default.createDirectory(at: panels, withIntermediateDirectories: true)
        try #"{"root":"root","elements":{"root":{"type":"column","children":["status","add"]},"status":{"type":"text","props":{"text":"Open tasks"}},"add":{"type":"button","props":{"title":"Add"},"on":{"press":{"action":"panelAction","params":{"action":"add"}}}}}}"#
            .write(to: panels.appendingPathComponent("tasks.json"), atomically: true, encoding: .utf8)
        let manifest = try StubPlugin.write(at: folder, manifest: [
            "capabilities": ["panel:notch"],
            "contributes": ["panels": ["tasks": ["title": "Tasks"]]]
        ])
        XCTAssertEqual(manifest.contributes.panels["tasks"]?.title, "Tasks")

        try #"{"type":"column","children":[{"type":"text","text":"Legacy tree"}]}"#
            .write(to: panels.appendingPathComponent("tasks.json"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try PluginManifest.load(at: folder)) {
            guard case PluginManifestError.invalidField(let field) = $0 else {
                return XCTFail("expected invalidField, got \($0)")
            }
            XCTAssertEqual(field, "contributes.panels.tasks")
        }

        XCTAssertThrowsError(try StubPlugin.write(at: plugin("panel-no-capability"), manifest: [
            "contributes": ["panels": ["tasks": ["title": "Tasks"]]]
        ])) {
            guard case PluginManifestError.invalidField(let field) = $0 else {
                return XCTFail("expected invalidField, got \($0)")
            }
            XCTAssertEqual(field, "capabilities")
        }
    }

    func testRejectsBadPanelMetadataAndCatalogs() throws {
        for (index, panels) in [
            ["tasks": ["title": "Tasks", "surprise": 1]],
            ["Tasks": ["title": "Tasks"]],
            ["tasks": ["title": ""]]
        ].enumerated() {
            XCTAssertThrowsError(try StubPlugin.write(at: plugin("bad-panel-\(index)"), manifest: [
                "capabilities": ["panel:notch"], "contributes": ["panels": panels]
            ])) {
                switch $0 {
                case PluginManifestError.invalidField, PluginManifestError.unknownKey: break
                default: XCTFail("expected a schema rejection, got \($0)")
                }
            }
        }
    }

    func testContributesDecodesWithEitherKeyAlone() throws {
        let settingsOnly = try StubPlugin.write(at: plugin("settings-only"), manifest: [
            "contributes": ["settings": [["name": "k", "type": "text", "title": "K"]]]
        ])
        XCTAssertEqual(settingsOnly.contributes.settings.map(\.name), ["k"])
        XCTAssertTrue(settingsOnly.contributes.tools.isEmpty)

        let toolsOnly = try StubPlugin.write(at: plugin("tools-only"), manifest: [
            "contributes": ["tools": [["name": "t", "description": "d", "inputSchema": [:]]]]
        ])
        XCTAssertEqual(toolsOnly.contributes.tools.map(\.name), ["t"])
        XCTAssertTrue(toolsOnly.contributes.settings.isEmpty)
    }

    func testRejectsUnknownSchemaKey() throws {
        XCTAssertThrowsError(try StubPlugin.write(at: plugin(), manifest: ["uiSurface": true])) {
            guard case PluginManifestError.unknownKey(let key) = $0 else {
                return XCTFail("expected unknownKey, got \($0)")
            }
            XCTAssertEqual(key, "uiSurface")
        }
    }

    func testRejectsUnknownCapability() throws {
        XCTAssertThrowsError(try StubPlugin.write(at: plugin(), manifest: [
            "capabilities": ["settings:store", "network:anywhere"]
        ])) {
            guard case PluginManifestError.unknownCapability(let capability) = $0 else {
                return XCTFail("expected unknownCapability, got \($0)")
            }
            XCTAssertEqual(capability, "network:anywhere")
        }
    }

    func testRejectsUnknownNestedKey() throws {
        XCTAssertThrowsError(try StubPlugin.write(at: plugin(), manifest: [
            "contributes": ["settings": [["name": "k", "type": "text", "title": "K", "surprise": 1]]]
        ])) {
            guard case PluginManifestError.unknownKey = $0 else {
                return XCTFail("expected unknownKey, got \($0)")
            }
        }
    }

    func testRejectsMissingEntry() throws {
        XCTAssertThrowsError(try StubPlugin.write(at: plugin(), writeSidecar: false)) {
            guard case PluginManifestError.entryNotExecutable = $0 else {
                return XCTFail("expected entryNotExecutable, got \($0)")
            }
        }
    }

    func testRejectsNonExecutableEntry() throws {
        XCTAssertThrowsError(try StubPlugin.write(at: plugin(), executable: false)) {
            guard case PluginManifestError.entryNotExecutable = $0 else {
                return XCTFail("expected entryNotExecutable, got \($0)")
            }
        }
    }

    func testRejectsEntryOutsideRoot() throws {
        XCTAssertThrowsError(try StubPlugin.write(at: plugin(), manifest: ["entry": "../outside.sh"])) {
            guard case PluginManifestError.invalidField(let field) = $0 else {
                return XCTFail("expected invalidField, got \($0)")
            }
            XCTAssertEqual(field, "entry")
        }
    }

    func testRejectsWrongProtocolVersion() throws {
        XCTAssertThrowsError(try StubPlugin.write(at: plugin(), manifest: ["protocolVersion": 99])) {
            guard case PluginManifestError.unsupportedProtocolVersion(let version) = $0 else {
                return XCTFail("expected unsupportedProtocolVersion, got \($0)")
            }
            XCTAssertEqual(version, 99)
        }
    }

    func testRejectsWrongSchemaVersion() throws {
        XCTAssertThrowsError(try StubPlugin.write(at: plugin(), manifest: ["schemaVersion": 0])) {
            guard case PluginManifestError.unsupportedSchemaVersion = $0 else {
                return XCTFail("expected unsupportedSchemaVersion, got \($0)")
            }
        }
    }

    func testRejectsBadIdentifier() throws {
        for (index, id) in ["UPPER", "nodots", "", "-leading"].enumerated() {
            XCTAssertThrowsError(try StubPlugin.write(at: plugin("bad-\(index)"), manifest: ["id": id])) {
                guard case PluginManifestError.invalidPluginID(let rejected) = $0 else {
                    return XCTFail("expected invalidPluginID for \(id), got \($0)")
                }
                XCTAssertEqual(rejected, id)
            }
        }
    }

    func testRejectsInvalidJSON() throws {
        let folder = plugin()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "not json".write(
            to: folder.appendingPathComponent(PluginManifest.fileName), atomically: true, encoding: .utf8
        )
        XCTAssertThrowsError(try PluginManifest.load(at: folder)) {
            guard case PluginManifestError.invalidJSON = $0 else {
                return XCTFail("expected invalidJSON, got \($0)")
            }
        }
        XCTAssertThrowsError(try PluginManifest.load(at: plugin("absent"))) {
            guard case PluginManifestError.unreadableManifest = $0 else {
                return XCTFail("expected unreadableManifest, got \($0)")
            }
        }
    }
}
