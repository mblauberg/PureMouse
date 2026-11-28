import Foundation
import PureMouseKit
import Testing
@testable import PureMouseAppSupport

// Run Script (#162) as Settings reads, names and writes it: `{"applescript": …}`, and
// `{"run": …}`, its Shell, exactly as before.

@Test func anAppleScriptBindingReadsAndNamesItsFirstLine() {
    #expect(ButtonAction(json: ["applescript": "beep"]) == .appleScript("beep"))
    #expect(ButtonAction.appleScript("beep").label == "Run Script: beep")
    #expect(ButtonAction.appleScript("tell application \"Music\" to playpause").label
        == "Run Script: tell application \"Music…")
    #expect(ButtonAction.appleScript("\n  tell application \"Finder\"\nactivate\nend tell").label
        == "Run Script: tell application \"Finde…")
    #expect(ButtonAction.appleScript("beep\nbeep").label == "Run Script: beep…")
    #expect(ButtonAction.appleScript(" \n ").label == "Run Script")
}

@Test func aShellCommandReadsAsItAlwaysHas() {
    #expect(ButtonAction(json: ["run": "open -a Safari"]) == .run("open -a Safari"))
    #expect(ButtonAction.run("open -a Safari").label == "open -a Safari")
    #expect(ButtonAction.run("").label == "Run Script")
    // `run` comes first in Kit's order, so an object with both is a shell command.
    #expect(ButtonAction(json: ["run": "true", "applescript": "beep"]) == .run("true"))
}

@Test func anAppleScriptBindingIsWrittenAsItsObject() throws {
    var config = ConfigTree()
    let source = "tell application \"Music\"\n\tplaypause\nend tell"
    config.bind("back", to: .appleScript(source))
    #expect(config.root as NSDictionary == ["buttons": ["back": ["applescript": source]]] as NSDictionary)
    #expect(config.binding("back") == .appleScript(source))
    config.bind("gesture", direction: "up", to: .appleScript("beep"))
    #expect(config.string(["buttons", "gesture", "up", "applescript"]) == "beep")
    config.setThumbWheel("left", to: .appleScript("beep 2"), at: ["thumbWheel"])
    #expect(config.string(["thumbWheel", "left", "applescript"]) == "beep 2")
    #expect(ButtonAction.appleScript("A").json as? [String: String] == ["applescript": "A"])
    // What Settings writes, Kit reads.
    let kit = try JSONDecoder().decode(Config.self, from: config.data())
    guard case .action(let back) = kit.bindings[0x0053] else { Issue.record("back"); return }
    #expect(back == .appleScript(source))
}

@Test func aShellBindingRoundTripsUnchanged() throws {
    // Acceptance 4 (#162): a `run` binding read and written back is the same object, byte for byte.
    let command = "  cd ~/x && make 2>&1 >> /tmp/make.log\n"
    var config = try ConfigTree(data: Data(#"{"buttons": {"back": {"run": \#(quoted(command))}}}"#.utf8))
    let read = config.binding("back")
    #expect(read == .run(command))
    config.bind("back", to: read)
    #expect(config.root as NSDictionary == ["buttons": ["back": ["run": command]]] as NSDictionary)
    #expect((ButtonAction.run(command).json as? [String: String]) == ["run": command])
}

@Test func anImportedFileCountsItsAppleScriptsAsCommands() throws {
    let tree = try ConfigTree(data: Data(#"""
        {"buttons": {"back": {"applescript": "beep"}, "forward": {"run": "true"},
                     "top": {"text": "hi", "applescript": "ignored"}},
         "thumbWheel": {"left": {"applescript": "beep"}},
         "apps": {"a.b": {"buttons": {"back": {"applescript": "beep"}}}}}
        """#.utf8))
    #expect(tree.runCommandCount == 4)
}

/// `text` as a JSON string literal.
private func quoted(_ text: String) -> String {
    String(decoding: (try? JSONEncoder().encode(text)) ?? Data(), as: UTF8.self)
}
