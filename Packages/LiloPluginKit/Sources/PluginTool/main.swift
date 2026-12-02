import Foundation
import PluginCore

func usage() -> String {
    "usage: lilo-plugin validate <plugin-folder> [--json]"
}

func write(_ string: String, stderr: Bool = false) {
    let data = Data(string.utf8)
    let handle = stderr ? FileHandle.standardError : FileHandle.standardOutput
    handle.write(data)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2, arguments[0] == "validate" else {
    write(usage() + "\n", stderr: true)
    exit(2)
}
let json = arguments.contains("--json")
let paths = arguments.dropFirst().filter { $0 != "--json" }
guard paths.count == 1 else {
    write(usage() + "\n", stderr: true)
    exit(2)
}

let root = URL(fileURLWithPath: paths[0], isDirectory: true).standardizedFileURL
do {
    let report = try await PluginValidator.validate(pluginRoot: root)
    if json {
        let data = try JSONEncoder.withPrettyOutput.encode(report)
        write(String(decoding: data, as: UTF8.self) + "\n")
    } else {
        write("valid \(report.id) (\(report.title)) \(report.version)\n")
        write("capabilities: \(report.capabilities.isEmpty ? "none" : report.capabilities.joined(separator: ", "))\n")
        write("tools: \(report.declaredTools.isEmpty ? "none" : report.declaredTools.joined(separator: ", "))\n")
        if !report.skills.isEmpty { write("skills: \(report.skills.joined(separator: ", "))\n") }
        for warning in report.warnings { write("warning: \(warning)\n") }
    }
    exit(0)
} catch {
    write("invalid: \(PluginValidator.describe(error))\n", stderr: true)
    exit(1)
}

private extension JSONEncoder {
    static var withPrettyOutput: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
