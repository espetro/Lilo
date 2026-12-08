import AppKit
import CryptoKit

/// Agent tabs: a conversation is a folder of the Space it was started in, marked with its agent tab and
/// holding the pages the agent opens; the agent tab itself can sit in a split or stay inactive under a
/// chrome surface. The chrome draws the conversation over the tab's empty native view.
extension MainWindowController {
    var agentsEnabled: Bool { context.settingsStore?.get("agentsEnabled") == "true" }

    /// Starts a conversation in the current Space, which a private Space never hosts. Without a project
    /// it gets a folder of its own; in a repository another agent is working in, its own worktree.
    /// `placement` picks where it appears: "tab" activates it, "split" panes it beside the source tab,
    /// "mini" and "dialog" leave it inactive for the chrome surface the events announce; absent or
    /// `background` keeps the tab inactive, as before.
    @discardableResult
    func startConversation(
        agentId: String, cwd: String, activate: Bool,
        placement: String? = nil, sourceTabId: UUID? = nil, surfaceRequestId: String? = nil
    ) async -> Tab? {
        guard agentsEnabled, let spaceId = tabManager.currentSpaceId,
              context.spaceManager?.space(with: spaceId)?.isPrivate == false else { return nil }
        var directory = cwd
        if cwd.isEmpty {
            directory = URL(fileURLWithPath: BuildIdentity.appSupportDirectory)
                .appending(path: "Agents/Folders/\(UUID().uuidString.prefix(8).lowercased())").path
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        } else if let root = GitDiff.repositoryRoot(containing: cwd),
                  context.conversations.conversations.values.contains(where: {
                      ($0.state == .busy || $0.state == .starting) && GitDiff.repositoryRoot(containing: $0.cwd) == root
                  }) {
            // A checkout takes seconds in a large repository: off the main thread, which then checks again
            // that the conversation still has somewhere to go. A Space switch meanwhile keeps it in its Space.
            let worktree = await Task.detached(priority: .userInitiated) { Self.makeWorktree(of: cwd) }.value
            guard agentsEnabled, context.spaceManager?.space(with: spaceId)?.isPrivate == false else {
                if let worktree { Task.detached(priority: .utility) { Self.removeWorktree(worktree, of: cwd) } }
                return nil
            }
            directory = worktree ?? cwd
        }
        let activate = activate && tabManager.currentSpaceId == spaceId
        let source = activate ? conversationSourceTab(sourceTabId, spaceId: spaceId) : nil
        // The surface a mini or dialog start answers on; a split that cannot be made degrades to the
        // dialog surface. No eligible source tab, or no placement, keeps the plain activated tab.
        var surface = activate && source != nil && (placement == "mini" || placement == "dialog") ? placement : nil
        let attemptSplit = activate && placement == "split" && source != nil
        let tab = Tab(title: "New Conversation".localized, spaceId: spaceId, kind: .agent, cwd: directory, agentId: agentId)
        let folder = TabFolder(
            spaceId: spaceId, name: "New Conversation".localized, color: "#795ceb", isCollapsed: true,
            conversationTabId: tab.id
        )
        do {
            try applyBrowserCommand(.createFolder(spaceId: spaceId, folder: folder, section: .unpinned))
            try applyBrowserCommand(.createTab(spaceId: spaceId, tab: tab, activate: activate && !attemptSplit && surface == nil))
            var split = false
            if attemptSplit, let source {
                splitTab(tab.id, at: source.id, vertical: false, before: false)
                if let groupId = tabManager.tab(for: tab.id)?.groupId,
                   tabManager.folder(id: groupId)?.isSplit == true {
                    split = true
                    rebalanceConversationSplit(tab.id, spaceId: spaceId)
                } else {
                    surface = "dialog"
                }
            }
            if !split {
                try applyBrowserCommand(.moveSidebarItem(
                    spaceId: spaceId, kind: .tab, itemId: tab.id, parentFolderId: folder.id, section: .unpinned, insert: .index(0)
                ))
            }
            context.conversations.register(tab, folderId: folder.id)
            if split { return tab }
            if let surface, let source {
                // The chrome pairs the request with its pending shell by this id: a start that
                // named none gets one, so the shell is never left waiting.
                var data: [String: Any] = [
                    "tabId": tab.id.uuidString,
                    "placement": surface,
                    "sourceTabId": source.id.uuidString,
                    "surfaceRequestId": surfaceRequestId ?? UUID().uuidString
                ]
                bridgeRouter.send(event: "conversationSurfaceRequested", data: data)
            } else if activate {
                tabManager.activateTabRuntime(id: tab.id)
            }
            return tab
        } catch {
            Self.logger.error("start conversation failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The tab a mini, dialog or split surface binds to: the one the chrome captured, or the active
    /// page when the caller named none. Agent tabs never qualify; a named tab that is gone does not
    /// silently rebind to whatever is active now.
    private func conversationSourceTab(_ sourceTabId: UUID?, spaceId: UUID) -> Tab? {
        if let sourceTabId {
            guard let (sid, tab) = context.browserState.durableTab(for: sourceTabId),
                  sid == spaceId, tab.kind != .agent, !tab.isClosed else { return nil }
            return tab
        }
        guard let active = tabManager.activeTab, active.spaceId == spaceId, active.kind != .agent else { return nil }
        return active
    }

    /// The new pane takes a third of the split it just joined: the page it answers about keeps two.
    private func rebalanceConversationSplit(_ tabId: UUID, spaceId: UUID) {
        guard let split = tabManager.activeSplit, let path = conversationSplitPath(split.layout, tabId: tabId) else { return }
        let agentIsFirst = split.layout.subtree(at: path + [false])?.paneIds == [tabId]
        let layout = split.layout.updatingCut(at: path) { _, ratio in
            ratio = agentIsFirst ? 1.0 / 3.0 : 2.0 / 3.0
        }
        _ = try? applyBrowserCommand(.setSplitLayout(spaceId: spaceId, folderId: split.folderId, layout: layout))
    }

    /// The cut that directly holds `tabId` against the pane it was split with.
    private func conversationSplitPath(_ layout: SplitLayout, tabId: UUID, path: [Bool] = []) -> [Bool]? {
        guard case let .split(_, _, first, second) = layout else { return nil }
        if first.paneIds == [tabId] || second.paneIds == [tabId] { return path }
        return conversationSplitPath(first, tabId: tabId, path: path + [false])
            ?? conversationSplitPath(second, tabId: tabId, path: path + [true])
    }

    /// A git worktree on a branch of its own, in Lilo's support folder, so agents never edit each
    /// other's files; nil when git fails, what it left behind removed. Blocks.
    nonisolated private static func makeWorktree(of directory: String) -> String? {
        let id = UUID().uuidString.prefix(8).lowercased()
        let path = URL(fileURLWithPath: BuildIdentity.appSupportDirectory).appending(path: "Worktrees/\(id)").path
        guard GitDiff.run(["worktree", "add", "-b", "lilo/\(id)", path], in: directory, timeout: 120) != nil else {
            removeWorktree(path, of: directory)
            return nil
        }
        return path
    }

    /// Removes a worktree `makeWorktree` made, even a partial one, and its branch. Blocks.
    nonisolated private static func removeWorktree(_ path: String, of directory: String) {
        // Twice: a checkout killed or failed midway leaves its worktree locked as initializing.
        _ = GitDiff.run(["worktree", "remove", "--force", "--force", path], in: directory)
        try? FileManager.default.removeItem(atPath: path)
        _ = GitDiff.run(["worktree", "prune"], in: directory)
        _ = GitDiff.run(["branch", "-D", "lilo/\(URL(fileURLWithPath: path).lastPathComponent)"], in: directory)
    }

    /// The folder holding the conversation's pages, whether its own tab sits there or in a split.
    private func conversationFolderId(for tab: Tab) -> UUID? {
        let spaceId = tab.spaceId ?? tabManager.currentSpaceId ?? UUID()
        if let marked = tabManager.folders(forSpace: spaceId).first(where: { $0.conversationTabId == tab.id })?.id { return marked }
        return tabManager.sidebarTreeItems(forSpace: spaceId).first { $0.kind == .tab && $0.itemId == tab.id }?.parentFolderId
    }

    func showAgentChatView(for tab: Tab) {
        context.conversations.register(tab, folderId: conversationFolderId(for: tab))
        let view = tabManager.agentChatHost.ensureView(for: tab.id)
        showNativeContentView(view, forTabId: tab.id)
        // The composer is in the chrome: typing goes there, not to the empty view under it.
        focusChrome()
    }

    /// The conversations of the restored Spaces, so the Agents badge knows them before they are opened.
    /// Their agents start only when needed.
    func registerRestoredConversations() {
        guard agentsEnabled, let spaces = context.spaceManager?.spaces else { return }
        for space in spaces where !space.isPrivate {
            for tab in tabManager.tabs(forSpace: space.id) where tab.kind == .agent {
                context.conversations.register(tab, folderId: conversationFolderId(for: tab))
            }
        }
    }

    /// The agent tab heading `folder` when it is a conversation's: a split holds it outside the folder.
    func conversationTab(inFolder folder: TabFolder) -> Tab? {
        if let marked = folder.conversationTabId, let tab = tabManager.tab(for: marked), tab.kind == .agent { return tab }
        guard let first = tabManager.sidebarTreeItems(forSpace: folder.spaceId)
            .filter({ $0.kind == .tab && $0.parentFolderId == folder.id })
            .min(by: { $0.sortOrder < $1.sortOrder }),
            let tab = tabManager.tab(for: first.itemId), tab.kind == .agent else { return nil }
        return tab
    }

    /// A conversation is one row, so its menu is a conversation's, not a folder's.
    func showConversationContextMenu(_ tab: Tab, folder: TabFolder, anchorRect: NSRect?) {
        let menu = NSMenu()
        let conversation = context.conversations.conversations[tab.id]
        if conversation?.state == .busy {
            menu.addItem("Stop".localized, icon: .stopAgents) { self.context.conversations.cancel(tab.id) }
        }
        if let cwd = conversation?.cwd ?? tab.cwd, GitDiff.repositoryRoot(containing: cwd) != nil {
            menu.addItem("Review Changes".localized, icon: .showChanges) { self.openChanges(forConversation: tab.id) }
        }
        if tabManager.sidebarTreeItems(forSpace: folder.spaceId).contains(where: { $0.parentFolderId == folder.id && $0.itemId != tab.id }) {
            menu.addItem((folder.isCollapsed ? "Show Pages" : "Hide Pages").localized, icon: folder.isCollapsed ? .openFolder : .closeFolder) {
                self.applyContextMenuStateCommands([.setFolderCollapsed(spaceId: folder.spaceId, folderId: folder.id, isCollapsed: !folder.isCollapsed)])
            }
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem("Close Conversation".localized, icon: .close) { self.closeTabStateFirst(id: tab.id) }
        presentContextMenu(menu, anchorRect: anchorRect)
    }

    /// The folder takes the conversation's title: the tab strip and extensions' tab groups show it.
    func renameConversationFolder(_ conversation: ConversationHost.Conversation) {
        guard let folderId = conversation.folderId, let spaceId = conversation.spaceId,
              let folder = tabManager.folders(forSpace: spaceId).first(where: { $0.id == folderId }) else { return }
        _ = try? applyBrowserCommand(.updateFolder(
            spaceId: spaceId, folderId: folderId, name: conversation.title, color: folder.color, isCollapsed: folder.isCollapsed
        ))
    }

    /// A conversation's agent tab closed: its agent stops, and the folder goes with the pages it held.
    func pruneConversations() {
        for (id, conversation) in context.conversations.conversations where context.browserState.durableTab(for: id).map({ $0.tab.isClosed }) ?? true {
            context.conversations.close(id)
            tabManager.agentChatHost.forget(id)
            guard let folderId = conversation.folderId, let spaceId = conversation.spaceId else { continue }
            let items = tabManager.sidebarTreeItems(forSpace: spaceId)
            guard items.contains(where: { $0.kind == .folder && $0.itemId == folderId }) else { continue }
            // The pages go under the conversation's own entry: Reopen Closed Tab brings the conversation back
            // first, in a folder of the same id, then each page into it.
            var own: RecentlyClosedStack.Entry?
            if let top = context.recentlyClosed.recentEntries.first, case let .savedTab(stored) = top.content, stored.id == id {
                own = context.recentlyClosed.pop()
            }
            let itemById = Dictionary(items.map { ($0.itemId, $0) }, uniquingKeysWith: { first, _ in first })
            for tabId in context.browserState.space(id: spaceId)?.spaceTab.tabIds(inFolder: folderId) ?? [] where tabId != id {
                recordClosedTabForRestore(id: tabId, sidebarItemById: itemById)
            }
            if let own {
                context.recentlyClosed.push(
                    own.content, spaceId: own.spaceId, parentFolderId: own.parentFolderId, section: own.section, sortOrder: own.sortOrder
                )
            }
            _ = try? applyBrowserCommand(.deleteFolderWithTabs(spaceId: spaceId, folderId: folderId))
        }
    }

    /// A closed conversation reopened with ⇧⌘T: its folder back under the same id, so the pages it held return
    /// into it, and the same agent session.
    func reopenConversation(_ stored: StoredTab, spaceId: UUID, folderId: UUID?) -> Tab? {
        let tab = Tab(stored, spaceId: spaceId, groupId: nil)
        let folder = TabFolder(
            id: folderId.flatMap { tabManager.folder(id: $0) == nil ? $0 : nil } ?? UUID(),
            spaceId: spaceId, name: tab.title, color: "#795ceb", isCollapsed: true, conversationTabId: tab.id
        )
        do {
            try applyBrowserCommand(.createFolder(spaceId: spaceId, folder: folder, section: .unpinned))
            try applyBrowserCommand(.createTab(spaceId: spaceId, tab: tab, activate: true))
            try applyBrowserCommand(.moveSidebarItem(
                spaceId: spaceId, kind: .tab, itemId: tab.id, parentFolderId: folder.id, section: .unpinned, insert: .index(0)
            ))
            context.conversations.register(tab, folderId: folder.id)
            tabManager.activateTabRuntime(id: tab.id)
            return tab
        } catch {
            Self.logger.error("reopen conversation failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// A past conversation reopened from the Agents popover: its folder and agent tab back under a
    /// Space that still exists, its thread and agent session restored from the files its close kept.
    /// The tab keeps the closed one's id, which its thread and details files are named after.
    func reopenPastConversation(_ tabId: UUID) -> Tab? {
        guard agentsEnabled, let entry = context.conversations.pastEntry(tabId),
              let agentId = entry["agentId"] as? String else { return nil }
        var spaceId = (entry["spaceId"] as? String).flatMap(UUID.init(uuidString:)).flatMap { id in
            context.spaceManager?.space(with: id).flatMap { $0.isPrivate ? nil : id }
        }
        if spaceId == nil, let current = tabManager.currentSpaceId,
           context.spaceManager?.space(with: current)?.isPrivate == false {
            spaceId = current
        }
        guard let spaceId else { return nil }
        let title = (entry["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "New Conversation".localized
        let tab = Tab(
            id: tabId, title: title, spaceId: spaceId, kind: .agent,
            cwd: entry["cwd"] as? String ?? NSHomeDirectory(),
            customTitle: (entry["title"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            agentId: agentId, agentSessionId: entry["sessionId"] as? String
        )
        let folder = TabFolder(spaceId: spaceId, name: title, color: "#795ceb", isCollapsed: true, conversationTabId: tab.id)
        do {
            try applyBrowserCommand(.createFolder(spaceId: spaceId, folder: folder, section: .unpinned))
            try applyBrowserCommand(.createTab(spaceId: spaceId, tab: tab, activate: true))
            try applyBrowserCommand(.moveSidebarItem(
                spaceId: spaceId, kind: .tab, itemId: tab.id, parentFolderId: folder.id, section: .unpinned, insert: .index(0)
            ))
            context.conversations.register(tab, folderId: folder.id)
            tabManager.activateTabRuntime(id: tab.id)
            return tab
        } catch {
            Self.logger.error("reopen past conversation failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The conversation's changes in a peek over it, on what it changed: the counts its turns show.
    func openChanges(forConversation tabId: UUID) {
        guard let conversation = context.conversations.conversations[tabId] else { return }
        showChanges(for: tabId, since: conversation.checkpoints.lazy.compactMap { $0 }.first)
    }

    /// An HTML or SVG block of the thread, rendered as what it is: a page, opened among the conversation's
    /// pages. Written to Lilo's support folder, so it loads as a file like any local page.
    func previewArtifact(_ code: String, language: String, forConversation tabId: UUID) {
        let folder = URL(fileURLWithPath: BuildIdentity.appSupportDirectory).appending(path: "Agents/Artifacts")
        // Named after its content: previewing the same block again comes back to its page.
        let digest = Data(SHA256.hash(data: Data(code.utf8))).prefix(8).map { String(Int($0) + 0x100, radix: 16).dropFirst() }.joined()
        let file = folder.appending(path: "\(digest).\(language == "svg" ? "svg" : "html")")
        if let open = tabManager.currentTabs.first(where: { !$0.isClosed && $0.url == file }) {
            return activateTabStateFirst(id: open.id)
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try code.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            return Self.logger.error("artifact preview failed: \(error.localizedDescription, privacy: .public)")
        }
        let conversation = context.conversations.conversations[tabId]
        let index = conversation?.folderId.map { folderId in
            tabManager.sidebarTreeItems(forSpace: conversation?.spaceId ?? UUID()).filter { $0.parentFolderId == folderId }.count
        }
        guard let tab = createTabStateFirst(url: file, activate: false, sidebarParentFolderId: conversation?.folderId,
                                            sidebarSection: .unpinned, sidebarIndex: index) else { return }
        tabManager.activateTabRuntime(id: tab.id)
    }

    /// Opens the Ask bar with the active page's selection, so it offers one only when there is one.
    @objc func askAgent(_ sender: Any?) {
        guard agentsEnabled else { return NSSound.beep() }
        guard let tab = tabManager.activeTab, tab.kind == .web, let engine = tabManager.engineTab(for: tab.id) else {
            return bridgeRouter.send(event: "openAskBar", data: ["selection": ""])
        }
        Task {
            let selection = (try? await engine.wkWebView.callAsyncJavaScript(
                "return String(getSelection()).trim()", arguments: [:], in: nil, contentWorld: AgentInput.world
            )) as? String ?? ""
            bridgeRouter.send(event: "openAskBar", data: ["selection": String(selection.prefix(200))])
        }
    }
}

/// The native side of agent tabs: an empty view per tab, which keeps the content area's layout and
/// split panes working while the chrome draws the conversation over it.
@MainActor
final class AgentChatHost {
    private var views: [UUID: NSView] = [:]

    func view(for id: UUID) -> NSView? { views[id] }

    func ensureView(for id: UUID) -> NSView {
        if let view = views[id] { return view }
        let view = NSView()
        views[id] = view
        return view
    }

    func forget(_ id: UUID) {
        views.removeValue(forKey: id)?.removeFromSuperview()
    }
}
