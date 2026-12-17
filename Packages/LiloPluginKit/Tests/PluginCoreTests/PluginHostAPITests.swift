import XCTest
@testable import PluginCore
import TestingSupport

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    func record(_ url: URL) { lock.withLock { urls.append(url) } }
    var opened: [URL] { lock.withLock { urls } }

}

private final class PanelUpdates: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(plugin: String, panel: String, update: [String: JSONValue])] = []
    func record(_ plugin: String, _ panel: String, _ update: [String: JSONValue]) {
        lock.withLock { entries.append((plugin, panel, update)) }
    }
    var all: [(plugin: String, panel: String, update: [String: JSONValue])] { lock.withLock { entries } }
}

private final class Grants: @unchecked Sendable {
    private let lock = NSLock()
    private var set: Set<PluginCapability>
    init(_ set: Set<PluginCapability>) { self.set = set }
    func revoke(_ capability: PluginCapability) { lock.withLock { _ = set.remove(capability) } }
    var current: Set<PluginCapability> { lock.withLock { set } }
}

final class PluginHostAPITests: XCTestCase {
    private var support: URL!
    private let calls = Calls()

    override func setUpWithError() throws {
        support = FileManager.default.temporaryDirectory.appendingPathComponent("lilo-plugin-api-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: support)
    }

    private func api(_ grants: Grants) -> PluginHostAPI {
        let calls = calls
        return PluginHostAPI(
            pluginID: "app.lilo.test.stub", supportDirectory: support, secrets: InMemoryPluginSecretStore(),
            adapters: PluginHostAdapters(
                listTabs: { [PluginTab(id: "t1", url: "https://example.com/a", title: "A")] },
                openTab: { url in
                    calls.record(url)
                    return PluginTab(id: "t2", url: url.absoluteString, title: "")
                }
            ),
            granted: { grants.current }
        )
    }

    private func params(_ object: [String: JSONValue]) -> JSONValue { .object(object) }

    func testEveryHostMethodMapsToACapability() {
        let methods: [(String, PluginCapability)] = [
            ("settings.get", .settingsStore), ("secrets.set", .settingsStore), ("tabs.list", .tabsRead),
            ("tabs.open", .tabsOpen), ("files.read", .filesPluginDir), ("files.write", .filesPluginDir),
            ("files.list", .filesPluginDir), ("kv.get", .storageKV), ("kv.set", .storageKV), ("kv.delete", .storageKV),
            ("extensions.list", .extensionsRead)
        ]
        for (method, capability) in methods { XCTAssertEqual(PluginHostAPI.capability(for: method), capability, method) }
        XCTAssertNil(PluginHostAPI.capability(for: "mystery.call"))
    }

    func testUngrantedCapabilityIsRejectedAndNothingRuns() async {
        let api = api(Grants([.settingsStore]))
        for (method, body) in [
            ("tabs.list", [:]), ("tabs.open", ["url": JSONValue.string("https://example.com")]),
            ("files.write", ["path": .string("a"), "content": .string("x")]), ("files.list", [:]),
            ("kv.set", ["key": .string("a"), "value": .string("x")]), ("extensions.list", [:])
        ] {
            let result = await api.handle(method, params: params(body))
            XCTAssertEqual(result, .failure(.capabilityNotGranted), method)
        }
        XCTAssertTrue(calls.opened.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: support.path))
    }

    func testTabsListAndOpenReturnIDURLAndTitle() async throws {
        let api = api(Grants([.tabsRead, .tabsOpen]))
        let listed = try await api.handle("tabs.list", params: .null).get()
        XCTAssertEqual(listed, .object(["tabs": .array([.object([
            "id": .string("t1"), "url": .string("https://example.com/a"), "title": .string("A")
        ])])]))
        let opened = try await api.handle("tabs.open", params: params(["url": .string("https://example.com/b")])).get()
        XCTAssertEqual(opened, .object(["id": .string("t2"), "url": .string("https://example.com/b"), "title": .string("")]))
        XCTAssertEqual(calls.opened, [URL(string: "https://example.com/b")!])
    }

