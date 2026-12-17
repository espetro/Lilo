import AppKit
import Foundation
import PluginCore

/// The plugins panel's native side, against the fixed contract in `protocol.ts`: the commands
/// below, and a `pluginsChanged` push with the full `BridgePluginRow` list after each —
/// `getPlugins` included, since it is how the panel first asks for the list.
@MainActor
final class PluginsBridgeHandler: BridgeHandler {

    let handledActions: Set<String> = [
        "getPlugins", "setPluginEnabled", "setPluginSetting",
        "revokePluginCapability", "showPluginInFinder", "stopPlugin",
        "loadUnpackedPlugin", "installPluginFromURL", "reloadPlugin",
        "getPluginPanels", "setPluginPanelState", "pluginPanelAction"
    ]

    private let host: PluginHost
    private weak var bridgeRouter: BridgeRouter?
    private let windowProvider: () -> NSWindow?

    init(host: PluginHost, bridgeRouter: BridgeRouter, windowProvider: @escaping () -> NSWindow? = { nil }) {
        self.host = host
        self.bridgeRouter = bridgeRouter
        self.windowProvider = windowProvider
    }

    func handle(message: BridgeMessage) async -> Any? {
        switch message.action {

        case "getPlugins":
            await host.refresh()
            publish()

        case "setPluginEnabled":
            if let id = message.string("id") {
                host.setEnabled(message.bool("enabled"), for: id)
                publish()
            }

        case "setPluginSetting":
            if let id = message.string("id"), let name = message.string("name"), let value = message.payload["value"] {
                host.setSetting(name: name, value: JSONValue(any: value), for: id)
                publish()
            }

        case "revokePluginCapability":
            if let id = message.string("id"), let capability = message.string("capability") {
                // The switch carries the state it wants: off revokes, on allows again.
                let granted = message.bool("granted") ?? false
                host.setCapability(capability, granted: granted, for: id)
                publish()
            }

        case "showPluginInFinder":
            if let id = message.string("id"), let folder = host.folderURL(for: id) {
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            }

        case "stopPlugin":
            if let id = message.string("id") {
                await host.stop(id: id)
                publish()
            }

        case "loadUnpackedPlugin":
            presentUnpackedPicker()

        case "installPluginFromURL":
            guard let url = message.string("url") else {
                publishInstallFinished(action: "url", result: .failure(.invalidURL))
                break
            }
            let result = await host.installRemote(from: url, sha256: message.string("sha256"))
            publishInstallFinished(action: "url", result: result)
            publish()

        case "reloadPlugin":
            if let id = message.string("id") {
                await host.reload(id: id)
                publish()
            }

        case "getPluginPanels":
            await host.refresh()
            await host.activateOpenPanels()
            publishPanels()

        case "setPluginPanelState":
            if let pluginID = message.string("pluginID"), let panelID = message.string("panelID") {
                let open = message.payload["open"] as? Bool
                host.setPanelState(open: open, slot: message.string("slot"), pluginID: pluginID, panelID: panelID)
                publishPanels()
            }

        case "pluginPanelAction":
            if let pluginID = message.string("pluginID"), let panelID = message.string("panelID"),
               let action = message.string("action") {
                let values = JSONValue(any: message.payload["values"]).objectValue ?? [:]
                await host.panelAction(pluginID: pluginID, panelID: panelID, action: action, values: values)
            }

        default:
            break
        }
        return nil
    }

    /// The folder picker stays native: the web panel cannot enumerate the user's disks, and the
    /// sheet makes the folder choice itself the consent boundary for placing a development link.
    private func presentUnpackedPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Load".localized
        let complete: (URL) -> Void = { [host, weak self] url in
            Task { @MainActor in
                let result = await host.installUnpacked(from: url)
                self?.publishInstallFinished(action: "unpacked", result: result)
                self?.publish()
            }
        }
        let cancel: () -> Void = { [weak self] in
            self?.bridgeRouter?.send(event: "pluginInstallFinished", data: ["action": "unpacked", "ok": false, "code": "cancelled"])
        }
        if let window = windowProvider() {
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = panel.url else { return cancel() }
                complete(url)
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            complete(url)
        } else {
            cancel()
        }
    }

    private func publishInstallFinished(action: String, result: Result<String, PluginInstaller.Failure>) {
        var data: [String: Any] = ["action": action]
        switch result {
        case .success(let id):
            data["ok"] = true
            data["pluginID"] = id
        case .failure(let failure):
            data["ok"] = false
            data["code"] = failure.code
            if let detail = failure.detail { data["detail"] = detail }
        }
        bridgeRouter?.send(event: "pluginInstallFinished", data: data)
    }

    private func publishPanels() {
        let rows = host.pluginPanelRows()
        bridgeRouter?.send(event: "pluginPanelsChanged", data: ["panels": rows])
    }

    private func publish() {
        Task { @MainActor in
            let rows = await host.pluginRows()
            bridgeRouter?.send(event: "pluginsChanged", data: ["plugins": rows])
        }
    }
}
