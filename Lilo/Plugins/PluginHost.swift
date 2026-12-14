import Foundation
import PluginCore

/// The mac lane's plugin runtime: owns the registry scan, one lazy `PluginSession` per enabled
/// plugin, and the persisted enabled state, capability grants and setting values the panel edits.
/// A session object is not a process — the sidecar spawns on the first call and a deadline miss
/// or exit leaves the plugin enabled, respawning on the next call.
@MainActor
final class PluginHost {
    /// User plugins land in app support; bundled ones ship in the app bundle's `Plugins` folder.
    static let defaultUserRoot = URL(fileURLWithPath: BuildIdentity.appSupportDirectory, isDirectory: true)
        .appendingPathComponent("Plugins", isDirectory: true)
    static let defaultSupportRoot = URL(fileURLWithPath: BuildIdentity.appSupportDirectory, isDirectory: true)
        .appendingPathComponent("Plugin Support", isDirectory: true)

    /// The panel asks for fresh rows after any of these.
    var onChanged: (() -> Void)?
    /// A panel's declarative view or badge changed.
    var onPanelsChanged: (() -> Void)?
    /// The app supplies installed browser extensions here; PluginCore stays engine-free.
    var listExtensions: @Sendable () async -> [PluginExtension] = { [] }

    private let registry: PluginRegistry
    private let installer: PluginInstaller
    private weak var settingsStore: SettingsStore?
    private let secrets: any PluginSecretStore
    private let tabs: PluginTabsAdapter
    private var sessions: [String: PluginSession] = [:]
    private var records: [PluginRecord] = []
    private var schedulers: [String: any PluginScheduler] = [:]
    private var watchers: [String: PluginFolderWatcher] = [:]
    /// Live patches a running plugin pushed, `plugin id -> panel id -> patch`.
    private var panelUpdates: [String: [String: [String: JSONValue]]] = [:]
    /// Panels whose sidecar already knows they are visible, by `<plugin id>/<panel id>`.
    private var openedPanels: Set<String> = []
    private let makeScheduler: (PluginRecord) -> any PluginScheduler
    private let skillLinks: PluginSkillLinks

    init(
        settingsStore: SettingsStore, registry: PluginRegistry, secrets: any PluginSecretStore,
        installer: PluginInstaller,
        tabs: PluginTabsAdapter = PluginTabsAdapter(),
        makeScheduler: @escaping (PluginRecord) -> any PluginScheduler = PluginHost.defaultScheduler,
        skillLinks: PluginSkillLinks = PluginSkillLinks()
    ) {
        self.settingsStore = settingsStore
        self.registry = registry
        self.installer = installer
        self.secrets = secrets
        self.tabs = tabs
        self.makeScheduler = makeScheduler
        self.skillLinks = skillLinks
    }

    /// Durable through `coordinate` when its binary is installed, else timers in this process.
    nonisolated static func defaultScheduler(for record: PluginRecord) -> any PluginScheduler {
        guard let executable = CoordinateLocator.locate() else { return ClockPluginScheduler() }
        return CoordinatePluginScheduler(
            executable: executable, spool: record.supportDirectory.appendingPathComponent("spool", isDirectory: true)
        )
    }

