import Foundation
import Testing
@testable import PureMouseKit

/// `{"runShortcut": …}` (#162): where it decodes, and how a bad one is reported.
@Suite struct RunShortcutActionTests {
    func decode(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    @Test func decodesAsAnActionTheSystemPerforms() throws {
        let run = try JSONDecoder().decode(Action.self, from: Data(#"{"runShortcut": "Start Focus"}"#.utf8))
        #expect(run == .runShortcut("Start Focus"))
        #expect(run.name == "runShortcut" && !run.actsOnDevice && !run.isWhileHeld)
    }

    @Test func theNameIsKeptAsWritten() throws {
        // Shortcuts matches a name exactly, so nothing is trimmed or folded.
        let run = try JSONDecoder().decode(Action.self, from: Data(#"{"runShortcut": " Café ☕️ "}"#.utf8))
        #expect(run == .runShortcut(" Café ☕️ "))
    }

    @Test func decodesOnAButtonAGestureAndTheThumbWheel() throws {
        let config = try decode(#"""
            {"buttons": {"back": {"runShortcut": "Start Focus"},
                         "gesture": {"click": {"runShortcut": "A"}, "up": {"runShortcut": "B"}}},
             "thumbWheel": {"left": {"runShortcut": "C"}, "right": {"runShortcut": "D"}}}
            """#)
        guard case .action(let back) = config.bindings[0x0053] else { Issue.record("back"); return }
        #expect(back == .runShortcut("Start Focus"))
        guard case .gesture(let gesture) = config.bindings[0x00C3] else { Issue.record("gesture"); return }
        #expect(gesture.click == .runShortcut("A") && gesture.up == .runShortcut("B"))
        #expect(config.thumbWheel?.mode == .actions(left: .runShortcut("C"), right: .runShortcut("D")))
    }

    @Test func decodesForAMouseAndForAnApp() throws {
        let json = #"""
            {"devices": {"m4082": {"buttons": {"back": {"runShortcut": "A"}}}},
             "apps": {"com.apple.Safari": {"buttons": {"forward": {"runShortcut": "B"}}}}}
            """#
        try ConfigCheck.validate(Data(json.utf8))
    }

    @Test func anEmptyNameNamesTheField() {
        for (json, field) in [
            (#"{"buttons": {"back": {"runShortcut": ""}}}"#, "buttons.back.runShortcut"),
            (#"{"apps": {"com.apple.Safari": {"buttons": {"back": {"runShortcut": "  "}}}}}"#, "back.runShortcut"),
            (#"{"thumbWheel": {"left": {"runShortcut": "\n"}}}"#, "thumbWheel.left.runShortcut"),
        ] {
            do {
                try ConfigCheck.validate(Data(json.utf8))
                Issue.record("accepted \(json)")
            } catch {
                let message = ConfigCheck.message(for: error)
                #expect(message.contains(field) && message.contains("Shortcut's name"), "\(message)")
            }
        }
    }

    @Test func aNonStringIsRejected() {
        #expect(throws: DecodingError.self) { try decode(#"{"buttons": {"back": {"runShortcut": ["A"]}}}"#) }
    }
}
