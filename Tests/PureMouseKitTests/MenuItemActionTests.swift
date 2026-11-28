import Foundation
import Testing
@testable import PureMouseKit

/// `{"menu": […]}` (#162, Menu Item): where it decodes, its limits, how a bad path is reported,
/// and the one-line form Settings edits (`MenuPath`).
@Suite struct MenuItemActionTests {
    func decode(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    func action(_ json: String) throws -> Action {
        try JSONDecoder().decode(Action.self, from: Data(json.utf8))
    }

    /// The error `ConfigCheck` gives for `json`, or nil when it is accepted.
    func message(_ json: String) -> String? {
        do {
            try ConfigCheck.validate(Data(json.utf8))
            return nil
        } catch {
            return ConfigCheck.message(for: error)
        }
    }

    @Test func decodesAsAnActionTheSystemPerforms() throws {
        let menu = try action(#"{"menu": ["Format", "Font", "Bold"]}"#)
        #expect(menu == .menuItem(["Format", "Font", "Bold"]))
        #expect(menu.name == "menu" && !menu.actsOnDevice && !menu.isWhileHeld)
    }

    @Test func theTitlesAreKeptAsWritten() throws {
        // The daemon matches loosely; the config keeps what the person wrote.
        #expect(try action(#"{"menu": [" Edit ", "Find", "Find..."]}"#) == .menuItem([" Edit ", "Find", "Find..."]))
    }

    @Test func decodesOnAButtonAGestureAndTheThumbWheel() throws {
        let config = try decode(#"""
            {"buttons": {"back": {"menu": ["Edit", "Copy"]},
                         "gesture": {"click": {"menu": ["Edit", "Paste"]}, "up": {"menu": ["View", "Zoom In"]}}},
             "thumbWheel": {"left": {"menu": ["File", "Close"]}, "right": {"menu": ["File", "New"]}}}
            """#)
        guard case .action(let back) = config.bindings[0x0053] else { Issue.record("back"); return }
        #expect(back == .menuItem(["Edit", "Copy"]))
        guard case .gesture(let gesture) = config.bindings[0x00C3] else { Issue.record("gesture"); return }
        #expect(gesture.click == .menuItem(["Edit", "Paste"]) && gesture.up == .menuItem(["View", "Zoom In"]))
        #expect(config.thumbWheel?.mode == .actions(left: .menuItem(["File", "Close"]), right: .menuItem(["File", "New"])))
    }

    @Test func decodesForAMouseAndForAnApp() throws {
        let json = #"""
            {"devices": {"pb034": {"buttons": {"back": {"menu": ["Edit", "Copy"]}}}},
             "apps": {"com.apple.TextEdit": {"buttons": {"forward": {"menu": ["Format", "Font", "Bold"]}}}}}
            """#
        try ConfigCheck.validate(Data(json.utf8))
    }

    @Test func aBadPathNamesTheField() {
        for (json, field, words) in [
            (#"{"buttons": {"back": {"menu": []}}}"#, "buttons.back.menu", "got 0 titles"),
            (#"{"buttons": {"back": {"menu": ["Edit"]}}}"#, "buttons.back.menu", "got 1 title"),
            (#"{"buttons": {"back": {"menu": ["A", "B", "C", "D", "E", "F"]}}}"#, "buttons.back.menu", "at most 5 titles, got 6"),
            (#"{"buttons": {"back": {"menu": ["Edit", " "]}}}"#, "buttons.back.menu", "position 2, got a blank one"),
            (#"{"apps": {"com.apple.Safari": {"buttons": {"back": {"menu": ["", "Copy"]}}}}}"#, "back.menu", "position 1"),
            (#"{"devices": {"pb034": {"buttons": {"back": {"menu": ["Edit"]}}}}}"#, "back.menu", "got 1 title"),
            (#"{"thumbWheel": {"left": {"menu": ["Edit"]}}}"#, "thumbWheel.left.menu", "got 1 title"),
            (#"{"buttons": {"back": {"menu": "Edit > Copy"}}}"#, "buttons.back.menu", "expected a list of titles"),
        ] {
            let text = message(json)
            #expect(text?.contains(field) == true && text?.contains(words) == true, "\(json): \(text ?? "accepted")")
        }
    }

    @Test func aTitleThatIsNotTextNamesItsPlace() {
        let text = message(#"{"buttons": {"back": {"menu": ["Edit", 3]}}}"#)
        #expect(text?.contains("buttons.back.menu[1]") == true, "\(text ?? "accepted")")
        #expect(message(#"{"buttons": {"back": {"menu": 3}}}"#)?.contains("buttons.back.menu") == true)
    }

    @Test func theLimitsAreRanges() throws {
        #expect(MenuPath.depthRange == 2...5)
        #expect(MenuPath.titleRange == 1...200)
        let five = try action(#"{"menu": ["A", "B", "C", "D", "E"]}"#)
        #expect(five == .menuItem(["A", "B", "C", "D", "E"]))
    }

    @Test func theTitleCapCountsCharactersWithoutTheSpacesAround() throws {
        for unit in ["a", "é", "👩‍👩‍👧‍👦"] {
            let atCap = String(repeating: unit, count: 200)
            #expect(MenuPath.problem(in: ["Window", atCap]) == nil)
            #expect(MenuPath.problem(in: ["Window", "  " + atCap + "  "]) == nil)
            #expect(MenuPath.problem(in: ["Window", atCap + unit]) == .tooLong(2, length: 201))
        }
        let json = #"{"buttons": {"back": {"menu": ["Window", "\#(String(repeating: "a", count: 201))"]}}}"#
        let text = message(json)
        #expect(text?.contains("buttons.back.menu") == true && text?.contains("200 characters, got 201 at position 2") == true,
                "\(text ?? "accepted")")
    }

    @Test func theCountIsCheckedBeforeTheTitles() {
        #expect(MenuPath.problem(in: [" "]) == .tooFew(1))
        #expect(MenuPath.problem(in: ["", "", "", "", "", ""]) == .tooMany(6))
        #expect(MenuPath.problem(in: ["Edit", "", " "]) == .blank(2))
        #expect(MenuPath.problem(in: ["Edit", "Copy"]) == nil)
    }

    @Test func anEarlierKeyWinsAsForEveryAction() throws {
        #expect(try action(#"{"menu": ["Edit", "Copy"], "applescript": "beep"}"#) == .appleScript("beep"))
        #expect(try action(#"{"menu": ["Edit", "Copy"], "haptic": "knock"}"#) == .menuItem(["Edit", "Copy"]))
    }

    // MARK: The one-line form

    @Test func aPathIsOneLineWithGreaterThanSigns() {
        #expect(MenuPath.text(["Format", "Font", "Bold"]) == "Format > Font > Bold")
        #expect(MenuPath.text([]) == "")
    }

    @Test func aLineSplitsAtEachSeparatorAndIsTrimmed() {
        #expect(MenuPath.parse("Format > Font > Bold") == ["Format", "Font", "Bold"])
        #expect(MenuPath.parse("Format>Font>Bold") == ["Format", "Font", "Bold"])
        #expect(MenuPath.parse("  Edit >  Find  > Find…  ") == ["Edit", "Find", "Find…"])
        #expect(MenuPath.parse("") == [] && MenuPath.parse("  \n") == [])
        #expect(MenuPath.parse("Edit") == ["Edit"])
    }

    @Test func anArrowWorksAsAppShortcutsWritesIt() {
        #expect(MenuPath.parse("Format->Font->Bold") == ["Format", "Font", "Bold"])
        #expect(MenuPath.parse("Format -> Font -> Bold") == ["Format", "Font", "Bold"])
        // A dash inside a title stays.
        #expect(MenuPath.parse("Edit > Pre-Release") == ["Edit", "Pre-Release"])
        #expect(MenuPath.parse("Edit > Copy -") == ["Edit", "Copy -"])
    }

    @Test func aBlankBetweenSeparatorsIsABlankTitle() {
        #expect(MenuPath.parse("Edit > > Copy") == ["Edit", "", "Copy"])
        #expect(MenuPath.parse("Edit >") == ["Edit", ""])
        #expect(MenuPath.problem(in: MenuPath.parse("Edit >")) == .blank(2))
    }

    @Test func theLineReadsBackAsThePath() {
        for path in [["Format", "Font", "Bold"], ["Edit", "Copy"], ["File", "Export As…"], ["View", "Pre-Release", "Show"]] {
            #expect(MenuPath.parse(MenuPath.text(path)) == path)
        }
    }
}
