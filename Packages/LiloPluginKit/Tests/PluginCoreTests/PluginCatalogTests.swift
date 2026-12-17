import XCTest
@testable import PluginCore

final class PluginCatalogTests: XCTestCase {
    private func valid(_ object: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(PluginCatalog.isValid(JSONValue(any: object)), "expected valid spec", file: file, line: line)
    }

    private func invalid(_ object: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(PluginCatalog.isValid(JSONValue(any: object)), "expected invalid spec: \(object)", file: file, line: line)
    }

    private func leaf(_ type: String = "text", _ text: String = "Ready") -> [String: Any] {
        ["type": type, "props": ["text": text]]
    }

    private func tasksSpec() -> [String: Any] {
        [
            "root": "root",
            "elements": [
                "root": ["type": "column", "children": ["inputRow", "empty"]],
                "inputRow": ["type": "row", "children": ["taskInput", "addButton"]],
                "taskInput": [
                    "type": "input",
                    "props": ["name": "task", "placeholder": "Add a task", "value": ["$bindState": "/inputs/task"]],
                    "on": ["commit": ["action": "panelAction", "params": ["action": "add"]]]
                ],
                "addButton": [
                    "type": "button",
                    "props": ["title": "Add"],
                    "on": ["press": ["action": "panelAction", "params": ["action": "add"]]]
                ],
                "empty": leaf()
            ],
            "state": ["inputs": ["task": ""]]
        ]
    }

    func testAcceptsFlatSpecsWithAndWithoutState() {
        valid(["root": "root", "elements": ["root": leaf()]])
        valid(tasksSpec())
    }

    func testRejectsTheLegacyNestedTreeAndUnknownTopLevelKeys() {
        invalid(["type": "text", "text": "Ready"])
        invalid(["root": "root", "elements": ["root": leaf()], "extra": true])
        var badState = tasksSpec()
        badState["state"] = ["inputs"]
        invalid(badState)
    }

    func testRejectsUnknownComponentsAndActions() {
        invalid(["root": "root", "elements": ["root": leaf("html", "<b>hi</b>")]])

        var spec = tasksSpec()
        var elements = spec["elements"] as! [String: Any]
        elements["addButton"] = [
            "type": "button",
            "props": ["title": "Add"],
            "on": ["press": ["action": "runScript", "params": ["action": "add"]]]
        ]
        spec["elements"] = elements
        invalid(spec)
    }

    func testEnforcesComponentPropsAndEvents() {
        invalid(["root": "root", "elements": ["root": leaf("text", "")]])
        invalid(["root": "root", "elements": ["root": ["type": "text", "props": ["text": 42]]]])
        invalid(["root": "root", "elements": ["root": ["type": "text", "props": ["text": "hi", "color": "red"]]]])
        invalid(["root": "root", "elements": ["root": ["type": "column", "props": ["gap": 8], "children": ["a"]], "a": leaf()]])
        invalid(["root": "root", "elements": ["root": ["type": "row", "children": []]]])
        invalid(["root": "root", "elements": ["root": ["type": "text", "props": ["text": "hi"], "children": ["root"]]]])
        invalid(["root": "root", "elements": ["root": ["type": "button", "props": ["title": "Add"]]]])
        invalid(["root": "root", "elements": ["root": ["type": "button", "props": ["title": ""], "on": ["press": ["action": "panelAction", "params": ["action": "add"]]]]]])
        invalid(["root": "root", "elements": ["root": ["type": "button", "props": ["title": "Add"], "on": ["press": ["action": "panelAction", "params": ["action": ""]]]]]])
        invalid(["root": "root", "elements": ["root": ["type": "button", "props": ["title": "Add"], "on": ["press": ["action": "panelAction", "params": ["action": "add"], "confirm": ["title": "Sure?", "message": "Really?"]]]]]])
        invalid(["root": "root", "elements": ["root": ["type": "input", "props": ["name": "task", "value": ["$bindState": "/other/task"]]]]])
        invalid(["root": "root", "elements": ["root": ["type": "input", "props": ["name": "task", "value": 3]]]])
        invalid(["root": "root", "elements": ["root": ["type": "input", "props": ["name": "task", "placeholder": 3]]]])
        invalid(["root": "root", "elements": ["root": ["type": "input", "props": ["name": "task", "value": "literal"]]]])
        invalid(["root": "root", "elements": ["root": ["type": "input", "props": ["name": "task", "placeholder": "Add"]]]])
    }

