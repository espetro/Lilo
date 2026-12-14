import XCTest
@testable import PluginCore

// The bundled sidecars are JXA: their end-to-end contract tests run on macOS only.
#if os(macOS)

/// The bundled Memory plugin, run for real over stdio: explicit writes stay readable Markdown,
/// retrieval goes through L0 sidecars, and a committed journal becomes one stable session digest.
final class MemoryPluginTests: XCTestCase {
    private var root: URL!
    private var support: URL!
    private var session: PluginSession!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilo-memory-\(UUID().uuidString)", isDirectory: true)
        support = root.appendingPathComponent("support", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // #filePath: <repo>/Packages/LiloPluginKit/Tests/PluginCoreTests/<this file>
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("plugin", isDirectory: true)
        try FileManager.default.copyItem(at: repo.appendingPathComponent("Plugins/memory"), to: folder)
        let manifest = try PluginManifest.load(at: folder)
        XCTAssertEqual(manifest.capabilities.map(\.rawValue).sorted(), ["hooks:session", "memory:transcript"])
        XCTAssertEqual(manifest.contributes.skills, ["lilo-memory"])
        XCTAssertEqual(manifest.contributes.tools.map(\.name), ["memory_search", "memory_read", "memory_write"])
        XCTAssertEqual(manifest.contributes.tools.map(\.consentTier), [.read, .read, .reversibleWrite])

        let supportPath = support.path
        session = PluginSession(manifest: manifest, pluginRoot: folder, initializeParams: {
            ["supportDir": .string(supportPath)]
        })
        try await session.start()
    }

    override func tearDown() async throws {
        await session.stop()
        try? FileManager.default.removeItem(at: root)
    }

    private func call(_ name: String, arguments: [String: JSONValue] = [:]) async throws -> JSONValue {
        try await session.request("tools/call", params: ["name": .string(name), "arguments": .object(arguments)])
    }

    private func writeMemory(id: String? = nil, title: String, text: String, tags: [String] = []) async throws -> JSONValue {
        var arguments: [String: JSONValue] = [
            "title": .string(title),
            "text": .string(text),
            "tags": .array(tags.map { .string($0) })
        ]
        if let id { arguments["id"] = .string(id) }
        return try await call("memory_write", arguments: arguments)
    }

    func testWriteSearchAndReadRoundTripThroughMarkdownAndL0() async throws {
        let written = try await writeMemory(
            title: "User prefers concise answers",
            text: "The user prefers concise, direct answers with verification notes.",
            tags: ["preference", "communication"]
        )
        let id = try XCTUnwrap(written.objectValue?["id"]?.stringValue)
        XCTAssertEqual(written.objectValue?["source"], .string("agent"))

        let markdown = try String(contentsOf: support.appendingPathComponent("memories/\(id).md"), encoding: .utf8)
        XCTAssertTrue(markdown.contains("title: \"User prefers concise answers\""), markdown)
        XCTAssertTrue(markdown.contains("verification notes"), markdown)
        let l0 = try String(contentsOf: support.appendingPathComponent("memories/\(id).l0.md"), encoding: .utf8)
        XCTAssertTrue(l0.contains("Keywords:"), l0)
        XCTAssertLessThan(l0.count, markdown.count + 1000)

        let found = try await call("memory_search", arguments: ["query": .string("concise")])
        let first = try XCTUnwrap(found.objectValue?["memories"]?.arrayValue?.first?.objectValue)
        XCTAssertEqual(first["id"], .string(id))
        XCTAssertTrue(first["snippet"]?.stringValue?.contains("verification notes") == true)

        let read = try await call("memory_read", arguments: ["id": .string(id)])
        XCTAssertEqual(read.objectValue?["text"], .string("The user prefers concise, direct answers with verification notes."))
    }

    func testUpdatingAnExistingMemoryKeepsItsIdAndCreatedDate() async throws {
        let written = try await writeMemory(title: "Draft fact", text: "First version.")
        let id = try XCTUnwrap(written.objectValue?["id"]?.stringValue)
        let createdAt = try XCTUnwrap(written.objectValue?["createdAt"]?.stringValue)

        let updated = try await writeMemory(id: id, title: "Durable fact", text: "Second version.", tags: ["fact"])
        XCTAssertEqual(updated.objectValue?["id"], .string(id))
        XCTAssertEqual(updated.objectValue?["createdAt"], .string(createdAt))
        let read = try await call("memory_read", arguments: ["id": .string(id)])
        XCTAssertEqual(read.objectValue?["title"], .string("Durable fact"))
        XCTAssertEqual(read.objectValue?["text"], .string("Second version."))
    }

    func testACommittedJournalBecomesOneStableSessionDigest() async throws {
        let journal = root.appendingPathComponent("journal.json")
        try """
        {"log":[
          {"sessionUpdate":"lilo_user","text":"Remember that example.com deploys freeze on Fridays.","at":1},
          {"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"private chain of thought"}},
          {"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Noted: no Friday deploys for example.com."}},
          {"sessionUpdate":"lilo_turn_end","stopReason":"end_turn"}
        ],"checkpoints":[]}
        """.write(to: journal, atomically: true, encoding: .utf8)
        let conversationId = "4C2D2E91-8F72-4C0D-9F6B-3B82421F8BBA"
        await session.notify("session.commit", params: [
            "conversationId": .string(conversationId),
            "agentId": .string("scripted"),
            "sessionId": .string("session-1"),
            "entries": .number(4),
            "checkpoints": .number(0),
            "journal": .string(journal.path)
        ])

        // The sidecar handles input in order, so this search is also the barrier for the notification.
        let found = try await call("memory_search", arguments: ["query": .string("Friday deploys")])
        let first = try XCTUnwrap(found.objectValue?["memories"]?.arrayValue?.first?.objectValue)
        let id = "session-4c2d2e91-8f72-4c0d-9f6b-3b82421f8bba"
        XCTAssertEqual(first["id"], .string(id))
        XCTAssertEqual(first["source"], .string("session"))

        let markdown = try String(contentsOf: support.appendingPathComponent("memories/\(id).md"), encoding: .utf8)
        XCTAssertTrue(markdown.contains("example.com deploys freeze on Fridays"), markdown)
        XCTAssertTrue(markdown.contains("Noted: no Friday deploys"), markdown)
        XCTAssertFalse(markdown.contains("private chain of thought"), markdown)

        // A later commit rewrites the same digest rather than filling the store with duplicates.
        let before = try FileManager.default.contentsOfDirectory(atPath: support.appendingPathComponent("memories").path).count
        await session.notify("session.commit", params: [
            "conversationId": .string(conversationId), "agentId": .string("scripted"),
            "entries": .number(5), "checkpoints": .number(0), "journal": .string(journal.path)
        ])
        _ = try await call("memory_search", arguments: ["query": .string("Friday")])
        let after = try FileManager.default.contentsOfDirectory(atPath: support.appendingPathComponent("memories").path).count
        XCTAssertEqual(after, before)
    }

    func testACommitWithoutTheTranscriptGrantShapeIsIgnored() async throws {
        // The host withholds `journal` without memory:transcript; the plugin then has nothing to read.
        await session.notify("session.commit", params: [
            "conversationId": .string("4C2D2E91-8F72-4C0D-9F6B-3B82421F8BBA"),
            "agentId": .string("scripted"),
            "entries": .number(4)
        ])
        let found = try await call("memory_search", arguments: ["query": .string("")])
        XCTAssertEqual(found.objectValue?["memories"], .array([]))
    }
}

#endif
