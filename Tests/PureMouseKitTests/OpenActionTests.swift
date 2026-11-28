import Foundation
import Testing
@testable import PureMouseKit

/// `{"open": …}` (#162): what the string means, where it decodes, and how a bad one is reported.
@Suite struct OpenActionTests {
    func decode(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    func action(_ json: String) throws -> Action {
        try JSONDecoder().decode(Action.self, from: Data(json.utf8))
    }

    @Test func theSpecSaysWhatItOpens() {
        #expect(OpenTarget("https://example.com/a?b=c") == .address("https://example.com/a?b=c"))
        #expect(OpenTarget("x-apple.systempreferences://") == nil)  // a scheme with nothing after it
        #expect(OpenTarget("obsidian://open?vault=Notes") == .address("obsidian://open?vault=Notes"))
        #expect(OpenTarget("/Applications/Safari.app") == .path("/Applications/Safari.app"))
        #expect(OpenTarget("~/Documents") == .path("~/Documents"))
        #expect(OpenTarget("com.apple.Notes") == .app("com.apple.Notes"))
        #expect(OpenTarget("org.mozilla.firefox") == .app("org.mozilla.firefox"))
        #expect(OpenTarget("com.microsoft.VSCode-Insiders") == .app("com.microsoft.VSCode-Insiders"))
        // Surrounding space is dropped, as a typed value would have it.
        #expect(OpenTarget("  com.apple.Notes\n") == .app("com.apple.Notes"))
    }

    @Test func aSpecThatIsNoneOfTheThreeIsRejected() {
        for spec in ["", "   ", "Notes", "Safari.app/", "com..apple", ".com.apple", "com.apple.", "com apple.Notes",
                     "://example.com", "ht tp://example.com"] {
            #expect(OpenTarget(spec) == nil, "\(spec)")
        }
    }

    @Test func specRoundTrips() {
        for spec in ["https://example.com", "~/Downloads", "/tmp", "com.apple.Notes"] {
            #expect(OpenTarget(spec)?.spec == spec)
        }
    }

    @Test func decodesAsAnActionTheSystemPerforms() throws {
        let open = try action(#"{"open": "com.apple.Notes"}"#)
        #expect(open == .open(.app("com.apple.Notes")))
        #expect(open.name == "open" && !open.actsOnDevice && !open.isWhileHeld)
    }

    @Test func decodesOnAButtonAGestureAndTheThumbWheel() throws {
        let config = try decode(#"""
            {"buttons": {"back": {"open": "~/Downloads"},
                         "gesture": {"click": {"open": "https://example.com"}, "up": {"open": "com.apple.Notes"}}},
             "thumbWheel": {"left": {"open": "com.apple.Notes"}, "right": {"open": "/Applications"}}}
            """#)
        guard case .action(let back) = config.bindings[0x0053] else { Issue.record("back"); return }
        #expect(back == .open(.path("~/Downloads")))
        guard case .gesture(let gesture) = config.bindings[0x00C3] else { Issue.record("gesture"); return }
        #expect(gesture.click == .open(.address("https://example.com")))
        #expect(gesture.up == .open(.app("com.apple.Notes")))
        #expect(config.thumbWheel?.mode == .actions(left: .open(.app("com.apple.Notes")),
                                                    right: .open(.path("/Applications"))))
    }

    @Test func decodesForAMouseAndForAnApp() throws {
        let json = #"""
            {"devices": {"m4082": {"buttons": {"back": {"open": "com.apple.Notes"}}}},
             "apps": {"com.apple.Safari": {"buttons": {"forward": {"open": "https://example.com"}}}}}
            """#
        try ConfigCheck.validate(Data(json.utf8))
    }

    @Test func aBadSpecNamesTheField() {
        for (json, field) in [
            (#"{"buttons": {"back": {"open": "Notes"}}}"#, "buttons.back.open"),
            (#"{"apps": {"com.apple.Safari": {"buttons": {"back": {"open": ""}}}}}"#, "back.open"),
            (#"{"thumbWheel": {"left": {"open": "Notes"}}}"#, "thumbWheel.left.open"),
        ] {
            do {
                try ConfigCheck.validate(Data(json.utf8))
                Issue.record("accepted \(json)")
            } catch {
                let message = ConfigCheck.message(for: error)
                #expect(message.contains(field) && message.contains("bundle ID"), "\(message)")
            }
        }
    }

    @Test func aNonStringIsRejected() {
        #expect(throws: DecodingError.self) { try decode(#"{"buttons": {"back": {"open": 3}}}"#) }
    }
}