    func testRejectsAnInputNamedProto() {
        // Upstream refuses to write a state path with a __proto__ segment, so such an input
        // would type locally and never reach inputValues.
        invalid(["root": "root", "elements": ["root": ["type": "input", "props": ["name": "__proto__", "value": ["$bindState": "/inputs/__proto__"]]]]])
    }

    func testRejectsAProtoElementKey() {
        // The chrome copies elements into a plain object, where the key __proto__ would mutate the
        // prototype instead of adding an element, so it is never a valid element key.
        invalid(["root": "root", "elements": ["root": leaf(), "__proto__": leaf()]])
        invalid([
            "root": "root",
            "elements": [
                "root": ["type": "column", "children": ["__proto__"]],
                "__proto__": leaf()
            ]
        ])
        valid(["root": "root", "elements": ["root": leaf()]])
    }

    func testRejectsWatchAndSlots() {
        var spec = tasksSpec()
        var elements = spec["elements"] as! [String: Any]
        var input = elements["taskInput"] as! [String: Any]
        input["watch"] = ["/inputs/task": ["action": "panelAction", "params": ["action": "add"]]]
        elements["taskInput"] = input
        spec["elements"] = elements
        invalid(spec)

        invalid([
            "root": "root",
            "elements": [
                "root": ["type": "column", "slots": ["header": ["title"]]],
                "title": leaf()
            ]
        ])
    }

    func testRejectsRepeat() {
        invalid([
            "root": "root",
            "elements": [
                "root": ["type": "column", "children": ["row"]],
                "row": ["type": "row", "repeat": ["statePath": "/items"], "children": ["label"]],
                "label": leaf()
            ],
            "state": ["items": [1, 2, 3]]
        ])

        // The nested shape is the bypass a repeat accounting walk would miss: the first outer
        // item holds an empty array and the later ones hold a hundred each.
        let inner = Array(repeating: 1, count: 100)
        let groups = [["items": []]] + Array(repeating: ["items": inner], count: 9)
        invalid([
            "root": "root",
            "elements": [
                "root": ["type": "column", "children": ["outer"]],
                "outer": ["type": "row", "repeat": ["statePath": "/groups"], "children": ["inner"]],
                "inner": ["type": "row", "repeat": ["statePath": ["$item": "items"]], "children": ["label"]],
                "label": leaf()
            ],
            "state": ["groups": groups]
        ])
    }

    func testRejectsCyclesOrphansAndMissingChildren() {
        invalid([
            "root": "a",
            "elements": [
                "a": ["type": "column", "children": ["b"]],
                "b": ["type": "column", "children": ["a"]]
            ]
        ])
        invalid(["root": "root", "elements": ["root": leaf(), "orphan": leaf()]])
        invalid(["root": "root", "elements": ["root": ["type": "column", "children": ["missing"]]]])
    }

    func testKeepsTheTwelveLevelDepthCapAndTwoHundredNodeCap() {
        var chain: [String: Any] = [:]
        for level in 1...12 {
            chain["n\(level)"] = level == 12 ? leaf() : ["type": "column", "children": ["n\(level + 1)"]]
        }
        valid(["root": "n1", "elements": chain])
        chain["n13"] = leaf()
        chain["n12"] = ["type": "column", "children": ["n13"]]
        invalid(["root": "n1", "elements": chain])

        var wide: [String: Any] = [:]
        for index in 0..<199 { wide["t\(index)"] = leaf() }
        wide["root"] = ["type": "column", "children": (0..<199).map { "t\($0)" }]
        valid(["root": "root", "elements": wide])
        wide["t199"] = leaf()
        wide["root"] = ["type": "column", "children": (0..<200).map { "t\($0)" }]
        invalid(["root": "root", "elements": wide])
    }

    func testSharedElementReferencesExceedingNodeCapAreRejected() {
        // The same leaf under two columns is 302 visits, over the upstream maxVisits limit of 200.
        var wide: [String: Any] = [:]
        for index in 0..<150 { wide["t\(index)"] = leaf() }
        wide["root2"] = ["type": "column", "children": (0..<150).map { "t\($0)" }]
        wide["root"] = ["type": "column", "children": ["root2"] + (0..<150).map { "t\($0)" }]
        invalid(["root": "root", "elements": wide])
    }
}
