import Foundation
import PureMouseKit
import Testing
@testable import PureMouseAppSupport

// `{"open": …}` (#162) as Settings reads, names and writes it.

@Test func anOpenBindingReadsAsOpen() {
    #expect(ButtonAction(json: ["open": "com.apple.Notes"]) == .open("com.apple.Notes"))
    // A table that also names a trigger is a table, as Kit reads it.
    #expect(ButtonAction(json: ["click": ["open": "~/Downloads"]]) == .gesture)
}

@Test func anOpenRowNamesWhatItOpens() {
    #expect(ButtonAction.open("com.apple.Notes").label == "Open: Notes")
    #expect(ButtonAction.open("/Applications/Safari.app").label == "Open: Safari")
    #expect(ButtonAction.open("~/Downloads").label == "Open: Downloads")
    #expect(ButtonAction.open("~").label == "Open: ~")
    #expect(ButtonAction.open("https://www.example.com/a/b").label == "Open: www.example.com")
    #expect(ButtonAction.open("obsidian://open?vault=Notes").label == "Open: obsidian")
    // A value Kit would reject is shown as written, so the row still says what the file holds.
    #expect(ButtonAction.open("Notes").label == "Open: Notes")
    #expect(ButtonAction.open("").label == "Open")
}

@Test func anOpenBindingIsWrittenAsItsObject() throws {
    var config = ConfigTree()
    config.bind("back", to: .open("com.apple.Notes"))
    #expect(config.root as NSDictionary == ["buttons": ["back": ["open": "com.apple.Notes"]]] as NSDictionary)
    #expect(config.binding("back") == .open("com.apple.Notes"))
    config.bind("gesture", direction: "up", to: .open("https://example.com"))
    #expect(config.string(["buttons", "gesture", "up", "open"]) == "https://example.com")
    #expect(ButtonAction.open("~/Downloads").json as? [String: String] == ["open": "~/Downloads"])
    // What Settings writes, Kit reads.
    let kit = try JSONDecoder().decode(Config.self, from: config.data())
    guard case .action(let back) = kit.bindings[0x0053] else { Issue.record("back"); return }
    #expect(back == .open(.app("com.apple.Notes")))
}

@Test func openingIsNotRunningACommand() throws {
    // An imported file's "This file runs commands" counts scripts (shell and AppleScript) only.
    let tree = try ConfigTree(data: Data(#"{"buttons": {"back": {"open": "com.apple.Notes"}, "forward": {"run": "true"}}}"#.utf8))
    #expect(tree.runCommandCount == 1)
}
