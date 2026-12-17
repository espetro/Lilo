#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import XCTest
@testable import PluginCore
import TestingSupport

final class PluginInstallerTests: XCTestCase {
    private var root: URL!
    private var userRoot: URL { root.appendingPathComponent("user", isDirectory: true) }
    private var installer: PluginInstaller { PluginInstaller(userRoot: userRoot) }

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lilo-plugin-installer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: userRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    func testLoadUnpackedLinksTheFolderAndRefusesADuplicate() throws {
        let external = root.appendingPathComponent("external", isDirectory: true)
        try StubPlugin.write(at: external)

        let id = try installer.installUnpacked(from: external)
        XCTAssertEqual(id, "app.lilo.test.stub")
        let link = userRoot.appendingPathComponent(id)
        let attributes = try FileManager.default.attributesOfItem(atPath: link.path)
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeSymbolicLink)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), external.path)

        XCTAssertThrowsError(try installer.installUnpacked(from: external)) { error in
            XCTAssertEqual(error as? PluginInstaller.Failure, .alreadyInstalled)
        }
    }

    func testTarballInstallCopiesThePluginAndVerifiesSHA256() async throws {
        let archive = try makeTarball()
        let digest = SHA256.hash(data: try Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()

        let id = try await installer.installRemote(from: archive.absoluteString, sha256: digest)
        XCTAssertEqual(id, "app.lilo.test.stub")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: userRoot.appendingPathComponent("app.lilo.test.stub/lilo-plugin.json").path
        ))
        let attributes = try FileManager.default.attributesOfItem(atPath: userRoot.appendingPathComponent(id).path)
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeDirectory)

        try FileManager.default.removeItem(at: userRoot.appendingPathComponent(id))
        do {
            _ = try await installer.installRemote(from: archive.absoluteString, sha256: String(repeating: "0", count: 64))
            XCTFail("expected a checksum mismatch")
        } catch {
            XCTAssertEqual(error as? PluginInstaller.Failure, .checksumMismatch)
        }
    }

    func testTarballWithALinkIsRejectedBeforeExtraction() async throws {
        let archive = try makeTarball { plugin in
            try FileManager.default.createSymbolicLink(
                at: plugin.appendingPathComponent("outside"),
                withDestinationURL: URL(fileURLWithPath: "/tmp")
            )
        }
        do {
            _ = try await installer.installRemote(from: archive.absoluteString, sha256: nil)
            XCTFail("expected invalidPlugin")
        } catch {
            guard case .invalidPlugin = error as? PluginInstaller.Failure else {
                return XCTFail("expected invalidPlugin, got \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: userRoot.appendingPathComponent("app.lilo.test.stub").path))
    }


    func testTarballWithTraversalIsRejectedBeforeExtraction() async throws {
        // A one-entry gzip tar whose only file is `../evil.txt`.
        let archive = root.appendingPathComponent("evil.tar.gz")
        let base64 = "H4sIAMhpD2sC/+3RMQ6CQBAF0DkKJ1gJWfA8FBYmVLIQj+9CRewlIb7X/MlvfjEp3R7rc0rlXeJX2mrIec/qO6t8uLf+PvRdNG2cYJnL+KqT8Z+25wcAAAAAAAAAAACX8wFCKvvgACgAAA=="
        try Data(base64Encoded: base64)!.write(to: archive)

        do {
            _ = try await installer.installRemote(from: archive.absoluteString, sha256: nil)
            XCTFail("expected invalidPlugin")
        } catch {
            guard case .invalidPlugin = error as? PluginInstaller.Failure else {
                return XCTFail("expected invalidPlugin, got \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("evil.txt").path))
    }

    func testGitURLInstallCopiesAShallowCheckout() async throws {
        let repository = root.appendingPathComponent("repository", isDirectory: true)
        try StubPlugin.write(at: repository)
        try run("/usr/bin/git", ["init"], in: repository)
        try run("/usr/bin/git", ["add", "."], in: repository)
        try run("/usr/bin/git", ["-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-m", "plugin"], in: repository)

        let id = try await installer.installRemote(from: repository.absoluteString, sha256: nil)
        XCTAssertEqual(id, "app.lilo.test.stub")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: userRoot.appendingPathComponent("app.lilo.test.stub/bin/stub.sh").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: userRoot.appendingPathComponent("app.lilo.test.stub/.git").path
        ))
    }

    func testRejectsAnUnsupportedURL() async {
        do {
            _ = try await installer.installRemote(from: "not a url", sha256: nil)
            XCTFail("expected invalidURL")
        } catch {
            XCTAssertEqual(error as? PluginInstaller.Failure, .invalidURL)
        }
    }

    private func makeTarball(mutate: ((URL) throws -> Void)? = nil) throws -> URL {
        let stage = root.appendingPathComponent("stage-\(UUID().uuidString)", isDirectory: true)
        let plugin = stage.appendingPathComponent("plugin", isDirectory: true)
        try StubPlugin.write(at: plugin)
        try mutate?(plugin)
        let archive = root.appendingPathComponent("plugin-\(UUID().uuidString).tar.gz")
        try run("/usr/bin/tar", ["-czf", archive.path, "-C", stage.path, "plugin"], in: root)
        return archive
    }

    @discardableResult
    private func run(_ executable: String, _ arguments: [String], in directory: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "PluginInstallerTests", code: Int(process.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: output
            ])
        }
        return output
    }
}
