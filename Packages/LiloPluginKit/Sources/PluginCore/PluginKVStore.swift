import Foundation

/// The `storage:kv` surface: one JSON object in the plugin's support folder, written only by
/// the host. Keeping the writes here makes them atomic and serial for every sidecar call.
public final class PluginKVStore: @unchecked Sendable {
    private let file: URL
    private let lock = NSLock()

    public init(root: URL) {
        file = root.appendingPathComponent("storage.json")
    }

    public func value(for key: String) throws -> JSONValue {
        try validate(key)
        return try lock.withLock { try object()[key] ?? .null }
    }

    public func set(_ value: JSONValue, for key: String) throws {
        try validate(key)
        try lock.withLock {
            var object = try object()
            object[key] = value
            try write(object)
        }
    }

    public func delete(_ key: String) throws {
        try validate(key)
        try lock.withLock {
            var object = try object()
            object.removeValue(forKey: key)
            try write(object)
        }
    }

    private func validate(_ key: String) throws {
        guard !key.isEmpty, key.utf8.count <= 256 else {
            throw PluginRequestError.invalidParams("A storage key is 1 to 256 UTF-8 bytes")
        }
    }

    /// The store file is host-written JSON. Anything else is treated as corruption rather
    /// than silently dropping a plugin's state.
    private func object() throws -> [String: JSONValue] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        guard let raw = try? JSONSerialization.jsonObject(with: data), let object = raw as? [String: Any] else {
            throw PluginRequestError.invalidParams("The plugin key-value store is corrupt")
        }
        return object.mapValues { JSONValue(any: $0) }
    }

    private func write(_ object: [String: JSONValue]) throws {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(
                withJSONObject: object.mapValues(\.anyObject), options: [.sortedKeys, .withoutEscapingSlashes]
            )
            try data.write(to: file, options: .atomic)
        } catch {
            throw PluginRequestError.invalidParams("The plugin key-value store cannot be written")
        }
    }
}