    convenience init(
        settingsStore: SettingsStore, secrets: any PluginSecretStore = KeychainPluginSecretStore(),
        tabs: PluginTabsAdapter = PluginTabsAdapter()
    ) {
        var roots = [PluginRegistry.Root(url: Self.defaultUserRoot, bundled: false)]
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Plugins", isDirectory: true) {
            roots.append(PluginRegistry.Root(url: bundled, bundled: true))
        }
        self.init(
            settingsStore: settingsStore,
            registry: PluginRegistry(roots: roots, supportRoot: Self.defaultSupportRoot),
            secrets: secrets,
            installer: PluginInstaller(userRoot: Self.defaultUserRoot),
            tabs: tabs
        )
    }

    /// Rescans the plugin roots; sessions whose folder changed or vanished drop so the next call
    /// spawns a sidecar on the new manifest.
    @discardableResult
    func refresh() async -> PluginRegistry.ScanResult {
        let result = await registry.rescan()
        records = result.records
        let foldersByID = Dictionary(records.map { ($0.id, $0.folder) }, uniquingKeysWith: { first, _ in first })
        for (id, session) in sessions {
            let stale = foldersByID[id].map { result.changedFolders.contains($0) } ?? true
            if stale {
                await session.stop()
                sessions.removeValue(forKey: id)
                panelUpdates.removeValue(forKey: id)
                openedPanels = openedPanels.filter { !$0.hasPrefix(id + "/") }
            }
        }
        await armScheduledPlugins()
        if result.changed {
            onChanged?()
            // Panels come from the same scan: a plugin added, removed or rejected changes what
            // panels exist even before anyone enables it.
            onPanelsChanged?()
        }
        return result
    }

    /// Restarts a plugin and rescans its folder. The session is lazy, so stopping here is enough:
    /// its next tool call, wake or panel action spawns against the current manifest.
    func reload(id: String) async {
        await sessions[id]?.stop()
        sessions.removeValue(forKey: id)
        watchers.removeValue(forKey: id)
        schedulers.removeValue(forKey: id)
        panelUpdates.removeValue(forKey: id)
        openedPanels = openedPanels.filter { !$0.hasPrefix(id + "/") }
        await refresh()
    }

    /// Installs an unpacked folder and rescans. The plugin stays disabled until the panel's
    /// approval flow enables it; installation is file placement, never consent.
    func installUnpacked(from url: URL) async -> Result<String, PluginInstaller.Failure> {
        do {
            let id = try installer.installUnpacked(from: url)
            await refresh()
            return .success(id)
        } catch let failure as PluginInstaller.Failure {
            return .failure(failure)
        } catch {
            return .failure(.installFailed)
        }
    }

    func installRemote(from url: String, sha256: String?) async -> Result<String, PluginInstaller.Failure> {
        do {
            let id = try await installer.installRemote(from: url, sha256: sha256)
            await refresh()
            return .success(id)
        } catch let failure as PluginInstaller.Failure {
            return .failure(failure)
        } catch {
            return .failure(.installFailed)
        }
    }

    /// For each enabled plugin holding `schedule`: pick up fires that landed while Lilo was
    /// quit, watch its `watched/` folder, and wake it once so it re-arms from its files.
    private func armScheduledPlugins() async {
        for record in records {
            let wanted = isEnabled(record) && grantedCapabilities(for: record).contains(.schedule)
            if !wanted {
                watchers.removeValue(forKey: record.id)
                schedulers.removeValue(forKey: record.id)
                continue
            }
            guard watchers[record.id] == nil else { continue }
            let id = record.id
            let folder = record.supportDirectory.appendingPathComponent(Self.watchedFolder, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            watchers[id] = PluginFolderWatcher(folder: folder) { [weak self] in
                Task { @MainActor in await self?.wake(id, method: "files.changed") }
            }
            _ = scheduler(for: record)
            await wake(id, method: "files.changed")
        }
    }

    /// The folder a plugin's authored files live in; a change under it wakes the plugin.
    static let watchedFolder = "watched"

    /// Starts the sidecar if it is down and notifies it. Fires may run long, so this is a
    /// notification with no deadline.
    func wake(_ id: String, method: String, params: [String: JSONValue] = [:]) async {
        guard let session = await session(for: id) else { return }
        guard (try? await session.start()) != nil else { return }
        await session.notify(method, params: params)
    }

    /// Delivers one conversation-session hook to every enabled plugin granted `hooks:session`.
    /// The payload already carries only ids and counts; the journal path is added per plugin
    /// only with the separate `memory:transcript` grant.
    func emitSessionEvent(_ method: String, params: [String: JSONValue], journal: URL? = nil) async {
        for record in records where record.valid && isEnabled(record) {
            let granted = grantedCapabilities(for: record)
            guard granted.contains(.hooksSession) else { continue }
            var params = params
            if method == "session.commit", let journal, granted.contains(.memoryTranscript) {
                params["journal"] = .string(journal.path)
            }
            await wake(record.id, method: method, params: params)
        }
    }

    private func scheduler(for record: PluginRecord) -> any PluginScheduler {
        if let existing = schedulers[record.id] { return existing }
        let scheduler = makeScheduler(record)
        schedulers[record.id] = scheduler
        scheduler.resume(fire: fireHandler(for: record.id))
        return scheduler
    }

    private func fireHandler(for pluginID: String) -> @Sendable (String) -> Void {
        { [weak self] jobID in
            Task { @MainActor in await self?.wake(pluginID, method: "schedule.fire", params: ["id": .string(jobID)]) }
        }
    }

    // MARK: - Panel mutations

    func setEnabled(_ enabled: Bool, for id: String) {
        guard let store = settingsStore else { return }
        let wasEnabled = store.enabledPluginIDs.contains(id)
        if enabled || wasEnabled, store.pluginCapabilityGrants[id] == nil, let record = record(id: id) {
            // The enable sheet is the approval act: the first enable freezes the manifest's
            // declared capabilities as the grant baseline. An empty list still writes, so a
            // permissionless plugin is approved too rather than asked on every enable. A plugin
            // enabled before this approval state existed gets the same baseline when it is first
            // disabled, so flipping its switch does not manufacture a new review.
            var grants = store.pluginCapabilityGrants
            grants[id] = (record.manifest?.capabilities ?? []).map(\.rawValue)
            store.pluginCapabilityGrants = grants
        }
        var ids = store.enabledPluginIDs
        if enabled { ids.insert(id) } else { ids.remove(id) }
        store.enabledPluginIDs = ids
        // Panel rows exist only for enabled plugins, so every toggle changes them. The chrome's
        // panels store asks once at startup and never re-asks; without this fire an enabled panel
        // stays invisible until the next launch.
        onPanelsChanged?()
        if !enabled {
            if let record = record(id: id), let manifest = record.manifest {
                skillLinks.unlinkSkills(of: manifest, pluginFolder: record.folder)
            }
            Task { await sessions[id]?.stop() }
            sessions.removeValue(forKey: id)
            watchers.removeValue(forKey: id)
            schedulers.removeValue(forKey: id)
            panelUpdates.removeValue(forKey: id)
            openedPanels = openedPanels.filter { !$0.hasPrefix(id + "/") }
        } else {
            if let record = record(id: id), record.valid, let manifest = record.manifest {
                skillLinks.linkSkills(of: manifest, pluginFolder: record.folder)
            }
            Task { await armScheduledPlugins() }
        }
    }

    /// A UI-set setting: password types land in the Keychain, the rest in the settings table.
    func setSetting(name: String, value: JSONValue, for id: String) {
        guard settingsStore != nil else { return }
        if settingSpec(named: name, in: record(id: id))?.type == .password {
            if case .string(let secret) = value { try? secrets.setSecret(secret, for: id, name: name) }
            return
        }
        storeSettingValue(value, named: name, for: id)
    }

    /// Grants or takes back one capability. Revoking is reversible: the user can allow it again
    /// later, and a grant never widens beyond the manifest's declared capabilities.
    func setCapability(_ capability: String, granted: Bool, for id: String) {
        guard let store = settingsStore, let record = record(id: id),
              let manifest = record.manifest else { return }
        let declared = manifest.capabilities.map(\.rawValue)
        guard declared.contains(capability) else { return }
        var current = Set(grantedCapabilities(for: record).map(\.rawValue))
        if granted { current.insert(capability) } else { current.remove(capability) }
        var grants = store.pluginCapabilityGrants
        // The baseline a plugin gets without a review of its own: what grantedCapabilities hands
        // out when nothing is stored. A set equal to it needs no stored review at all.
        let baseline = Set(record.bundled ? declared.filter { $0 != PluginCapability.memoryTranscript.rawValue } : declared)
        grants[id] = current == baseline ? nil : current.sorted()
        store.pluginCapabilityGrants = grants
        Task { await armScheduledPlugins() }
    }

    func stop(id: String) async {
        await sessions[id]?.stop()
    }

    func folderURL(for id: String) -> URL? {
        record(id: id)?.folder
    }

    // MARK: - Rows

    /// `BridgePluginRow` dictionaries, one per scanned plugin folder.
    func pluginRows() async -> [[String: Any]] {
        var rows: [[String: Any]] = []
        for record in records {
            rows.append(await row(for: record))
        }
        return rows
    }

    private func row(for record: PluginRecord) async -> [String: Any] {
        let manifest = record.manifest
        var settings: [[String: Any]] = []
        var settingValues: [String: Any] = [:]
        for spec in manifest?.contributes.settings ?? [] {
            var specDict: [String: Any] = [
                "name": spec.name, "type": spec.type.rawValue, "title": spec.title
            ]
            if let options = spec.options { specDict["options"] = options }
            if let fallback = spec.default { specDict["default"] = fallback.anyObject }
            if let required = spec.required { specDict["required"] = required }
            settings.append(specDict)
            if spec.type == .password {
                // The value never leaves the Keychain; the panel only learns that one exists.
                settingValues[spec.name] = (try? secrets.secret(for: record.id, name: spec.name)) != nil ? "********" : ""
            } else if let value = settingsStore?.pluginSettingValues[record.id]?[spec.name] {
                settingValues[spec.name] = value.anyObject
            }
        }
        let running = await sessions[record.id]?.isRunning ?? false
        let failure = await sessions[record.id]?.lastFailure
        let enabled = isEnabled(record)
        var skillConflicts: [String] = []
        if enabled, let manifest {
            skillConflicts = skillLinks.conflicts(for: manifest, pluginFolder: record.folder)
        }
        var row: [String: Any] = [
            "id": record.id,
            "title": manifest?.title ?? record.id,
            "version": manifest?.version ?? "",
            "enabled": enabled,
            "running": running,
            "bundled": record.bundled,
            "approved": isApproved(record),
            "entry": manifest?.entry ?? "",
            "entryKind": entryKind(of: record),
            "capabilities": (manifest?.capabilities ?? []).map(\.rawValue),
            "grantedCapabilities": (isApproved(record) ? grantedCapabilities(for: record) : []).map(\.rawValue),
            "settings": settings,
            "settingValues": settingValues,
            "skills": manifest?.contributes.skills ?? [],
            "skillConflicts": skillConflicts,
            "supportDir": record.supportDirectory.path,
            "toolSchemaBytes": toolSchemaBytes(for: record),
            "firstFrameBytes": firstFrameBytes(for: record),
            "lastUsedAt": settingsStore?.pluginUseDates[record.id] ?? 0
        ]
        if let icon = record.iconDataURL { row["icon"] = icon }
        if let reason = record.rejectionReason { row["rejectionReason"] = reason }
        if let failure {
            row["lastErrorKind"] = failure.kind.rawValue
            if !failure.detail.isEmpty { row["lastErrorDetail"] = failure.detail }
        }
        return row
    }

    /// Bundled plugins ship with Lilo's own review; a user plugin is approved once enabled or
    /// once its first enable wrote the grant baseline. Installed disabled means both are false.
    private func isApproved(_ record: PluginRecord) -> Bool {
        record.bundled || isEnabled(record) || settingsStore?.pluginCapabilityGrants[record.id] != nil
    }

    /// Serialized bytes of this plugin's contributed tool definitions, in the shape agents receive.
    /// This is the context cost the manager can compare across plugins without estimating tokens.
    private func toolSchemaBytes(for record: PluginRecord) -> Int {
        guard record.valid, let manifest = record.manifest else { return 0 }
        return manifest.contributes.tools.reduce(0) { total, tool in
            let definition: [String: Any] = [
                "name": tool.name,
                "description": tool.description,
                "inputSchema": tool.inputSchema.anyObject,
                "_meta": ["lilo/owner": "plugin:\(record.id)", "lilo/consent": tool.consentTier.rawValue]
            ]
            return total + ((try? JSONSerialization.data(withJSONObject: definition))?.count ?? 0)
        }
    }

    /// Serialized bytes of the panel catalogs the chrome would carry in a first frame.
    /// Badge/title patches are small chrome state and deliberately outside this number.
    private func firstFrameBytes(for record: PluginRecord) -> Int {
        guard record.valid, let manifest = record.manifest else { return 0 }
        return manifest.contributes.panels.keys.sorted().reduce(0) { total, panelID in
            guard let view = panelView(record: record, panelID: panelID),
                  let data = try? JSONSerialization.data(withJSONObject: view.anyObject) else { return total }
            return total + data.count
        }
    }

    /// Records direct use of a plugin, by an agent tool call or a panel interaction, for the manager.
    func noteUsed(_ id: String) {
        guard let store = settingsStore, record(id: id) != nil else { return }
        var dates = store.pluginUseDates
        dates[id] = Date().timeIntervalSince1970
        store.pluginUseDates = dates
        onChanged?()
    }

    /// The panel states what kind of executable it is about to run. The shebang bytes are the
    /// signal; everything else is opaque binary to the user even when it is a script without one.
    private func entryKind(of record: PluginRecord) -> String {
        guard let entry = record.manifest?.entry,
              let handle = try? FileHandle(forReadingFrom: record.folder.appendingPathComponent(entry)) else { return "binary" }
        defer { try? handle.close() }
        let magic = (try? handle.read(upToCount: 2)) ?? Data()
        return magic == Data([0x23, 0x21]) ? "script" : "binary"
    }

    static let panelSlots: Set<String> = ["address-left", "address-right", "sidebar-left", "sidebar-right", "footer"]
    static let defaultPanelSlot = "footer"

    private func isEnabled(_ record: PluginRecord) -> Bool {
        record.valid && (settingsStore?.enabledPluginIDs.contains(record.id) ?? false)
    }

    private func grantedCapabilities(for record: PluginRecord) -> [PluginCapability] {
        let declared = record.manifest?.capabilities ?? []
        guard let stored = settingsStore?.pluginCapabilityGrants[record.id] else {
            // Bundled plugins otherwise inherit Lilo's review; reading ended conversations is the
            // one grant the user makes themselves so its plain-words copy is always seen.
            return record.bundled ? declared.filter { $0 != .memoryTranscript } : declared
        }
        let granted = Set(stored)
        return declared.filter { granted.contains($0.rawValue) }
    }

    func record(id: String) -> PluginRecord? {
        records.first { $0.id == id }
    }

    private func settingSpec(named name: String, in record: PluginRecord?) -> PluginManifest.Setting? {
        record?.manifest?.contributes.settings.first { $0.name == name }
    }

    // MARK: - Notch panels

    /// Rows for the chrome's notch layer: only enabled plugins, each with the persisted user slot/open state.
    func pluginPanelRows() -> [[String: Any]] {
        var rows: [[String: Any]] = []
        for record in records where record.valid && isEnabled(record) {
            guard let manifest = record.manifest else { continue }
            for (panelID, panel) in manifest.contributes.panels.sorted(by: { $0.key < $1.key }) {
                guard let view = panelView(record: record, panelID: panelID) else { continue }
                let key = panelKey(pluginID: record.id, panelID: panelID)
                let state = settingsStore?.pluginPanelStates[key] ?? [:]
                let update = panelUpdates[record.id]?[panelID] ?? [:]
                var row: [String: Any] = [
                    "id": key,
                    "pluginID": record.id,
                    "panelID": panelID,
                    "title": update["title"]?.stringValue ?? panel.title,
                    "view": view.anyObject,
                    "open": state["open"] == "true",
                    "slot": Self.panelSlots.contains(state["slot"] ?? "") ? state["slot"] ?? Self.defaultPanelSlot : Self.defaultPanelSlot
                ]
                if let badge = update["badge"], badge != .null { row["badge"] = badge.anyObject }
                rows.append(row)
            }
        }
        return rows
    }

    /// The live patch wins over the panel's static `panels/<id>.json` view.
    private func panelView(record: PluginRecord, panelID: String) -> JSONValue? {
        if let view = panelUpdates[record.id]?[panelID]?["view"] { return view }
        let file = record.folder.appendingPathComponent("panels/\(panelID).json")
        guard let data = try? Data(contentsOf: file),
              let raw = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let view = JSONValue(any: raw)
        return PluginCatalog.isValid(view) ? view : nil
    }

    private func panelKey(pluginID: String, panelID: String) -> String { "\(pluginID)/\(panelID)" }

    private func updatePanel(_ panelID: String, update: [String: JSONValue], for pluginID: String) {
        guard let record = record(id: pluginID), record.valid, isEnabled(record),
              record.manifest?.contributes.panels[panelID] != nil else { return }
        var panels = panelUpdates[pluginID] ?? [:]
        var current = panels[panelID] ?? [:]
        for (key, value) in update {
            if value == .null { current.removeValue(forKey: key) } else { current[key] = value }
        }
        panels[panelID] = current
        panelUpdates[pluginID] = panels
        onPanelsChanged?()
    }

    /// Persists the user's own placement/open choice. Opening starts the plugin lazily and tells
    /// it which panel became visible; closing is only a notification, never a respawn.
    func setPanelState(open: Bool?, slot: String?, pluginID: String, panelID: String) {
        guard let store = settingsStore, let record = record(id: pluginID), record.valid,
              record.manifest?.contributes.panels[panelID] != nil else { return }
        let key = panelKey(pluginID: pluginID, panelID: panelID)
        var states = store.pluginPanelStates
        var state = states[key] ?? [:]
        if let open { state["open"] = open ? "true" : "false" }
        if let slot, Self.panelSlots.contains(slot) { state["slot"] = slot }
        states[key] = state
        store.pluginPanelStates = states
        // The state is user-owned rather than window-owned: every window's chrome reflects the
        // same placement, not just the one the click happened in.
        onPanelsChanged?()
        if open == true { noteUsed(pluginID) }
        guard let open else { return }
        Task {
            if open {
                await notifyPanelOpened(pluginID: pluginID, panelID: panelID)
            } else {
                openedPanels.remove(panelKey(pluginID: pluginID, panelID: panelID))
                guard let session = await session(for: pluginID) else { return }
                await session.notify("panel.closed", params: ["panel": .string(panelID)])
            }
        }
    }

    /// A click or input commit in the chrome catalog. Values are the inputs currently visible.
    func panelAction(pluginID: String, panelID: String, action: String, values: [String: JSONValue]) async {
        guard let session = await session(for: pluginID) else { return }
        guard (try? await session.start()) != nil else { return }
        noteUsed(pluginID)
        await session.notify("panel.action", params: [
            "panel": .string(panelID), "action": .string(action), "values": .object(values)
        ])
    }

    private func notifyPanelOpened(pluginID: String, panelID: String) async {
        let key = panelKey(pluginID: pluginID, panelID: panelID)
        guard !openedPanels.contains(key) else { return }
        // Reserve before the spawn's suspension: every window asks at once on startup.
        openedPanels.insert(key)
        guard let session = await session(for: pluginID), (try? await session.start()) != nil else {
            openedPanels.remove(key)
            return
        }
        await session.notify("panel.opened", params: ["panel": .string(panelID)])
    }

    /// Open panels are visible chrome, so they may wake their sidecar; closed ones stay lazy.
    /// Every window asks once when its chrome loads, hence the idempotence set.
    func activateOpenPanels() async {
        for row in pluginPanelRows() where row["open"] as? Bool == true {
            guard let pluginID = row["pluginID"] as? String, let panelID = row["panelID"] as? String else { continue }
            await notifyPanelOpened(pluginID: pluginID, panelID: panelID)
        }
    }

    // MARK: - Agent tool surface

    /// `tools/list` entries of every enabled plugin's contributed tools, each attributed to
    /// `plugin:<id>` with its consent tier. `reserved` (the core names) and a name an earlier
    /// plugin already emitted shadow a tool out of the list rather than letting it shadow.
    func agentToolDefinitions(reserved: Set<String>) -> [[String: Any]] {
        var seen = reserved
        var definitions: [[String: Any]] = []
        for record in records where record.valid && isEnabled(record) {
            for tool in record.manifest?.contributes.tools ?? [] where seen.insert(tool.name).inserted {
                definitions.append([
                    "name": tool.name,
                    "description": tool.description,
                    "inputSchema": tool.inputSchema.anyObject,
                    "_meta": ["lilo/owner": "plugin:\(record.id)", "lilo/consent": tool.consentTier.rawValue]
                ])
            }
        }
        return definitions
    }

    /// The valid record whose manifest contributes `name`, enabled plugins first: a call names
    /// the tool that was listed, and a disabled one's still resolves, for the "disabled" error.
    func contributedTool(named name: String) -> (record: PluginRecord, tool: PluginManifest.Tool)? {
        let valid = records.filter { $0.valid }
        return (valid.filter { isEnabled($0) } + valid.filter { !isEnabled($0) })
            .lazy.compactMap { record in
                record.manifest?.contributes.tools.first { $0.name == name }.map { (record, $0) }
            }
            .first
    }

    // MARK: - Sessions and the host-ward gate

    /// The enabled plugin's session, configured against its grants. Sidecars spawn lazily.
    func session(for id: String) async -> PluginSession? {
        guard let record = record(id: id), record.valid, isEnabled(record), let manifest = record.manifest else { return nil }
        if let session = sessions[id] { return session }
        let granted = grantedCapabilities(for: record).map { JSONValue.string($0.rawValue) }
        let support = record.supportDirectory.path
        let session = PluginSession(manifest: manifest, pluginRoot: record.folder, initializeParams: {
            ["supportDir": .string(support), "capabilities": .array(granted),
             "helperPath": .string(AgentClientConfig.helperPath),
             "home": .string(FileManager.default.homeDirectoryForCurrentUser.path)]
        })
        let api = hostAPI(for: record)
        await session.set(onRequest: { method, params in
            await api.handle(method, params: params)
        }, onExit: { [weak self] in
            Task { @MainActor in
                self?.openedPanels = self?.openedPanels.filter { !$0.hasPrefix(id + "/") } ?? []
                self?.onChanged?()
            }
        })
        sessions[id] = session
        return session
    }

    /// Plugin→host calls go through `PluginHostAPI`, which maps every method to one capability and
    /// answers `capabilityNotGranted` without the grant. Grants are read per call, so a revoke
    /// takes effect on a running sidecar's next request.
    func hostAPI(for record: PluginRecord) -> PluginHostAPI {
        let id = record.id
        return PluginHostAPI(
            pluginID: id, supportDirectory: record.supportDirectory, secrets: secrets,
            adapters: PluginHostAdapters(
                listTabs: { [tabs] in await MainActor.run { tabs.list() } },
                openTab: { [tabs] url in await MainActor.run { tabs.open(url) } },
                settingValues: { [weak self] _ in await self?.settingsStore?.pluginSettingValues[id] ?? [:] },
                setSettingValue: { [weak self] _, name, value in await self?.storeSettingValue(value, named: name, for: id) },
                armSchedule: { [weak self] jobID, delay in
                    guard let self else { return }
                    await MainActor.run {
                        self.scheduler(for: record).schedule(jobID, after: delay, fire: self.fireHandler(for: id))
                    }
                },
                cancelSchedule: { [weak self] jobID in
                    await MainActor.run { self?.schedulers[id]?.cancel(jobID) }
                },
                updatePanel: { [weak self] pluginID, panel, update in
                    await MainActor.run { self?.updatePanel(panel, update: update, for: pluginID) }
                },
                listExtensions: { [weak self] in await self?.listExtensions() ?? [] }
            ),
            granted: { [weak self] in await self?.grantedSet(for: id) ?? [] }
        )
    }

    private func grantedSet(for id: String) -> Set<PluginCapability> {
        record(id: id).map { Set(grantedCapabilities(for: $0)) } ?? []
    }

    private func storeSettingValue(_ value: JSONValue, named name: String, for id: String) {
        guard let store = settingsStore else { return }
        var values = store.pluginSettingValues
        var plugin = values[id] ?? [:]
        plugin[name] = value
        values[id] = plugin
        store.pluginSettingValues = values
    }
}