    func testTabsOpenOnlyTakesWebURLs() async {
        let api = api(Grants([.tabsOpen]))
        for url in ["file:///etc/passwd", "javascript:alert(1)", "lilo://settings", "not a url", "https://"] {
            let result = await api.handle("tabs.open", params: params(["url": .string(url)]))
            XCTAssertEqual(result, .failure(.invalidParams("tabs.open needs an http or https url")), url)
        }
        let missing = await api.handle("tabs.open", params: .null)
        XCTAssertEqual(missing, .failure(.invalidParams("tabs.open needs an http or https url")))
        XCTAssertTrue(calls.opened.isEmpty)
    }

    func testExtensionsListReturnsInventoryFactsOnly() async throws {
        let inventory = [PluginExtension(profileId: "profile-a", id: "ext-a", name: "Example Extension", version: "1.2", isEnabled: true)]
        let denied = PluginHostAPI(
            pluginID: "app.lilo.test.stub", supportDirectory: support, secrets: InMemoryPluginSecretStore(),
            adapters: PluginHostAdapters(listExtensions: { inventory }), granted: { [] }
        )
        let deniedResult = await denied.handle("extensions.list", params: .null)
        XCTAssertEqual(deniedResult, .failure(.capabilityNotGranted))

        let granted = PluginHostAPI(
            pluginID: "app.lilo.test.stub", supportDirectory: support, secrets: InMemoryPluginSecretStore(),
            adapters: PluginHostAdapters(listExtensions: { inventory }), granted: { [.extensionsRead] }
        )
        let listed = try await granted.handle("extensions.list", params: .null).get()
        XCTAssertEqual(listed, .object(["extensions": .array([.object([
            "profileId": .string("profile-a"), "id": .string("ext-a"), "name": .string("Example Extension"),
            "version": .string("1.2"), "isEnabled": .bool(true)
        ])])]))
    }

    func testFilesStayInTheSupportFolder() async throws {
        let api = api(Grants([.filesPluginDir]))
        _ = try await api.handle("files.write", params: params(["path": .string("state.json"), "content": .string("{}")])).get()
        let read = try await api.handle("files.read", params: params(["path": .string("state.json")])).get()
        XCTAssertEqual(read, .object(["content": .string("{}")]))
        let listed = try await api.handle("files.list", params: .null).get()
        XCTAssertEqual(listed, .object(["entries": .array([.object(["name": .string("state.json"), "isDirectory": .bool(false)])])]))
        let escape = await api.handle("files.read", params: params(["path": .string("../x")]))
        XCTAssertEqual(escape, .failure(.invalidParams("Path must stay inside the plugin's folder")))
        let missing = await api.handle("files.read", params: .null)
        XCTAssertEqual(missing, .failure(.invalidParams("Missing or invalid params for files.read")))
    }


    func testKeyValueStoragePersistsPerPluginAndDeletes() async throws {
        let value: JSONValue = .object(["items": .array([.string("one"), .number(2)]), "done": .bool(false)])
        let api = api(Grants([.storageKV]))
        _ = try await api.handle("kv.set", params: params(["key": .string("state"), "value": value])).get()
        let stored = try await api.handle("kv.get", params: params(["key": .string("state")])).get()
        XCTAssertEqual(stored, value)

        let reopened = self.api(Grants([.storageKV]))
        let persisted = try await reopened.handle("kv.get", params: params(["key": .string("state")])).get()
        XCTAssertEqual(persisted, value)
        XCTAssertTrue(FileManager.default.fileExists(atPath: support.appendingPathComponent("storage.json").path))

        _ = try await reopened.handle("kv.delete", params: params(["key": .string("state")])).get()
        let deleted = try await reopened.handle("kv.get", params: params(["key": .string("state")])).get()
        XCTAssertEqual(deleted, .null)
    }

