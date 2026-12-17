// PluginValidator.swift - the dev-time manifest + handshake probe behind `lilo-plugin validate`.

import Foundation

public enum PluginValidationError: Error, Equatable, Sendable {
    case handshakeFailed(String)

    public var message: String {
        switch self {
        case .handshakeFailed(let detail): return "handshake failed: \(detail)"
        }
    }
}

/// What validation learned, stable enough for the CLI's `--json` output to be scripted against.
public struct PluginValidationReport: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let version: String
    public let capabilities: [String]
    public let declaredTools: [String]
    public let handshakeTools: [String]
    public let settings: [String]
    public let skills: [String]
    public let warnings: [String]
}

public enum PluginValidator {
    /// Loads the manifest strictly, spawns the sidecar against a throwaway support folder, and
    /// handshakes it. Nothing is enabled and every host-ward call is refused as ungranted.
    public static func validate(pluginRoot: URL) async throws -> PluginValidationReport {
        let manifest = try PluginManifest.load(at: pluginRoot)
        let support = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilo-plugin-validate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: support) }

        let granted = manifest.capabilities.map { JSONValue.string($0.rawValue) }
        let session = PluginSession(manifest: manifest, pluginRoot: pluginRoot, initializeParams: {
            ["supportDir": .string(support.path), "capabilities": .array(granted),
             "home": .string(FileManager.default.homeDirectoryForCurrentUser.path)]
        })
        await session.set(onRequest: { _, _ in .failure(.capabilityNotGranted) }, onExit: {})
        let ready: PluginReady
        do {
            ready = try await session.start()
        } catch {
            throw PluginValidationError.handshakeFailed(describe(error))
        }
        await session.stop()

        var warnings: [String] = []
        let declared = manifest.contributes.tools.map(\.name)
        let handshake = ready.tools.map(\.name)
        if Set(declared) != Set(handshake) {
            warnings.append(
                "handshake tools [\(handshake.joined(separator: ", "))] differ from manifest tools [\(declared.joined(separator: ", "))]"
            )
        }
        for (label, names) in [("manifest", declared), ("handshake", handshake)] where Set(names).count != names.count {
            warnings.append("\(label) tool names are not unique")
        }
        return PluginValidationReport(
            id: manifest.id, title: manifest.title, version: manifest.version,
            capabilities: manifest.capabilities.map(\.rawValue), declaredTools: declared, handshakeTools: handshake,
            settings: manifest.contributes.settings.map(\.name), skills: manifest.contributes.skills,
            warnings: warnings
        )
    }

    public static func describe(_ error: Error) -> String {
        if let error = error as? PluginManifestError { return error.reason }
        if let error = error as? PluginValidationError { return error.message }
        return String(describing: error)
    }
}
