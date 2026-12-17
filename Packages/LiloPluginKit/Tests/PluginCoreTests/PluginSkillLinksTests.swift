import XCTest
@testable import PluginCore

final class PluginSkillLinksTests: XCTestCase {
    private var root: URL!
    private var pluginFolder: URL!
    private var skillsRoot: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilo-plugin-skill-links-\(UUID().uuidString)", isDirectory: true)
        pluginFolder = root.appendingPathComponent("plugin", isDirectory: true)
        skillsRoot = root.appendingPathComponent("agent-skills", isDirectory: true)
        let source = pluginFolder.appendingPathComponent("skills/lilo-checks", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try "# Checks".write(to: source.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var manifest: PluginManifest {
        PluginManifest(
            schemaVersion: 1, protocolVersion: 1, id: "app.lilo.alpha", title: "Alpha", version: "1.0.0",
            entry: "bin/run", contributes: PluginManifest.Contributes(skills: ["lilo-checks"])
        )
    }

    private var links: PluginSkillLinks { PluginSkillLinks(root: skillsRoot) }
    private var link: URL { skillsRoot.appendingPathComponent("lilo-checks--alpha", isDirectory: true) }
    private var source: URL { pluginFolder.appendingPathComponent("skills/lilo-checks", isDirectory: true).standardizedFileURL }

    func testLinksAndUnlinksOnlyItsOwnSkill() throws {
        XCTAssertEqual(links.linkSkills(of: manifest, pluginFolder: pluginFolder), [])
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), source.path)
        XCTAssertEqual(links.conflicts(for: manifest, pluginFolder: pluginFolder), [])

        links.unlinkSkills(of: manifest, pluginFolder: pluginFolder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: link.path))
    }

    func testForeignSkillAtTheSameNameIsAConflictNotACasualty() throws {
        try FileManager.default.createDirectory(at: skillsRoot, withIntermediateDirectories: true)
        let foreign = root.appendingPathComponent("foreign-skill", isDirectory: true)
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: foreign)

        XCTAssertEqual(links.linkSkills(of: manifest, pluginFolder: pluginFolder), ["lilo-checks--alpha"])
        XCTAssertEqual(links.conflicts(for: manifest, pluginFolder: pluginFolder), ["lilo-checks--alpha"])
        links.unlinkSkills(of: manifest, pluginFolder: pluginFolder)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), foreign.path)
    }

    func testShortNameUsesTheLastReverseDNSComponent() {
        XCTAssertEqual(PluginSkillLinks.linkName(skill: "lilo-checks", pluginID: "com.example.my-plugin"), "lilo-checks--my-plugin")
    }
}
