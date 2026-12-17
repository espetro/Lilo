import XCTest
@testable import Lilo
import PluginCore
import TestingSupport

@MainActor
final class PluginHostTests: XCTestCase {
    private var root: URL!
    private var database: TemporaryProfileDatabase?
    /// `PluginHost`'s reference is `weak` (the app's store lives on the context); tests retain it here.
    private var store: SettingsStore?
    private var userRoot: URL { root.appendingPathComponent("user", isDirectory: true) }
    private var bundledRoot: URL { root.appendingPathComponent("bundled", isDirectory: true) }
    private var supportRoot: URL { root.appendingPathComponent("support", isDirectory: true) }
    private var skillsRoot: URL { root.appendingPathComponent("agent-skills", isDirectory: true) }

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilo-plugin-host-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: userRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundledRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        store = nil
        database = nil
        super.tearDown()
    }

    private func makeHost(
        scheduler: any PluginScheduler = RecordingPluginScheduler()
    ) throws -> (PluginHost, SettingsStore, InMemoryPluginSecretStore) {
        let database = try TemporaryProfileDatabase(schema: .global)
        self.database = database
        let store = SettingsStore(dbPool: database.pool)
        self.store = store
        let secrets = InMemoryPluginSecretStore()
        let host = PluginHost(
            settingsStore: store,
            registry: PluginRegistry(userRoot: userRoot, bundledRoot: bundledRoot, supportRoot: supportRoot),
            secrets: secrets,
            installer: PluginInstaller(userRoot: userRoot),
            makeScheduler: { _ in scheduler },
            skillLinks: PluginSkillLinks(root: skillsRoot)
        )
        return (host, store, secrets)
    }

    func testRefreshBuildsRowsForValidAndRejectedPlugins() async throws {
        try StubPlugin.write(at: userRoot.appendingPathComponent("stub"), manifest: [
            "contributes": ["settings": [
                ["name": "mode", "type": "dropdown", "title": "Mode", "options": ["a", "b"], "default": "a"]
            ]]
        ])
        let bad = bundledRoot.appendingPathComponent("bad")
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try "{".write(to: bad.appendingPathComponent("lilo-plugin.json"), atomically: true, encoding: .utf8)

        let (host, _, _) = try makeHost()
        await host.refresh()
        let rows = await host.pluginRows()
        XCTAssertEqual(rows.count, 2)

        let stub = try XCTUnwrap(rows.first { $0["id"] as? String == "app.lilo.test.stub" })
        XCTAssertEqual(stub["title"] as? String, "Stub Plugin")
        XCTAssertEqual(stub["enabled"] as? Bool, false)
        XCTAssertEqual(stub["running"] as? Bool, false)
        XCTAssertEqual(stub["capabilities"] as? [String], ["settings:store"])
        // Installed is not approved: nothing is granted until the first enable sheet runs.
        XCTAssertEqual(stub["grantedCapabilities"] as? [String], [])
        XCTAssertEqual(stub["supportDir"] as? String, supportRoot.appendingPathComponent("app.lilo.test.stub").path)
        XCTAssertEqual(stub["bundled"] as? Bool, false)
        XCTAssertEqual(stub["approved"] as? Bool, false)
        XCTAssertEqual(stub["entry"] as? String, "bin/stub.sh")
        XCTAssertEqual(stub["entryKind"] as? String, "script")
        XCTAssertNil(stub["rejectionReason"])
        let specs = try XCTUnwrap(stub["settings"] as? [[String: Any]])
        XCTAssertEqual(specs.first?["type"] as? String, "dropdown")
        XCTAssertEqual(specs.first?["options"] as? [String], ["a", "b"])
        // Unset non-password settings report nothing; defaults come from the spec.
        XCTAssertEqual((stub["settingValues"] as? [String: Any])?.isEmpty, true)

        let rejected = try XCTUnwrap(rows.first { $0["id"] as? String == "bad" })
        XCTAssertNotNil(rejected["rejectionReason"])
        XCTAssertEqual(rejected["capabilities"] as? [String], [])
    }


    func testFirstEnableWritesTheGrantBaselineEvenWithNoCapabilities() async throws {
        try StubPlugin.write(at: userRoot.appendingPathComponent("stub"), manifest: ["capabilities": []])
        let (host, store, _) = try makeHost()
        await host.refresh()
        let id = "app.lilo.test.stub"
        XCTAssertNil(store.pluginCapabilityGrants[id])
        let initialRows = await host.pluginRows()
        XCTAssertEqual(initialRows.first?["approved"] as? Bool, false)

        host.setEnabled(true, for: id)
        XCTAssertEqual(store.pluginCapabilityGrants[id], [])
        let rows = await host.pluginRows()
        XCTAssertEqual(rows.first?["enabled"] as? Bool, true)
        XCTAssertEqual(rows.first?["approved"] as? Bool, true)
    }


    func testEnablingLinksSkillsAndDisablingRemovesOnlyThePluginLinks() async throws {
        let folder = userRoot.appendingPathComponent("stub")
        let document = folder.appendingPathComponent("skills/lilo-checks/SKILL.md")
        try FileManager.default.createDirectory(at: document.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Checks".write(to: document, atomically: true, encoding: .utf8)
        try StubPlugin.write(at: folder, manifest: ["contributes": ["skills": ["lilo-checks"]]])
        let (host, _, _) = try makeHost()
        await host.refresh()
        let id = "app.lilo.test.stub"
        let link = skillsRoot.appendingPathComponent("lilo-checks--stub", isDirectory: true)

        host.setEnabled(true, for: id)
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: link.path),
            folder.appendingPathComponent("skills/lilo-checks", isDirectory: true).standardizedFileURL.path
        )
        var rows = await host.pluginRows()
        XCTAssertEqual(rows.first?["skills"] as? [String], ["lilo-checks"])
        XCTAssertEqual(rows.first?["skillConflicts"] as? [String], [])

        host.setEnabled(false, for: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: link.path))

        // A foreign entry at the namespaced path is reported and survives both transitions.
        let foreign = root.appendingPathComponent("foreign", isDirectory: true)
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: skillsRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: foreign)
        host.setEnabled(true, for: id)
        rows = await host.pluginRows()
        XCTAssertEqual(rows.first?["skillConflicts"] as? [String], ["lilo-checks--stub"])
        host.setEnabled(false, for: id)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), foreign.path)
    }

    func testInstallUnpackedLandsDisabledAndReloadDropsTheSession() async throws {
        let external = root.appendingPathComponent("external", isDirectory: true)
        try StubPlugin.write(at: external)
        let (host, _, _) = try makeHost()

        let install = await host.installUnpacked(from: external)
        guard case .success(let id) = install else { return XCTFail("install failed: \(install)") }
        XCTAssertEqual(id, "app.lilo.test.stub")
        let installedRows = await host.pluginRows()
        let installed = try XCTUnwrap(installedRows.first)
        XCTAssertEqual(installed["enabled"] as? Bool, false)
        XCTAssertEqual(installed["approved"] as? Bool, false)
        XCTAssertEqual(installed["bundled"] as? Bool, false)

        host.setEnabled(true, for: id)
        let first = await host.session(for: id)
        await host.reload(id: id)
        let second = await host.session(for: id)
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        XCTAssertTrue(first !== second)
    }

    func testEnableAndGrantsPersistThroughTheSettingsStore() async throws {
        try StubPlugin.write(at: userRoot.appendingPathComponent("stub"), manifest: [
            "capabilities": ["settings:store", "tabs:read"]
        ])
        let (host, store, _) = try makeHost()
        await host.refresh()

        host.setEnabled(true, for: "app.lilo.test.stub")
        XCTAssertEqual(store.enabledPluginIDs, ["app.lilo.test.stub"])

        // Revoking persists the smaller grant set; the declared capabilities stay listed.
        host.setCapability("tabs:read", granted: false, for: "app.lilo.test.stub")
        XCTAssertEqual(store.pluginCapabilityGrants["app.lilo.test.stub"], ["settings:store"])
        let rows = await host.pluginRows()
        let stub = try XCTUnwrap(rows.first)
        XCTAssertEqual(stub["grantedCapabilities"] as? [String], ["settings:store"])
        XCTAssertEqual(stub["capabilities"] as? [String], ["settings:store", "tabs:read"])

        // A second host on the same store sees the persisted state.
        let (other, _, _) = {
            let secrets = InMemoryPluginSecretStore()
            let host = PluginHost(
                settingsStore: store,
                registry: PluginRegistry(userRoot: userRoot, bundledRoot: bundledRoot, supportRoot: supportRoot),
                secrets: secrets,
                installer: PluginInstaller(userRoot: userRoot),
                skillLinks: PluginSkillLinks(root: skillsRoot)
            )
            return (host, store, secrets)
        }()
        await other.refresh()
        let otherRows = await other.pluginRows()
        XCTAssertEqual(otherRows.first?["enabled"] as? Bool, true)
        XCTAssertEqual(otherRows.first?["grantedCapabilities"] as? [String], ["settings:store"])
    }

    func testSettingValuesPersistAndPasswordsGoToSecrets() async throws {
        try StubPlugin.write(at: userRoot.appendingPathComponent("stub"), manifest: [
            "contributes": ["settings": [
                ["name": "mode", "type": "text", "title": "Mode"],
                ["name": "apiKey", "type": "password", "title": "API key"]
            ]]
        ])
        let (host, store, secrets) = try makeHost()
        await host.refresh()

        host.setSetting(name: "mode", value: .string("fast"), for: "app.lilo.test.stub")
        XCTAssertEqual(store.pluginSettingValues["app.lilo.test.stub"]?["mode"], .string("fast"))

        // Password settings land in the secret store, never the settings table.
        host.setSetting(name: "apiKey", value: .string("s3cret"), for: "app.lilo.test.stub")
        XCTAssertNil(store.pluginSettingValues["app.lilo.test.stub"]?["apiKey"])
        XCTAssertEqual(try secrets.secret(for: "app.lilo.test.stub", name: "apiKey"), "s3cret")

        let rows = await host.pluginRows()
        let values = try XCTUnwrap(rows.first?["settingValues"] as? [String: Any])
        XCTAssertEqual(values["mode"] as? String, "fast")
        // The panel sees only that a secret exists.
        XCTAssertEqual(values["apiKey"] as? String, "********")
    }

    func testSessionIsCreatedOnlyForEnabledValidPlugins() async throws {
        try StubPlugin.write(at: userRoot.appendingPathComponent("stub"))
        let (host, _, _) = try makeHost()
        await host.refresh()

        // Disabled: no session.
        let missing = await host.session(for: "app.lilo.test.stub")
        XCTAssertNil(missing)

        host.setEnabled(true, for: "app.lilo.test.stub")
        let session = await host.session(for: "app.lilo.test.stub")
        XCTAssertNotNil(session)
        // Lazy: the session object is not a process.
        let running = await session?.isRunning ?? true
        XCTAssertFalse(running)

        host.setEnabled(false, for: "app.lilo.test.stub")
        let dropped = await host.session(for: "app.lilo.test.stub")
        XCTAssertNil(dropped)
    }

    func testRefreshDropsSessionWhoseFolderChanged() async throws {
        let folder = userRoot.appendingPathComponent("stub")
        try StubPlugin.write(at: folder)
        let (host, _, _) = try makeHost()
        await host.refresh()
        host.setEnabled(true, for: "app.lilo.test.stub")
        let first = await host.session(for: "app.lilo.test.stub")

        // Rewrite the manifest: the session for the old manifest drops on the next rescan.
        try StubPlugin.write(at: folder, manifest: ["version": "2.0.0"])
        await host.refresh()
        let second = await host.session(for: "app.lilo.test.stub")
        XCTAssertNotNil(second)
        XCTAssertTrue(first !== second)
    }

    func testHostAPIGatesOnLiveGrantsAndRoutesSettingsAndFiles() async throws {
        try StubPlugin.write(at: userRoot.appendingPathComponent("stub"), manifest: [
            "capabilities": ["settings:store", "files:plugin-dir", "tabs:read", "tabs:open"]
        ])
        let (host, store, _) = try makeHost()
        await host.refresh()
        let record = try XCTUnwrap(host.record(id: "app.lilo.test.stub"))
        let api = host.hostAPI(for: record)

        let set = await api.handle("settings.set", params: .object(["name": .string("mode"), "value": .string("fast")]))
        XCTAssertEqual(set, .success(.null))
        XCTAssertEqual(store.pluginSettingValues["app.lilo.test.stub"]?["mode"], .string("fast"))

        // Files land in the plugin's support folder, nowhere else.
        let write = await api.handle("files.write", params: .object(["path": .string("state.json"), "content": .string("{}")]))
        XCTAssertEqual(write, .success(.null))
        XCTAssertEqual(
            try String(contentsOf: supportRoot.appendingPathComponent("app.lilo.test.stub/state.json"), encoding: .utf8), "{}"
        )

        // With no window the tab adapter answers an empty list and cannot open.
        let list = await api.handle("tabs.list", params: .null)
        XCTAssertEqual(list, .success(.object(["tabs": .array([])])))
        let open = await api.handle("tabs.open", params: .object(["url": .string("https://example.com")]))
        XCTAssertEqual(open, .failure(PluginRequestError(code: -32002, message: "No window can open the tab")))

        // A revoke applies to the api already handed to a running session.
        host.setCapability("tabs:read", granted: false, for: "app.lilo.test.stub")
        host.setCapability("files:plugin-dir", granted: false, for: "app.lilo.test.stub")
        let revokedTabs = await api.handle("tabs.list", params: .null)
        XCTAssertEqual(revokedTabs, .failure(.capabilityNotGranted))
        let revokedFiles = await api.handle("files.read", params: .object(["path": .string("state.json")]))
        XCTAssertEqual(revokedFiles, .failure(.capabilityNotGranted))
        let settings = await api.handle("settings.get", params: .null)
        XCTAssertEqual(settings, .success(.object(["mode": .string("fast")])))
    }


    // MARK: - panel:notch panels

    private func writePanelStub() throws {
        let folder = userRoot.appendingPathComponent("stub")
        let panels = folder.appendingPathComponent("panels", isDirectory: true)
        try FileManager.default.createDirectory(at: panels, withIntermediateDirectories: true)
        try #"{"root":"root","elements":{"root":{"type":"text","props":{"text":"Static tasks"}}}}"#.write(to: panels.appendingPathComponent("tasks.json"), atomically: true, encoding: .utf8)
        try StubPlugin.write(at: folder, manifest: [
            "capabilities": ["panel:notch"],
            "contributes": ["panels": ["tasks": ["title": "Tasks"]]]
        ])
    }

    private func panelTextSpec(_ text: String) -> JSONValue {
        .object([
            "root": .string("root"),
            "elements": .object([
                "root": .object(["type": .string("text"), "props": .object(["text": .string(text)])])
            ])
        ])
    }

    private func panelText(_ row: [String: Any]) -> String? {
        let view = row["view"] as? [String: Any]
        let root = (view?["elements"] as? [String: Any])?[view?["root"] as? String ?? ""]
        return ((root as? [String: Any])?["props"] as? [String: Any])?["text"] as? String
    }

    func testPanelRowsUseTheStaticViewThenThePluginLivePatch() async throws {
        try writePanelStub()
        let (host, _, _) = try makeHost()
        await host.refresh()
        host.setEnabled(true, for: "app.lilo.test.stub")

        var rows = host.pluginPanelRows()
        var row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row["id"] as? String, "app.lilo.test.stub/tasks")
        XCTAssertEqual(row["title"] as? String, "Tasks")
        XCTAssertEqual(row["slot"] as? String, "footer")
        XCTAssertEqual(row["open"] as? Bool, false)
        XCTAssertEqual(panelText(row), "Static tasks")
        XCTAssertNil(row["badge"])

        let api = try api(for: host)
        let update = await api.handle("panel.update", params: .object([
            "panel": .string("tasks"),
            "badge": .string("2"),
            "title": .string("Tasks today"),
            "view": panelTextSpec("Two left")
        ]))
        XCTAssertEqual(update, .success(.null))

        rows = host.pluginPanelRows()
        row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row["title"] as? String, "Tasks today")
        XCTAssertEqual(row["badge"] as? String, "2")
        XCTAssertEqual(panelText(row), "Two left")
    }

    func testPanelSlotAndOpenStatePersistWhileUndeclaredPanelsCannotAppear() async throws {
        try writePanelStub()
        let (host, store, _) = try makeHost()
        await host.refresh()
        host.setEnabled(true, for: "app.lilo.test.stub")

        host.setPanelState(open: nil, slot: "sidebar-left", pluginID: "app.lilo.test.stub", panelID: "tasks")
        XCTAssertEqual(store.pluginPanelStates["app.lilo.test.stub/tasks"]?["slot"], "sidebar-left")
        XCTAssertEqual(host.pluginPanelRows().first?["slot"] as? String, "sidebar-left")

        // An undeclared panel is ignored even when the plugin was granted panel:notch.
        let api = try api(for: host)
        _ = await api.handle("panel.update", params: .object([
            "panel": .string("spy"),
            "view": panelTextSpec("not declared")
        ]))
        XCTAssertFalse(host.pluginPanelRows().contains { ($0["panelID"] as? String) == "spy" })

        // Invalid slots never persist; the safe footer default remains.
        host.setPanelState(open: nil, slot: "overlay-everything", pluginID: "app.lilo.test.stub", panelID: "tasks")
        XCTAssertEqual(store.pluginPanelStates["app.lilo.test.stub/tasks"]?["slot"], "sidebar-left")
    }

    func testEnableDisableAndPanelStateFireOnPanelsChangedSoEveryWindowRepublishes() async throws {
        try writePanelStub()
        let (host, _, _) = try makeHost()
        await host.refresh()
        var fires = 0
        host.onPanelsChanged = { fires += 1 }

        // Enabling is what makes the row exist: the chrome learns it only through this callback,
        // since its store asks once at startup and never re-asks.
        host.setEnabled(true, for: "app.lilo.test.stub")
        XCTAssertEqual(fires, 1)

        // Open and slot state is user-owned and shared by every window, not just the one that set it.
        host.setPanelState(open: true, slot: nil, pluginID: "app.lilo.test.stub", panelID: "tasks")
        XCTAssertEqual(fires, 2)
        host.setPanelState(open: nil, slot: "sidebar-left", pluginID: "app.lilo.test.stub", panelID: "tasks")
        XCTAssertEqual(fires, 3)

        host.setEnabled(false, for: "app.lilo.test.stub")
        XCTAssertEqual(fires, 4)
    }

    func testARescanThatChangesPluginsFiresOnPanelsChanged() async throws {
        let (host, _, _) = try makeHost()
        await host.refresh()
        var fires = 0
        host.onPanelsChanged = { fires += 1 }

        // An unchanged scan republishes nothing: the chrome already has the rows.
        await host.refresh()
        XCTAssertEqual(fires, 0)

        // A plugin appearing or vanishing changes what panels exist even with nothing enabled.
        try writePanelStub()
        await host.refresh()
        XCTAssertEqual(fires, 1)
    }

    func testTabAdapterMapsATabToIDURLAndTitle() {
        let tab = Tab(id: UUID(), url: URL(string: "https://example.com/a"), title: "Example")
        XCTAssertEqual(
            PluginTabsAdapter.plugin(tab),
            PluginTab(id: tab.id.uuidString, url: "https://example.com/a", title: "Example")
        )
        XCTAssertEqual(PluginTabsAdapter.plugin(Tab(url: nil, title: "")).url, "")
    }

    // MARK: - schedule capability

    private func scheduledStub(capabilities: [String] = ["settings:store", "schedule"]) throws {
        try StubPlugin.write(at: userRoot.appendingPathComponent("stub"), manifest: ["capabilities": capabilities])
    }

    private func api(for host: PluginHost, id: String = "app.lilo.test.stub") throws -> PluginHostAPI {
        try host.hostAPI(for: XCTUnwrap(host.record(id: id)))
    }

    func testScheduleRequestsReachTheSchedulerOnlyWithTheGrant() async throws {
        try scheduledStub()
        let scheduler = RecordingPluginScheduler()
        let (host, _, _) = try makeHost(scheduler: scheduler)
        await host.refresh()
        host.setEnabled(true, for: "app.lilo.test.stub")
        await host.refresh()
        let api = try api(for: host)

        let set = await api.handle("schedule.set", params: .object(["id": .string("job"), "delay": .number(90)]))
        XCTAssertEqual(set, .success(.null))
        XCTAssertEqual(scheduler.delays["job"], 90)

        let cancel = await api.handle("schedule.cancel", params: .object(["id": .string("job")]))
        XCTAssertEqual(cancel, .success(.null))
        XCTAssertEqual(scheduler.cancelled, ["job"])

        host.setCapability("schedule", granted: false, for: "app.lilo.test.stub")
        let denied = await api.handle("schedule.set", params: .object(["id": .string("x"), "delay": .number(1)]))
        XCTAssertEqual(denied, .failure(.capabilityNotGranted))
        XCTAssertNil(scheduler.delays["x"])
    }

    func testUnknownMethodsAnswerMethodNotFound() async throws {
        try scheduledStub(capabilities: ["tabs:open"])
        let (host, _, _) = try makeHost()
        await host.refresh()
        host.setEnabled(true, for: "app.lilo.test.stub")
        let api = try api(for: host)

        let unknown = await api.handle("tabs.close", params: .object([:]))
        XCTAssertEqual(unknown, .failure(.methodNotFound))

        host.setCapability("tabs:open", granted: false, for: "app.lilo.test.stub")
        let denied = await api.handle("tabs.open", params: .object(["url": .string("https://example.com")]))
        XCTAssertEqual(denied, .failure(.capabilityNotGranted))
    }

    func testAFireIsDeliveredToTheSidecarAsANotification() async throws {
        let folder = userRoot.appendingPathComponent("stub")
        try scheduledStub()
        // A sidecar that logs every line it receives, so delivery is observable.
        let script = folder.appendingPathComponent("bin/stub.sh")
        try """
        #!/bin/sh
        while IFS= read -r line; do
            printf '%s\\n' "$line" >> "$(dirname "$0")/../received.log"
            case "$line" in *'"method":"initialize"'*)
                id=$(printf '%s' "$line" | sed -n 's/.*"id":\\([0-9][0-9]*\\).*/\\1/p')
                printf '%s\\n' "{\\"jsonrpc\\":\\"2.0\\",\\"id\\":$id,\\"result\\":{\\"protocolVersion\\":1,\\"tools\\":[]}}" ;;
            esac
        done
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let scheduler = RecordingPluginScheduler()
        let (host, _, _) = try makeHost(scheduler: scheduler)
        await host.refresh()
        host.setEnabled(true, for: "app.lilo.test.stub")
        _ = try await api(for: host).handle("schedule.set", params: .object(["id": .string("job"), "delay": .number(5)]))

        scheduler.fire("job")
        let log = folder.appendingPathComponent("received.log")
        var received = ""
        for _ in 0..<100 {
            received = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            if received.contains("schedule.fire") { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(received.contains("\"method\":\"schedule.fire\""), received)
        XCTAssertTrue(received.contains("\"id\":\"job\""), received)
        XCTAssertTrue(received.contains("supportDir"), received)
        await host.stop(id: "app.lilo.test.stub")
    }

    func testBundledTranscriptGrantIsExplicitUntilTheFirstEnable() async throws {
        try StubPlugin.write(at: bundledRoot.appendingPathComponent("stub"), manifest: [
            "capabilities": ["hooks:session", "memory:transcript"]
        ])
        let (host, _, _) = try makeHost()
        await host.refresh()

        let rows = await host.pluginRows()
        var row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row["approved"] as? Bool, true)
        XCTAssertEqual(row["grantedCapabilities"] as? [String], ["hooks:session"])

        host.setEnabled(true, for: "app.lilo.test.stub")
        let enabledRows = await host.pluginRows()
        row = try XCTUnwrap(enabledRows.first)
        XCTAssertEqual(row["grantedCapabilities"] as? [String], ["hooks:session", "memory:transcript"])
    }

    func testRowsReportMeasuredCostAndLastUse() async throws {
        let folder = userRoot.appendingPathComponent("stub")
        let panel = folder.appendingPathComponent("panels/tasks.json")
        try FileManager.default.createDirectory(at: panel.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"root":"root","elements":{"root":{"type":"text","props":{"text":"Open tasks"}}}}"#.write(to: panel, atomically: true, encoding: .utf8)
        try StubPlugin.write(at: folder, manifest: [
            "capabilities": ["panel:notch"],
            "contributes": [
                "tools": [[
                    "name": "stub_ping", "description": "Stub tool",
                    "inputSchema": ["type": "object"], "consent": "read"
                ]],
                "panels": ["tasks": ["title": "Tasks"]]
            ]
        ])
        let (host, store, _) = try makeHost()
        await host.refresh()

        let rows = await host.pluginRows()
        let row = try XCTUnwrap(rows.first)
        XCTAssertGreaterThan(row["toolSchemaBytes"] as? Int ?? 0, 100)
        XCTAssertGreaterThan(row["firstFrameBytes"] as? Int ?? 0, 20)
        XCTAssertEqual(row["lastUsedAt"] as? TimeInterval ?? 0, 0)

        host.noteUsed("app.lilo.test.stub")
        let usedRows = await host.pluginRows()
        let lastUsed = try XCTUnwrap(usedRows.first?["lastUsedAt"] as? TimeInterval)
        XCTAssertGreaterThan(lastUsed, 0)
        XCTAssertEqual(store.pluginUseDates["app.lilo.test.stub"], lastUsed)
    }

    // MARK: - hooks:session

    private func writeHookStub(id: String, folderName: String, capabilities: [String]) throws -> URL {
        let folder = userRoot.appendingPathComponent(folderName, isDirectory: true)
        try StubPlugin.write(at: folder, manifest: ["id": id, "capabilities": capabilities])
        let script = folder.appendingPathComponent("bin/stub.sh")
        try #"""
        #!/bin/sh
        while IFS= read -r line; do
            printf '%s\n' "$line" >> "$(dirname "$0")/../received.log"
            method=$(printf '%s' "$line" | sed -n 's/.*"method":"\([^"]*\)".*/\1/p')
            id=$(printf '%s' "$line" | sed -n 's/.*"id":\([0-9][0-9]*\).*/\1/p')
            [ -n "$id" ] || continue
            case "$method" in
                initialize)
                    printf '%s\n' "{\"jsonrpc\":\"2.0\",\"id\":$id,\"result\":{\"protocolVersion\":1,\"tools\":[]}}" ;;
            esac
        done
        """#.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return folder
    }

    func testSessionHooksAreLedgerGradeUnlessTheTranscriptGrantAddsOnlyTheJournalPath() async throws {
        let plain = try writeHookStub(id: "app.lilo.test.hooks", folderName: "hooks", capabilities: ["hooks:session"])
        let memory = try writeHookStub(
            id: "app.lilo.test.memory", folderName: "memory", capabilities: ["hooks:session", "memory:transcript"]
        )
        let (host, _, _) = try makeHost()
        await host.refresh()
        host.setEnabled(true, for: "app.lilo.test.hooks")
        host.setEnabled(true, for: "app.lilo.test.memory")

        let journal = root.appendingPathComponent("journal.json")
        try #"{"log":[]}"#.write(to: journal, atomically: true, encoding: .utf8)
        await host.emitSessionEvent("session.commit", params: [
            "conversationId": .string("4C2D2E91-8F72-4C0D-9F6B-3B82421F8BBA"),
            "agentId": .string("scripted"),
            "sessionId": .string("session-1"),
            "entries": .number(7),
            "checkpoints": .number(2)
        ], journal: journal)

        var plainLog = "", memoryLog = ""
        for _ in 0..<100 {
            plainLog = (try? String(contentsOf: plain.appendingPathComponent("received.log"), encoding: .utf8)) ?? ""
            memoryLog = (try? String(contentsOf: memory.appendingPathComponent("received.log"), encoding: .utf8)) ?? ""
            if plainLog.contains("session.commit"), memoryLog.contains("session.commit") { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(plainLog.contains(#""method":"session.commit""#), plainLog)
        XCTAssertTrue(plainLog.contains(#""entries":7"#), plainLog)
        XCTAssertTrue(plainLog.contains(#""conversationId":"4C2D2E91-8F72-4C0D-9F6B-3B82421F8BBA""#), plainLog)
        XCTAssertFalse(plainLog.contains(#""journal""#), plainLog)
        XCTAssertTrue(memoryLog.contains(#""journal":"\#(journal.path)""#), memoryLog)
        // Nothing but the path joins the payload: the transcript itself never crosses the wire.
        XCTAssertFalse(memoryLog.contains(#""log":[]""#), memoryLog)
        await host.stop(id: "app.lilo.test.hooks")
        await host.stop(id: "app.lilo.test.memory")
    }

    func testTheBundledConnectorsPluginListsAndAnswersItsTools() async throws {
        // The real plugin folder from the checkout, seen as bundled.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.copyItem(
            at: repo.appendingPathComponent("Plugins/connectors"),
            to: bundledRoot.appendingPathComponent("connectors"))
        let (host, _, _) = try makeHost()
        await host.refresh()

        // Disabled: nothing is contributed and the app's own install path owns the rows.
        XCTAssertTrue(host.agentToolDefinitions(reserved: []).isEmpty)
        host.setEnabled(true, for: "app.lilo.connectors")

        let tools = host.agentToolDefinitions(reserved: [])
        XCTAssertEqual(tools.count, 2)
        for name in ["detect", "configure"] {
            let tool = try XCTUnwrap(tools.first { $0["name"] as? String == name })
            let owner = try XCTUnwrap(tool["_meta"] as? [String: Any])
            XCTAssertEqual(owner["lilo/owner"] as? String, "plugin:app.lilo.connectors")
            XCTAssertEqual(owner["lilo/consent"] as? String, "read")
        }
        let contributed = try XCTUnwrap(host.contributedTool(named: "detect"))
        XCTAssertEqual(contributed.record.id, "app.lilo.connectors")
        XCTAssertEqual(contributed.tool.consentTier, .read)

        // A tools/call reaches the sidecar, which answers with the harness catalog.
        let maybeSession = await host.session(for: "app.lilo.connectors")
        let session = try XCTUnwrap(maybeSession)
        let result = try await session.request("tools/call", params: [
            "name": .string("detect"), "arguments": .object([:])
        ])
        let ids = result.objectValue?["harnesses"]?.arrayValue?
            .compactMap { $0.objectValue?["id"]?.stringValue }
        XCTAssertEqual(ids, ["claudeCode", "claudeDesktop", "codex", "cursor", "zed", "vscode", "opencode", "gemini"])
    }
}
