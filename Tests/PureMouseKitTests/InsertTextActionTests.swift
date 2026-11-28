import Foundation
import Testing
@testable import PureMouseKit

/// `{"text": …}` (#162): where it decodes, its length cap, and how a bad one is reported.
@Suite struct InsertTextActionTests {
    func decode(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    /// `text` as a JSON string literal.
    func quoted(_ text: String) -> String {
        String(decoding: (try? JSONEncoder().encode(text)) ?? Data(), as: UTF8.self)
    }

    @Test func decodesAsAnActionTheSystemPerforms() throws {
        let action = try JSONDecoder().decode(Action.self, from: Data(#"{"text": "Kind regards,\nMatt"}"#.utf8))
        #expect(action == .insertText("Kind regards,\nMatt"))
        #expect(action.name == "text" && !action.actsOnDevice && !action.isWhileHeld)
    }

    @Test func theTextIsKeptAsWritten() throws {
        // Spaces, line breaks and emoji are typed as they are: nothing is trimmed or folded.
        let action = try JSONDecoder().decode(Action.self, from: Data(#"{"text": "  Café ☕️\t\r\n"}"#.utf8))
        #expect(action == .insertText("  Café ☕️\t\r\n"))
    }

    @Test func decodesOnAButtonAGestureAndTheThumbWheel() throws {
        let config = try decode(#"""
            {"buttons": {"back": {"text": "Hi"},
                         "gesture": {"click": {"text": "A"}, "up": {"text": "B"}}},
             "thumbWheel": {"left": {"text": "C"}, "right": {"text": "D"}}}
            """#)
        guard case .action(let back) = config.bindings[0x0053] else { Issue.record("back"); return }
        #expect(back == .insertText("Hi"))
        guard case .gesture(let gesture) = config.bindings[0x00C3] else { Issue.record("gesture"); return }
        #expect(gesture.click == .insertText("A") && gesture.up == .insertText("B"))
        #expect(config.thumbWheel?.mode == .actions(left: .insertText("C"), right: .insertText("D")))
    }

    @Test func decodesForAMouseAndForAnApp() throws {
        let json = #"""
            {"devices": {"m4082": {"buttons": {"back": {"text": "A"}}}},
             "apps": {"com.apple.Safari": {"buttons": {"forward": {"text": "B"}}}}}
            """#
        try ConfigCheck.validate(Data(json.utf8))
    }

    @Test func anEmptyTextNamesTheField() {
        for (json, field) in [
            (#"{"buttons": {"back": {"text": ""}}}"#, "buttons.back.text"),
            (#"{"apps": {"com.apple.Safari": {"buttons": {"back": {"text": ""}}}}}"#, "back.text"),
            (#"{"thumbWheel": {"left": {"text": ""}}}"#, "thumbWheel.left.text"),
        ] {
            do {
                try ConfigCheck.validate(Data(json.utf8))
                Issue.record("accepted \(json)")
            } catch {
                let message = ConfigCheck.message(for: error)
                #expect(message.contains(field) && message.contains("text to type"), "\(message)")
            }
        }
    }

    @Test func theCapCountsCharactersNotBytes() throws {
        let limit = Action.textLimit
        #expect(limit == 1000)
        for unit in ["a", "é", "✨", "👩‍👩‍👧‍👦", "e\u{301}"] {
            let atLimit = String(repeating: unit, count: limit)
            let action = try JSONDecoder().decode(Action.self, from: Data(#"{"text": \#(quoted(atLimit))}"#.utf8))
            #expect(action == .insertText(atLimit))
            let over = atLimit + unit
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(Action.self, from: Data(#"{"text": \#(quoted(over))}"#.utf8))
            }
        }
    }

    @Test func tooLongTextNamesTheFieldAndTheCap() {
        let json = #"{"buttons": {"back": {"text": \#(quoted(String(repeating: "a", count: 1001)))}}}"#
        do {
            try ConfigCheck.validate(Data(json.utf8))
            Issue.record("accepted 1001 characters")
        } catch {
            let message = ConfigCheck.message(for: error)
            #expect(message.contains("buttons.back.text") && message.contains("1000 characters"), "\(message)")
        }
    }

    @Test func aNonStringIsRejected() {
        #expect(throws: DecodingError.self) { try decode(#"{"buttons": {"back": {"text": ["A"]}}}"#) }
    }
}
