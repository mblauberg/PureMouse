import Foundation
import PureMouseKit
import Testing
@testable import PureMouseAppSupport

// `{"runShortcut": …}` (#162) as Settings reads, names and writes it, and the list it chooses from.

@Test func aRunShortcutBindingReadsAndNamesItsShortcut() {
    #expect(ButtonAction(json: ["runShortcut": "Start Focus"]) == .runShortcut("Start Focus"))
    #expect(ButtonAction.runShortcut("Start Focus").label == "Run Shortcut: Start Focus")
    #expect(ButtonAction.runShortcut("").label == "Run Shortcut")
}

@Test func aRunShortcutBindingIsWrittenAsItsObject() throws {
    var config = ConfigTree()
    config.bind("back", to: .runShortcut("Start Focus"))
    #expect(config.root as NSDictionary == ["buttons": ["back": ["runShortcut": "Start Focus"]]] as NSDictionary)
    #expect(config.binding("back") == .runShortcut("Start Focus"))
    config.bind("gesture", direction: "up", to: .runShortcut("Résumé"))
    #expect(config.string(["buttons", "gesture", "up", "runShortcut"]) == "Résumé")
    #expect(ButtonAction.runShortcut("A").json as? [String: String] == ["runShortcut": "A"])
    // What Settings writes, Kit reads.
    let kit = try JSONDecoder().decode(Config.self, from: config.data())
    guard case .action(let back) = kit.bindings[0x0053] else { Issue.record("back"); return }
    #expect(back == .runShortcut("Start Focus"))
}

@Test func theShortcutsListIsOneNamePerLineInFindersOrder() {
    #expect(ShortcutsLibrary.parse("Start Focus\nalpha\n\n  \nItem 10\nItem 9\nalpha\n")
        == ["alpha", "Item 9", "Item 10", "Start Focus"])
    #expect(ShortcutsLibrary.parse("") == [])
}
