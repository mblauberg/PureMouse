import Foundation
import PureMouseKit
import Testing
@testable import PureMouseAppSupport

// Menu Item (#162) as Settings reads, names and writes it: `{"menu": […]}`.

@Test func aMenuItemBindingReadsAndNamesItsItem() {
    #expect(ButtonAction(json: ["menu": ["Format", "Font", "Bold"]]) == .menuItem(["Format", "Font", "Bold"]))
    #expect(ButtonAction.menuItem(["Format", "Font", "Bold"]).label == "Menu Item: Bold")
    #expect(ButtonAction.menuItem(["Edit", " Find… "]).label == "Menu Item: Find…")
    #expect(ButtonAction.menuItem(["Window", String(repeating: "a", count: 40)]).label
        == "Menu Item: " + String(repeating: "a", count: 23) + "…")
    #expect(ButtonAction.menuItem([]).label == "Menu Item")
    #expect(ButtonAction.menuItem(["Edit", " "]).label == "Menu Item")
    // Titles that are not all text are no menu path Settings can show.
    #expect(ButtonAction(json: ["menu": ["Edit", 3] as [Any]]) == .named("?"))
}

@Test func aMenuItemBindingIsWrittenAsItsObject() throws {
    var config = ConfigTree()
    let path = ["Format", "Font", "Bold"]
    config.bind("back", to: .menuItem(path))
    #expect(config.root as NSDictionary == ["buttons": ["back": ["menu": path]]] as NSDictionary)
    #expect(config.binding("back") == .menuItem(path))
    config.bind("gesture", direction: "up", to: .menuItem(["Edit", "Copy"]))
    #expect(config[["buttons", "gesture", "up", "menu"]] as? [String] == ["Edit", "Copy"])
    config.setThumbWheel("left", to: .menuItem(["View", "Zoom Out"]), at: ["thumbWheel"])
    #expect(config[["thumbWheel", "left", "menu"]] as? [String] == ["View", "Zoom Out"])
    #expect(ButtonAction.menuItem(["A", "B"]).json as? [String: [String]] == ["menu": ["A", "B"]])
    // What Settings writes, Kit reads.
    let kit = try JSONDecoder().decode(Config.self, from: config.data())
    guard case .action(let back) = kit.bindings[0x0053] else { Issue.record("back"); return }
    #expect(back == .menuItem(path))
}

@Test func choosingAMenuItemIsNotRunningACommand() throws {
    let tree = try ConfigTree(data: Data(#"{"buttons": {"back": {"menu": ["Edit", "Copy"]}, "forward": {"run": "true"}}}"#.utf8))
    #expect(tree.runCommandCount == 1)
}
