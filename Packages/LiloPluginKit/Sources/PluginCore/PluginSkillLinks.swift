// PluginSkillLinks.swift - namespaced symlinks that expose a plugin's skills to agents while it is enabled.
// They live beside user-owned skills, so foreign links are never replaced or removed.

import Foundation

public struct PluginSkillLinks: Sendable {
    public let root: URL

    public init(root: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".agents/skills", isDirectory: true)) {
        self.root = root
    }

    public static func linkName(skill: String, pluginID: String) -> String {
        let shortName = pluginID.split(separator: ".").last.map(String.init)?.lowercased() ?? pluginID.lowercased()
        return "\(skill)--\(shortName)"
    }

    public func conflicts(for manifest: PluginManifest, pluginFolder: URL) -> [String] {
        manifest.contributes.skills.compactMap { skill in
            let link = linkURL(skill: skill, pluginID: manifest.id)
            guard entryExists(at: link),
                  linkTarget(link) != skillSource(skill: skill, pluginFolder: pluginFolder).standardizedFileURL.path
            else { return nil }
            return link.lastPathComponent
        }
    }

    /// Creates the links that can be created and returns the names blocked by a foreign or user-owned skill.
    @discardableResult
    public func linkSkills(of manifest: PluginManifest, pluginFolder: URL) -> [String] {
        guard !manifest.contributes.skills.isEmpty else { return [] }
        var blocked: [String] = []
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for skill in manifest.contributes.skills {
                let source = skillSource(skill: skill, pluginFolder: pluginFolder).standardizedFileURL
                let link = linkURL(skill: skill, pluginID: manifest.id)
                if entryExists(at: link) {
                    if linkTarget(link) == source.path { continue }
                    blocked.append(link.lastPathComponent)
                    continue
                }
                do {
                    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
                } catch {
                    blocked.append(link.lastPathComponent)
                }
            }
        } catch {
            return manifest.contributes.skills.map { Self.linkName(skill: $0, pluginID: manifest.id) }
        }
        return blocked
    }

    public func unlinkSkills(of manifest: PluginManifest, pluginFolder: URL) {
        for skill in manifest.contributes.skills {
            let link = linkURL(skill: skill, pluginID: manifest.id)
            guard linkTarget(link) == skillSource(skill: skill, pluginFolder: pluginFolder).standardizedFileURL.path else { continue }
            try? FileManager.default.removeItem(at: link)
        }
    }

    private func entryExists(at link: URL) -> Bool {
        FileManager.default.fileExists(atPath: link.path) || linkTarget(link) != nil
    }

    private func linkURL(skill: String, pluginID: String) -> URL {
        root.appendingPathComponent(Self.linkName(skill: skill, pluginID: pluginID), isDirectory: true)
    }

    private func skillSource(skill: String, pluginFolder: URL) -> URL {
        pluginFolder.appendingPathComponent("skills/\(skill)", isDirectory: true)
    }

    private func linkTarget(_ link: URL) -> String? {
        guard let raw = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return nil }
        if raw.hasPrefix("/") { return URL(fileURLWithPath: raw).standardizedFileURL.path }
        return root.appendingPathComponent(raw).standardizedFileURL.path
    }
}
