import Foundation
import Testing
@testable import PureMouseKit

/// `{"applescript": …}` (#162, Run Script): where it decodes, its length cap, how a bad one is
/// reported, and that `{"run": …}`, Run Script's Shell, reads as it always has.
@Suite struct RunScriptActionTests {
    func decode(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    /// `text` as a JSON string literal.
    func quoted(_ text: String) -> String {
        String(decoding: (try? JSONEncoder().encode(text)) ?? Data(), as: UTF8.self)
    }

    @Test func decodesAsAnActionTheSystemPerforms() throws {
        let action = try JSONDecoder().decode(Action.self, from: Data(#"{"applescript": "tell application \"Music\" to playpause"}"#.utf8))
        #expect(action == .appleScript(#"tell application "Music" to playpause"#))
        #expect(action.name == "applescript" && !action.actsOnDevice && !action.isWhileHeld)
    }

    @Test func theScriptIsKeptAsWritten() throws {
        let source = "  tell application \"Finder\"\n\tactivate\nend tell\n"
        let action = try JSONDecoder().decode(Action.self, from: Data(#"{"applescript": \#(quoted(source))}"#.utf8))
        #expect(action == .appleScript(source))
    }

    @Test func decodesOnAButtonAGestureAndTheThumbWheel() throws {
        let config = try decode(#"""
            {"buttons": {"back": {"applescript": "beep"},
                         "gesture": {"click": {"applescript": "beep 2"}, "up": {"applescript": "beep 3"}}},
             "thumbWheel": {"left": {"applescript": "beep 4"}, "right": {"applescript": "beep 5"}}}
            """#)
        guard case .action(let back) = config.bindings[0x0053] else { Issue.record("back"); return }
        #expect(back == .appleScript("beep"))
        guard case .gesture(let gesture) = config.bindings[0x00C3] else { Issue.record("gesture"); return }
        #expect(gesture.click == .appleScript("beep 2") && gesture.up == .appleScript("beep 3"))
        #expect(config.thumbWheel?.mode == .actions(left: .appleScript("beep 4"), right: .appleScript("beep 5")))
    }

    @Test func decodesForAMouseAndForAnApp() throws {
        let json = #"""
            {"devices": {"pb034": {"buttons": {"back": {"applescript": "beep"}}}},
             "apps": {"com.apple.Safari": {"buttons": {"forward": {"applescript": "beep"}}}}}
            """#
        try ConfigCheck.validate(Data(json.utf8))
    }

    @Test func aBlankScriptNamesTheField() {
        for (json, field) in [
            (#"{"buttons": {"back": {"applescript": ""}}}"#, "buttons.back.applescript"),
            (#"{"buttons": {"back": {"applescript": " \n\t"}}}"#, "buttons.back.applescript"),
            (#"{"apps": {"com.apple.Safari": {"buttons": {"back": {"applescript": ""}}}}}"#, "back.applescript"),
            (#"{"devices": {"pb034": {"buttons": {"back": {"applescript": ""}}}}}"#, "back.applescript"),
            (#"{"thumbWheel": {"left": {"applescript": ""}}}"#, "thumbWheel.left.applescript"),
        ] {
            do {
                try ConfigCheck.validate(Data(json.utf8))
                Issue.record("accepted \(json)")
            } catch {
                let message = ConfigCheck.message(for: error)
                #expect(message.contains(field) && message.contains("expected an AppleScript to run"), "\(message)")
            }
        }
    }

    @Test func theCapCountsCharactersNotBytes() throws {
        let limit = Action.scriptLimit
        #expect(limit == 4096)
        for unit in ["a", "é", "✨", "👩‍👩‍👧‍👦"] {
            let atLimit = String(repeating: unit, count: limit)
            let action = try JSONDecoder().decode(Action.self, from: Data(#"{"applescript": \#(quoted(atLimit))}"#.utf8))
            #expect(action == .appleScript(atLimit))
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(Action.self, from: Data(#"{"applescript": \#(quoted(atLimit + unit))}"#.utf8))
            }
        }
    }

    @Test func aTooLongScriptNamesTheFieldAndTheCap() {
        let json = #"{"buttons": {"back": {"applescript": \#(quoted(String(repeating: "a", count: 4097)))}}}"#
        do {
            try ConfigCheck.validate(Data(json.utf8))
            Issue.record("accepted 4097 characters")
        } catch {
            let message = ConfigCheck.message(for: error)
            #expect(message.contains("buttons.back.applescript") && message.contains("4096 characters"), "\(message)")
        }
    }

    @Test func aNonStringIsRejected() {
        #expect(throws: DecodingError.self) { try decode(#"{"buttons": {"back": {"applescript": ["beep"]}}}"#) }
    }

    // MARK: Shell, as it always was

    @Test func aShellCommandIsUnchangedAndUncapped() throws {
        // `run` is Run Script's Shell: no cap, no trimming, and even an empty one still loads.
        let long = String(repeating: "x", count: Action.scriptLimit + 1)
        for command in ["open -a Safari", "  echo hi\n", "", long] {
            let action = try JSONDecoder().decode(Action.self, from: Data(#"{"run": \#(quoted(command))}"#.utf8))
            #expect(action == .run(command))
            #expect(action.name == "run")
        }
    }

    @Test func anEarlierKeyWinsAsForEveryAction() throws {
        // As with the other object forms, the first key in Kit's order decides: `run` before
        // `applescript`.
        let action = try JSONDecoder().decode(Action.self, from: Data(#"{"applescript": "beep", "run": "true"}"#.utf8))
        #expect(action == .run("true"))
    }
}