    func testKeyValueStorageRejectsBadKeysAndCorruption() async throws {
        let api = api(Grants([.storageKV]))
        for key in ["", String(repeating: "x", count: 257)] {
            let result = await api.handle("kv.set", params: params(["key": .string(key), "value": .null]))
            XCTAssertEqual(result, .failure(.invalidParams("A storage key is 1 to 256 UTF-8 bytes")), key)
        }
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: support.appendingPathComponent("storage.json"))
        let result = await api.handle("kv.get", params: params(["key": .string("state")]))
        XCTAssertEqual(result, .failure(.invalidParams("The plugin key-value store is corrupt")))
    }

    func testRevokedGrantTakesEffectOnTheNextCallOverTheSession() async throws {
        let grants = Grants([.tabsRead])
        let api = api(grants)
        let transport = StubPluginTransport(onSend: StubPlugin.responder())
        let session = PluginSession(spawn: { transport }, clock: ManualClock())
        await session.set(onRequest: { method, params in await api.handle(method, params: params) }, onExit: {})
        try await session.start()

        func ask(_ id: Int) async throws -> [String: Any] {
            transport.emit(["jsonrpc": .string("2.0"), "id": .number(Double(id)), "method": .string("tabs.list")])
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                if let reply = transport.sent.compactMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
                    .first(where: { $0["id"] as? Int == id }) { return reply }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            XCTFail("no reply for \(id)")
            return [:]
        }

        let granted = try await ask(41)
        XCTAssertEqual(((granted["result"] as? [String: Any])?["tabs"] as? [[String: Any]])?.first?["id"] as? String, "t1")
        grants.revoke(.tabsRead)
        let revoked = try await ask(42)
        XCTAssertEqual((revoked["error"] as? [String: Any])?["code"] as? Int, PluginRequestError.capabilityNotGranted.code)
    }

    func testPanelUpdateRequiresTheGrantAndAValidCatalog() async throws {
        let updates = PanelUpdates()
        let deniedAPI = PluginHostAPI(
            pluginID: "app.lilo.test.stub", supportDirectory: support, secrets: InMemoryPluginSecretStore(),
            adapters: PluginHostAdapters(updatePanel: { plugin, panel, update in updates.record(plugin, panel, update) }),
            granted: { [] }
        )
        let view: JSONValue = .object([
            "root": .string("root"),
            "elements": .object([
                "root": .object(["type": .string("text"), "props": .object(["text": .string("Open tasks")])])
            ])
        ])
        let denied = await deniedAPI.handle("panel.update", params: params(["panel": .string("tasks"), "view": view]))
        XCTAssertEqual(denied, .failure(.capabilityNotGranted))

        let grantedAPI = PluginHostAPI(
            pluginID: "app.lilo.test.stub", supportDirectory: support, secrets: InMemoryPluginSecretStore(),
            adapters: PluginHostAdapters(updatePanel: { plugin, panel, update in updates.record(plugin, panel, update) }),
            granted: { [.panelNotch] }
        )
        let invalidView: JSONValue = .object(["type": .string("html")])
        let invalid = await grantedAPI.handle("panel.update", params: params(["panel": .string("tasks"), "view": invalidView]))
        XCTAssertEqual(invalid, .failure(.invalidParams("Missing or invalid params for panel.update")))
        let empty = await grantedAPI.handle("panel.update", params: params(["panel": .string("tasks")]))
        XCTAssertEqual(empty, .failure(.invalidParams("Missing or invalid params for panel.update")))
        let updated = await grantedAPI.handle("panel.update", params: params([
            "panel": .string("tasks"), "view": view, "badge": .string("3")
        ]))
        XCTAssertEqual(updated, .success(.null))
        let recorded = updates.all
        XCTAssertEqual(recorded.count, 1)
        XCTAssertEqual(recorded[0].plugin, "app.lilo.test.stub")
        XCTAssertEqual(recorded[0].panel, "tasks")
        XCTAssertEqual(recorded[0].update["badge"], .string("3"))
    }


}
