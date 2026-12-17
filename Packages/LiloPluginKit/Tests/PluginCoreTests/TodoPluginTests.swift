import XCTest
@testable import PluginCore

// The bundled sidecars are JXA: their end-to-end contract tests run on macOS only.
#if os(macOS)

/// The bundled Tasks plugin, run for real over stdio against a scripted host: its CRUD tools
/// persist through storage:kv and every mutation pushes the notch badge and declarative view.
final class TodoPluginTests: XCTestCase {
    private var root: URL!
    private var host: TodoScriptedHost!
    private var session: PluginSession!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilo-todo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // #filePath: <repo>/Packages/LiloPluginKit/Tests/PluginCoreTests/<this file>
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("plugin", isDirectory: true)
        try FileManager.default.copyItem(at: repo.appendingPathComponent("Plugins/todo"), to: folder)
        let manifest = try PluginManifest.load(at: folder)
        XCTAssertEqual(manifest.capabilities.map(\.rawValue).sorted(), ["panel:notch", "storage:kv"])
        XCTAssertEqual(manifest.contributes.panels["tasks"]?.title, "Tasks")
        XCTAssertEqual(manifest.contributes.tools.map(\.name), ["todo_list", "todo_add", "todo_update", "todo_complete"])
        XCTAssertEqual(manifest.contributes.tools.map(\.consentTier), [.read, .reversibleWrite, .reversibleWrite, .reversibleWrite])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("panels/tasks.json").path))

        host = TodoScriptedHost()
        session = PluginSession(manifest: manifest, pluginRoot: folder)
        await session.set(onRequest: { [host] method, params in await host!.answer(method, params) }, onExit: {})
        try await session.start()
    }

    override func tearDown() async throws {
        await session.stop()
        try? FileManager.default.removeItem(at: root)
    }

    private func call(_ name: String, arguments: [String: JSONValue] = [:]) async throws -> JSONValue {
        try await session.request("tools/call", params: ["name": .string(name), "arguments": .object(arguments)])
    }

    /// The sidecar handles messages in order, so answering an unknown method means every earlier
    /// notification has been handled.
    private func settle() async {
        _ = try? await session.request("barrier")
    }

    private func itemID(_ result: JSONValue) throws -> String {
        try XCTUnwrap(result.objectValue?["id"]?.stringValue, "no item id")
    }

    func testInitializeOffersTheFourTodoTools() async throws {
        // `start` already performed the handshake; a second tools call proves the sidecar is live.
        let list = try await call("todo_list")
        XCTAssertEqual(list.objectValue?["items"], .array([]))
    }

    func testAddPersistsThroughKVAndPushesBadgeAndCatalogView() async throws {
        let added = try await call("todo_add", arguments: ["title": .string("Ship panels")])
        let id = try itemID(added)
        XCTAssertEqual(added.objectValue?["title"], .string("Ship panels"))
        XCTAssertEqual(added.objectValue?["done"], .bool(false))

        let stored = await host.storage["todos"]
        XCTAssertEqual(stored?.objectValue?["items"]?.arrayValue?.count, 1)
        let update = await host.latestPanelUpdate
        XCTAssertEqual(update?["badge"], .string("1"))
        let pushedView = try XCTUnwrap(update?["view"])
        XCTAssertTrue(PluginCatalog.isValid(pushedView), "pushed view must be a valid flat spec: \(pushedView)")
        let text = try XCTUnwrap(update?.debugDescription)
        XCTAssertTrue(text.contains("Ship panels"), text)
        XCTAssertTrue(text.contains("Add a task"), text)

        let list = try await call("todo_list")
        XCTAssertEqual(list.objectValue?["items"]?.arrayValue?.first?.objectValue?["id"], .string(id))
    }

    func testUpdateAndCompleteMutateTheSharedList() async throws {
        let id = try itemID(try await call("todo_add", arguments: ["title": .string("Draft")]))
        let renamed = try await call("todo_update", arguments: ["id": .string(id), "title": .string("Draft the release")])
        XCTAssertEqual(renamed.objectValue?["title"], .string("Draft the release"))
        XCTAssertEqual(renamed.objectValue?["done"], .bool(false))

        let completed = try await call("todo_complete", arguments: ["id": .string(id)])
        XCTAssertEqual(completed.objectValue?["done"], .bool(true))
        let update = await host.latestPanelUpdate
        XCTAssertEqual(update?["badge"], .null)
    }

    func testPanelActionsAddAndToggleWithoutAToolCall() async throws {
        await session.notify("panel.action", params: [
            "panel": .string("tasks"), "action": .string("add"), "values": .object(["task": .string("From chrome")])
        ])
        await settle()
        var list = try await call("todo_list")
        let item = try XCTUnwrap(list.objectValue?["items"]?.arrayValue?.first?.objectValue)
        XCTAssertEqual(item["title"], .string("From chrome"))

        let id = try XCTUnwrap(item["id"]?.stringValue)
        await session.notify("panel.action", params: [
            "panel": .string("tasks"), "action": .string("toggle:\(id)"), "values": .object([:])
        ])
        await settle()
        list = try await call("todo_list")
        XCTAssertEqual(list.objectValue?["items"]?.arrayValue?.first?.objectValue?["done"], .bool(true))
    }

    func testOpeningThePanelOnlySyncsTheCurrentState() async throws {
        _ = try await call("todo_add", arguments: ["title": .string("Already there")])
        let before = await host.calls.count
        await session.notify("panel.opened", params: ["panel": .string("tasks")])
        await settle()
        let calls = await host.calls
        XCTAssertEqual(calls.count, before + 2) // kv.get + panel.update
        XCTAssertEqual(calls.suffix(2).map(\.method), ["kv.get", "panel.update"])
    }
}

/// The host side of the plugin RPC: records calls, owns the key-value data and accepts panel patches.
actor TodoScriptedHost {
    struct Call { let method: String; let params: [String: JSONValue] }
    private(set) var calls: [Call] = []
    private(set) var storage: [String: JSONValue] = [:]
    private(set) var latestPanelUpdate: [String: JSONValue]?

    func answer(_ method: String, _ params: JSONValue) -> Result<JSONValue, PluginRequestError> {
        var object: [String: JSONValue] = [:]
        if case .object(let fields) = params { object = fields }
        calls.append(Call(method: method, params: object))
        switch method {
        case "kv.get":
            guard let key = object["key"]?.stringValue else { return .failure(.invalidParams("missing field")) }
            return .success(storage[key] ?? .null)
        case "kv.set":
            guard let key = object["key"]?.stringValue, let value = object["value"] else { return .failure(.invalidParams("missing field")) }
            storage[key] = value
            return .success(.null)
        case "kv.delete":
            guard let key = object["key"]?.stringValue else { return .failure(.invalidParams("missing field")) }
            storage.removeValue(forKey: key)
            return .success(.null)
        case "panel.update":
            latestPanelUpdate = object
            return .success(.null)
        default:
            return .failure(.methodNotFound)
        }
    }
}

#endif
