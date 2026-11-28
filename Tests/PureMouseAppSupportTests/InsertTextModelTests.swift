import Foundation
import PureMouseKit
import Testing
@testable import PureMouseAppSupport

// `{"text": …}` (#162) as Settings reads, names and writes it.

@Test func anInsertTextBindingReadsAndNamesItsText() {
    #expect(ButtonAction(json: ["text": "Kind regards,\nMatt"]) == .insertText("Kind regards,\nMatt"))
    #expect(ButtonAction.insertText("Kind regards,\nMatt").label == "Insert Text: Kind regards,…")
    #expect(ButtonAction.insertText("Hi").label == "Insert Text: Hi")
    #expect(ButtonAction.insertText("\n  \n Hello\nthere").label == "Insert Text: Hello…")
    #expect(ButtonAction.insertText(String(repeating: "a", count: 40)).label
        == "Insert Text: " + String(repeating: "a", count: 23) + "…")
    #expect(ButtonAction.insertText("").label == "Insert Text")
    #expect(ButtonAction.insertText(" \n ").label == "Insert Text")
}

@Test func anInsertTextBindingIsWrittenAsItsObject() throws {
    var config = ConfigTree()
    config.bind("back", to: .insertText("Kind regards,\nMatt"))
    #expect(config.root as NSDictionary == ["buttons": ["back": ["text": "Kind regards,\nMatt"]]] as NSDictionary)
    #expect(config.binding("back") == .insertText("Kind regards,\nMatt"))
    config.bind("gesture", direction: "up", to: .insertText("Résumé"))
    #expect(config.string(["buttons", "gesture", "up", "text"]) == "Résumé")
    #expect(ButtonAction.insertText("A").json as? [String: String] == ["text": "A"])
    // What Settings writes, Kit reads.
    let kit = try JSONDecoder().decode(Config.self, from: config.data())
    guard case .action(let back) = kit.bindings[0x0053] else { Issue.record("back"); return }
    #expect(back == .insertText("Kind regards,\nMatt"))
}
