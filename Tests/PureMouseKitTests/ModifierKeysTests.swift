import Foundation
import Testing
@testable import PureMouseKit

/// Modifier Keys (#161): `modifiers.<key>.scroll`, its built-in Shift entry, its layering through
/// devices and apps, and how a bad entry is reported.
@Suite struct ModifierKeysTests {
    func decode(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    func message(_ json: String) -> String? {
        do {
            try ConfigCheck.validate(Data(json.utf8))
            return nil
        } catch {
            return ConfigCheck.message(for: error)
        }
    }

    @Test func withNothingConfiguredShiftScrollsSidewaysWithoutTakingTheWheel() throws {
        let config = try decode("{}")
        #expect(config.modifiers.scroll == [.shift: .sideways])
        #expect(config.modifiers.shiftIsBuiltIn && !config.modifiers.takesOverWheel)
        #expect(config.global.modifiers == config.modifiers)
    }

    @Test func eachKeyTakesHoldAndScrollsValues() throws {
        let config = try decode(#"""
            {"modifiers": {"option": {"scroll": "slow"}, "command": {"scroll": "zoom"},
                           "control": {"scroll": {"up": "missionControl"}}}}
            """#)
        #expect(config.modifiers.scroll == [
            .shift: .sideways, .option: .slow, .command: .actions(up: .zoomIn, down: .zoomOut),
            .control: .actions(up: .missionControl, down: .none),
        ])
        #expect(config.modifiers.takesOverWheel)
    }

    @Test func noneTurnsAnEntryOffBuiltInOrInherited() throws {
        let config = try decode(#"""
            {"modifiers": {"shift": {"scroll": "none"}, "option": {"scroll": "volume"}},
             "apps": {"com.apple.Safari": {"modifiers": {"option": {"scroll": "none"}}}}}
            """#)
        #expect(config.modifiers.scroll == [.option: .actions(up: .volumeUp, down: .volumeDown)])
        let safari = try #require(config.settings(forApp: "com.apple.Safari"))
        #expect(safari.setsModifiers && safari.modifiers.scroll.isEmpty)
        #expect(!safari.modifiers.takesOverWheel, "nothing left to do")
        // Turning Shift's built-in entry off leaves nothing to take over for.
        let off = try decode(#"{"modifiers": {"shift": {"scroll": "none"}}}"#).modifiers
        #expect(!off.shiftIsBuiltIn && !off.takesOverWheel)
    }

    @Test func normalScrollingForAnotherKeyLeavesTheWheelAlone() throws {
        // Settings writes "none" when a key goes back to Normal Scrolling; with Shift still the
        // built-in entry, nothing the file set is in effect, so the wheel is not taken over.
        let top = try decode(#"{"modifiers": {"option": {"scroll": "none"}}}"#)
        #expect(top.modifiers.scroll == [.shift: .sideways] && !top.modifiers.takesOverWheel)
        let app = try #require(try decode(#"""
            {"apps": {"com.apple.Safari": {"modifiers": {"option": {"scroll": "none"}}}}}
            """#).settings(forApp: "com.apple.Safari"))
        #expect(!app.modifiers.takesOverWheel)
        let mouse = try decode(#"""
            {"modifiers": {"option": {"scroll": "slow"}},
             "devices": {"m406900000001": {"modifiers": {"option": {"scroll": "none"}}}}}
            """#)
        #expect(mouse.modifiers.takesOverWheel)
        #expect(!mouse.forDevice("m406900000001").modifiers.takesOverWheel)
        // Setting Shift outright, even to its built-in value, does take the wheel over.
        let shift = try decode(#"{"modifiers": {"shift": {"scroll": "sideways"}}}"#).modifiers
        #expect(!shift.shiftIsBuiltIn && shift.takesOverWheel)
    }

    @Test func layersPerKeyThroughTheMouseThenTheApp() throws {
        let config = try decode(#"""
            {"modifiers": {"option": {"scroll": "slow"}},
             "devices": {"mb03440910000": {"modifiers": {"command": {"scroll": "zoom"}}}},
             "apps": {"com.apple.Safari": {"modifiers": {"option": {"scroll": "tabs"}}}}}
            """#)
        let safari = try #require(config.settings(forApp: "com.apple.safari"))
        #expect(safari.modifiers.scroll == [.shift: .sideways, .option: .actions(up: .previousTab, down: .nextTab)])
        let mouse = config.forDevice("mb03440910000")
        #expect(mouse.modifiers.scroll[.option] == .slow && mouse.modifiers.scroll[.command] == .actions(up: .zoomIn, down: .zoomOut))
        let mouseSafari = try #require(mouse.settings(forApp: "com.apple.Safari"))
        #expect(mouseSafari.modifiers.scroll == [
            .shift: .sideways, .option: .actions(up: .previousTab, down: .nextTab), .command: .actions(up: .zoomIn, down: .zoomOut),
        ])
        #expect(!(config.settings(forApp: "com.apple.Notes")?.setsModifiers ?? false))
    }

    @Test func aBadEntryNamesItsField() {
        for (json, words) in [
            (#"{"modifiers": {"fn": {"scroll": "slow"}}}"#, ["modifiers.fn", "shift, option, command or control"]),
            (#"{"modifiers": {"option": {"scroll": "fast"}}}"#, ["modifiers.option.scroll", "unknown scroll"]),
            (#"{"modifiers": {"option": {"hold": "slow"}}}"#, ["modifiers.option.hold", "use scroll"]),
            (#"{"modifiers": {"option": {"scroll": {"up": "precisePointer"}}}}"#, ["modifiers.option.scroll.up"]),
            (#"{"apps": {"com.apple.Safari": {"modifiers": {"command": {"scroll": 3}}}}}"#, ["command.scroll"]),
        ] {
            let text = message(json)
            #expect(text.map { m in words.allSatisfy { m.contains($0) } } == true, "\(json): \(text ?? "accepted")")
        }
    }

    @Test func theRemovedShiftKeyIsAnOrdinaryUnknownKey() throws {
        let config = try decode(#"{"smoothScroll": {"shiftScrollsHorizontally": false}}"#)
        #expect(config.modifiers.scroll[.shift] == .sideways)
    }
}
