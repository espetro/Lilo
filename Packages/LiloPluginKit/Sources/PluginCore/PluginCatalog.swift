// PluginCatalog.swift - the declarative view tree a plugin may render in a notch panel.
// Validation lives in the portable core so manifest files and live updates obey one contract.

import Foundation

public enum PluginCatalog {
    private static let keys: [String: Set<String>] = [
        "text": ["type", "text"],
        "badge": ["type", "text"],
        "row": ["type", "children"],
        "column": ["type", "children"],
        "button": ["type", "title", "action"],
        "input": ["type", "name", "placeholder", "value", "action"]
    ]
    private static let maximumDepth = 12
    private static let maximumNodes = 200

    public static func isValid(_ value: JSONValue) -> Bool {
        var nodes = 0
        return isValidNode(value, depth: 0, nodes: &nodes)
    }

    private static func isValidNode(_ value: JSONValue, depth: Int, nodes: inout Int) -> Bool {
        guard depth <= maximumDepth, nodes < maximumNodes,
              case .object(let object) = value,
              case .string(let type)? = object["type"], let allowed = keys[type],
              Set(object.keys).isSubset(of: allowed) else { return false }
        nodes += 1
        func string(_ key: String, required: Bool = true) -> Bool {
            guard let value = object[key] else { return !required }
            if case .string(let text) = value { return required ? !text.isEmpty : true }
            return false
        }
        switch type {
        case "text", "badge":
            return string("text")
        case "button":
            return string("title") && string("action")
        case "input":
            return string("name") && string("placeholder", required: false)
                && string("value", required: false) && string("action", required: false)
        default:
            guard case .array(let children)? = object["children"], !children.isEmpty else { return false }
            return children.allSatisfy { isValidNode($0, depth: depth + 1, nodes: &nodes) }
        }
    }
}
