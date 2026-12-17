#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Installs plugin folders into the user plugins root. Unpacked folders are linked in place so a
/// developer's edits are what Reload picks up; git and tarball installs are copies. Everything
/// lands disabled: trust is the panel's review-and-enable flow, never the transport.
public struct PluginInstaller: Sendable {
    public enum Failure: Error, Equatable {
        case invalidURL
        case invalidPlugin(String?)
        case alreadyInstalled
        case checksumMismatch
        case installFailed

        public var code: String {
            switch self {
            case .invalidURL: return "invalidURL"
            case .invalidPlugin: return "invalidPlugin"
            case .alreadyInstalled: return "alreadyInstalled"
            case .checksumMismatch: return "checksumMismatch"
            case .installFailed: return "installFailed"
            }
        }

        public var detail: String? {
            guard case .invalidPlugin(let detail) = self else { return nil }
            return detail
        }
    }

    public let userRoot: URL

    public init(userRoot: URL) {
        self.userRoot = userRoot
    }

    /// Links an unpacked folder into the user root. The link, not a copy, is the point: a plugin
    /// being authored elsewhere reloads from the same files the author just edited.
    public func installUnpacked(from source: URL) throws -> String {
        let source = source.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw Failure.invalidPlugin(nil)
        }
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent(PluginManifest.fileName).path) else {
            throw Failure.invalidPlugin("lilo-plugin.json is missing")
        }
        let rootPath = userRoot.standardizedFileURL.path + "/"
        if source.path.hasPrefix(rootPath) {
            return (try? PluginManifest.load(at: source))?.id ?? source.lastPathComponent
        }
        let manifest = try loadManifest(at: source)
        let destination = userRoot.appendingPathComponent(manifest.id, isDirectory: true)
        try prepareDestination(destination)
        try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: source)
        return manifest.id
    }

    /// Installs a remote plugin. `https` tarballs may carry a SHA-256 digest; anything else is
    /// treated as a git URL and cloned shallowly. The digest never means trusted — it only proves
    /// the archive is the bytes its source said it was.
    public func installRemote(from text: String, sha256: String?) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              ["https", "file"].contains(scheme) else { throw Failure.invalidURL }
        let digest = sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilo-plugin-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }

        if isTarball(url) {
            let checkout = try await downloadTarball(url, digest: digest, into: temporary)
            return try installCopy(of: checkout)
        }
        if let digest, !digest.isEmpty { throw Failure.invalidURL }
        let checkout = temporary.appendingPathComponent("checkout", isDirectory: true)
        let target = scheme == "file" ? url.path : url.absoluteString
        let clone = await Self.run("/usr/bin/git", ["clone", "--depth", "1", target, checkout.path], timeout: 120)
        guard clone.status == 0 else { throw Failure.installFailed }
        // The installed plugin is a copy of the source tree, not a live repository pulling or
        // pushing from inside Lilo's plugins folder.
        try? FileManager.default.removeItem(at: checkout.appendingPathComponent(".git", isDirectory: true))
        return try installCopy(of: checkout)
    }

    private func isTarball(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return [".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tbz2", ".tar.xz", ".txz"].contains { path.hasSuffix($0) }
    }

    private func downloadTarball(_ url: URL, digest: String?, into temporary: URL) async throws -> URL {
        let archive = temporary.appendingPathComponent("plugin.tar")
        if url.scheme?.lowercased() == "file" {
            do {
                try FileManager.default.copyItem(at: url, to: archive)
            } catch {
                throw Failure.installFailed
            }
        } else {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.installFailed }
            do {
                try data.write(to: archive, options: .atomic)
            } catch {
                throw Failure.installFailed
            }
        }
        if let digest, !digest.isEmpty {
            guard let data = try? Data(contentsOf: archive), SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest else {
                throw Failure.checksumMismatch
            }
        }
        try await validateTarball(archive)
        let extracted = temporary.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)
        let extract = await Self.run("/usr/bin/tar", ["-xf", archive.path, "-C", extracted.path], timeout: 60)
        guard extract.status == 0 else { throw Failure.installFailed }
        return try pluginFolder(in: extracted)
    }

    /// Rejects absolute paths, traversal and links before tar runs. A plugin tarball is just a
    /// folder tree; anything cleverer is not worth the filesystem risk.
    private func validateTarball(_ archive: URL) async throws {
        let listing = await Self.run("/usr/bin/tar", ["-tf", archive.path], timeout: 30)
        let verbose = await Self.run("/usr/bin/tar", ["-tvf", archive.path], timeout: 30)
        guard listing.status == 0, verbose.status == 0, let paths = listing.output, let details = verbose.output else {
            throw Failure.installFailed
        }
        for line in details.split(whereSeparator: \.isNewline) {
            guard let kind = line.first, kind == "-" || kind == "d" else { throw Failure.invalidPlugin("archives with links are not supported") }
        }
        for path in paths.split(whereSeparator: \.isNewline) {
            let components = path.split(separator: "/").map(String.init).filter { $0 != "." && !$0.isEmpty }
            let isRoot = path == "." || path == "./"
            guard isRoot || (!components.isEmpty && !components.contains("..") && !path.hasPrefix("/")) else {
                throw Failure.invalidPlugin("the archive paths are unsafe")
            }
        }
    }

    /// Archives usually hold one top-level folder; a bare one may hold the plugin at its root.
    private func pluginFolder(in extracted: URL) throws -> URL {
        if FileManager.default.fileExists(atPath: extracted.appendingPathComponent(PluginManifest.fileName).path) { return extracted }
        let children = (try? FileManager.default.contentsOfDirectory(
            at: extracted, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        guard children.count == 1, let child = children.first,
              (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
              FileManager.default.fileExists(atPath: child.appendingPathComponent(PluginManifest.fileName).path) else {
            throw Failure.invalidPlugin("lilo-plugin.json is missing")
        }
        return child
    }

    private func installCopy(of checkout: URL) throws -> String {
        let manifest = try loadManifest(at: checkout)
        let destination = userRoot.appendingPathComponent(manifest.id, isDirectory: true)
        try prepareDestination(destination)
        do {
            try FileManager.default.copyItem(at: checkout, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw Failure.installFailed
        }
        return manifest.id
    }

    private func loadManifest(at folder: URL) throws -> PluginManifest {
        do {
            return try PluginManifest.load(at: folder)
        } catch let error as PluginManifestError {
            throw Failure.invalidPlugin(error.reason)
        } catch {
            throw Failure.invalidPlugin(nil)
        }
    }

    private func prepareDestination(_ destination: URL) throws {
        try FileManager.default.createDirectory(at: userRoot, withIntermediateDirectories: true)
        // `fileExists` follows symlinks, so a broken link would otherwise fall through to a failed create.
        guard (try? FileManager.default.attributesOfItem(atPath: destination.path)) == nil else { throw Failure.alreadyInstalled }
    }

    /// A small process runner with a hard deadline, in the shape AgentClientConfig uses: arguments
    /// stay arrays, never a shell line, and output exists only for diagnostics.
    static func run(_ executable: String, _ arguments: [String], timeout: Double) async -> (status: Int32, output: String?) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice
                let exited = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in exited.signal() }
                guard (try? process.run()) != nil else { return continuation.resume(returning: (-1, nil)) }
                guard exited.wait(timeout: .now() + timeout) == .success else {
                    kill(process.processIdentifier, SIGKILL)
                    return continuation.resume(returning: (-1, nil))
                }
                // A background child holding the pipe open must not keep the installer waiting:
                // take what is there, never wait for its end.
                let reader = pipe.fileHandleForReading.fileDescriptor
                _ = fcntl(reader, F_SETFL, O_NONBLOCK)
                var buffer = [UInt8](repeating: 0, count: 65_536)
                let count = unsafe read(reader, &buffer, buffer.count)
                continuation.resume(returning: (process.terminationStatus, count > 0 ? String(bytes: buffer[..<count], encoding: .utf8) : ""))
            }
        }
    }
}
