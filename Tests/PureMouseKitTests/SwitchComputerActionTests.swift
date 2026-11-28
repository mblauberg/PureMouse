import Foundation
import Testing
@testable import PureMouseKit

/// `{"switchComputer": N}` (#163): Switch to Computer N, wherever an action goes, N 1–3.
@Suite struct SwitchComputerActionTests {
    private func decode(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    private func message(_ json: String) -> String? {
        do {
            try ConfigCheck.validate(Data(json.utf8))
            return nil
        } catch {
            return ConfigCheck.message(for: error)
        }
    }

    private func table(_ binding: Config.Binding?) -> Config.Binding.Gesture? {
        if case .gesture(let table)? = binding { table } else { nil }
    }

    @Test func decodesAsAnActionTheSessionPerforms() throws {
        for n in Action.computerRange {
            let action = try JSONDecoder().decode(Action.self, from: Data(#"{"switchComputer": \#(n)}"#.utf8))
            #expect(action == .switchComputer(n))
            #expect(action.name == "switchComputer" && action.actsOnDevice && !action.isWhileHeld)
        }
        #expect(Action.named["switchComputer"] == nil)  // always names its computer
    }

    @Test func decodesOnEveryTrigger() throws {
        let config = try decode(#"""
            {"buttons": {"back": {"switchComputer": 2},
                         "forward": {"click": {"switchComputer": 1}, "doubleClick": {"switchComputer": 2},
                                     "hold": {"switchComputer": 3}},
                         "top": {"scroll": {"up": {"switchComputer": 1}, "down": {"switchComputer": 2}}},
                         "gesture": {"up": {"switchComputer": 1}, "down": {"switchComputer": 2},
                                     "left": {"switchComputer": 3}, "right": {"switchComputer": 1}}},
             "thumbWheel": {"left": {"switchComputer": 1}, "right": {"switchComputer": 2}}}
            """#)
        guard case .action(.switchComputer(2))? = config.bindings[0x0053] else {
            Issue.record("back: \(String(describing: config.bindings[0x0053]))"); return
        }
        let forward = try #require(table(config.bindings[0x0056]))
        #expect(forward.click == .switchComputer(1) && forward.doubleClick == .switchComputer(2)
                && forward.hold == .switchComputer(3))
        let top = try #require(table(config.bindings[0x00C4]))
        #expect(top.scroll == .actions(up: .switchComputer(1), down: .switchComputer(2)))
        let gesture = try #require(table(config.bindings[0x00C3]))
        #expect(gesture.up == .switchComputer(1) && gesture.down == .switchComputer(2)
                && gesture.left == .switchComputer(3) && gesture.right == .switchComputer(1))
        #expect(config.thumbWheel?.mode == .actions(left: .switchComputer(1), right: .switchComputer(2)))
    }

    @Test func decodesForAMouseAndForAnApp() {
        #expect(message(#"""
            {"devices": {"m4082": {"buttons": {"back": {"switchComputer": 2}}}},
             "apps": {"com.apple.Safari": {"buttons": {"forward": {"switchComputer": 3}}}}}
            """#) == nil)
    }

    @Test func aComputerOutsideOneToThreeNamesTheField() {
        #expect(message(#"{"buttons": {"back": {"switchComputer": 0}}}"#) == "buttons.back.switchComputer must be 1–3, not 0")
        #expect(message(#"{"buttons": {"back": {"switchComputer": 4}}}"#) == "buttons.back.switchComputer must be 1–3, not 4")
        #expect(message(#"{"thumbWheel": {"left": {"switchComputer": -1}}}"#)
                == "thumbWheel.left.switchComputer must be 1–3, not -1")
        #expect(message(#"{"buttons": {"back": {"switchComputer": 2.5}}}"#)
                == "buttons.back.switchComputer: expected a computer, 1–3, not 2.5")
        #expect(message(#"{"buttons": {"back": {"switchComputer": 2.0}}}"#) == nil)  // a whole number
    }

    @Test(arguments: ["2.5", #""2""#, "true", "null", "[2]"])
    func aComputerThatIsNotAWholeNumberNamesTheField(value: String) {
        let text = message(#"{"buttons": {"back": {"switchComputer": \#(value)}}}"#)
        #expect(text?.contains("buttons.back") == true, "\(value): \(text ?? "accepted")")
        // null leaves the key as if absent, which is no action at all.
        if value != "null" { #expect(text?.contains("switchComputer") == true, "\(value): \(text ?? "accepted")") }
    }
}
