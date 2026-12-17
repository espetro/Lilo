// PluginCatalog.swift - the json-render spec a plugin may render in a notch panel.
// Validation lives in the portable core so manifest files and live updates obey one contract.

import Foundation
import JSONRenderCore

public enum PluginCatalog {
    private static let maximumDepth = 12
    private static let maximumNodes = 200

    private static let catalog = Catalog(
        name: "lilo-panel",
        components: [
            CatalogComponent(name: "text", description: "A paragraph of text", props: [
                CatalogProperty(name: "text", type: "string", required: true)
            ]),
            CatalogComponent(name: "badge", description: "A small status badge", props: [
                CatalogProperty(name: "text", type: "string", required: true)
            ]),
            CatalogComponent(name: "row", description: "A horizontal flex container"),
            CatalogComponent(name: "column", description: "A vertical flex container"),
            CatalogComponent(name: "button", description: "A button that emits press", props: [
                CatalogProperty(name: "title", type: "string", required: true)
            ]),
            CatalogComponent(name: "input", description: "A text field that emits commit", props: [
                CatalogProperty(name: "name", type: "string", required: true),
                CatalogProperty(name: "placeholder", type: "string"),
                CatalogProperty(name: "value", type: "any")
            ])
        ],
        actions: [
            CatalogAction(name: "panelAction", description: "Forward an action to the plugin", params: [
                CatalogProperty(name: "action", type: "string", required: true)
            ])
        ]
    )

    public static func isValid(_ value: JSONValue) -> Bool {
        guard case .object(let object) = value,
              Set(object.keys).isSubset(of: ["root", "elements", "state"]),
              object["state"].map({ if case .object = $0 { return true } else { return false } }) ?? true
        else { return false }

        let renderJSON = renderValue(value)
        guard case .object(let rawElements)? = renderJSON["elements"],
              rawElements.count <= maximumNodes,
              rawElements.values.allSatisfy({ $0.objectValue != nil })
        else { return false }

        let structural = validateSpecJSON(renderJSON, options: ValidateSpecOptions(
            checkOrphans: true,
            limits: ValidateSpecLimits(maxDepth: maximumDepth, maxVisits: maximumNodes)
        ))
        guard structural.valid,
              !structural.issues.contains(where: { $0.code == .orphanedElement }),
              let spec = renderJSON.decoded(as: Spec.self),
              validateCatalog(spec, catalog: catalog).isEmpty
        else { return false }

        for (key, element) in spec.elements {
            guard let raw = rawElements[key]?.objectValue, isValidElement(element, raw: raw) else { return false }
        }
        return hasValidTree(spec)
    }

    private static func isValidElement(_ element: UIElement, raw: [String: JSONRenderCore.JSONValue]) -> Bool {
        guard Set(raw.keys).isSubset(of: ["type", "props", "children", "visible", "on", "repeat"]),
              raw["repeat"].map({ $0.objectValue.map { Set($0.keys).isSubset(of: ["statePath", "key"]) } ?? false }) ?? true
        else { return false }
        let props = element.props
        let noChildren = element.children?.isEmpty ?? true
        func nonEmpty(_ key: String) -> Bool {
            guard case .string(let text)? = props[key] else { return false }
            return !text.isEmpty
        }
        func optionalString(_ key: String) -> Bool {
            guard let value = props[key] else { return true }
            if case .string = value { return true }
            return false
        }
        switch element.type {
        case "text", "badge":
            return Set(props.keys) == ["text"] && nonEmpty("text") && noChildren
        case "row", "column":
            return props.isEmpty && !(element.children ?? []).isEmpty
        case "button":
            return Set(props.keys) == ["title"] && nonEmpty("title") && noChildren
                && isValidEvents(element.on, allowed: ["press"], required: "press")
        case "input":
            guard Set(props.keys).isSubset(of: ["name", "placeholder", "value"]),
                  case .string(let name)? = props["name"], !name.isEmpty,
                  !name.contains("/"), !name.contains("~"),
                  optionalString("placeholder"), noChildren,
                  isValidEvents(element.on, allowed: ["commit"], required: nil)
            else { return false }
            if let value = props["value"] {
                switch value {
                case .string:
                    break
                case .object(let binding):
                    guard Set(binding.keys) == ["$bindState"],
                          binding["$bindState"]?.stringValue == "/inputs/\(name)"
                    else { return false }
                default:
                    return false
                }
            }
            return true
        default:
            return false
        }
    }

    private static func isValidEvents(_ on: [String: ActionBindingList]?, allowed: Set<String>, required: String?) -> Bool {
        guard let on else { return required == nil }
        if let required, on[required] == nil { return false }
        return on.allSatisfy { event, list in
            guard allowed.contains(event), case .actionBinding(let binding) = list,
                  binding.action == "panelAction",
                  binding.confirm == nil, binding.onSuccess == nil, binding.onError == nil, binding.preventDefault == nil,
                  let params = binding.params, Set(params.keys) == ["action"],
                  case .value(.string(let action))? = params["action"], !action.isEmpty
            else { return false }
            return true
        }
    }

    /// Walks the render tree, rejecting cycles and charging every repeated copy against the node cap.
    private static func hasValidTree(_ spec: Spec) -> Bool {
        var budget = maximumNodes
        var reachable = Set<String>()

        func walk(_ key: String, repeatBasePath: String?, ancestors: Set<String>, depth: Int, copies: Int) -> Bool {
            guard depth <= maximumDepth, copies > 0, budget >= copies,
                  !ancestors.contains(key), let element = spec.elements[key] else { return false }
            budget -= copies
            reachable.insert(key)
            var childCopies = copies
            var childBase = repeatBasePath
            if let repeatSpec = element.repeat {
                guard let path = resolveRepeatStatePath(repeatSpec.statePath, repeatBasePath: repeatBasePath)
                else { return false }
                childBase = resolveRepeatItemStatePath(path, index: 0)
                if let state = spec.state {
                    guard case .array(let items)? = getByPath(state, path) else { return false }
                    childCopies = copies * max(1, items.count)
                }
            }
            let nextAncestors = ancestors.union([key])
            for child in element.children ?? [] {
                guard walk(child, repeatBasePath: childBase, ancestors: nextAncestors, depth: depth + 1, copies: childCopies) else { return false }
            }
            return true
        }

        guard walk(spec.root, repeatBasePath: nil, ancestors: [], depth: 1, copies: 1) else { return false }
        return reachable.count == spec.elements.count
    }

    private static func renderValue(_ value: JSONValue) -> JSONRenderCore.JSONValue {
        switch value {
        case .string(let value): return .string(value)
        case .number(let value): return .number(value)
        case .bool(let value): return .bool(value)
        case .array(let value): return .array(value.map(renderValue))
        case .object(let value): return .object(value.mapValues(renderValue))
        case .null: return .null
        }
    }
}
