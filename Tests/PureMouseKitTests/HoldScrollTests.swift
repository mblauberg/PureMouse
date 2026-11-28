import Foundation
import Testing
@testable import PureMouseKit

/// Hold and Scroll (#161): a button's `scroll`, the third hold form, in each scope.
@Suite struct HoldScrollTests {
    private static let back: UInt16 = 0x0053
    private static let device = "m0123456789ab"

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

    @Test func eachNamedValueDecodes() throws {
        for (name, value) in Config.HoldScroll.named {
            let config = try decode(#"{"buttons": {"back": {"scroll": "\#(name)"}}}"#)
            let back = try #require(table(config.bindings[Self.back]))
            #expect(back.scroll == value && back.scroll?.name == name)
            // A table that names no click leaves the click to the mouse.
            #expect(back.clickIsUnset && back.hold == .none && !back.moves)
        }
    }

    @Test func thePairsGoUpTheWayTheWheelTurns() {
        #expect(Config.HoldScroll.named["volume"] == .actions(up: .volumeUp, down: .volumeDown))
        #expect(Config.HoldScroll.named["zoom"] == .actions(up: .zoomIn, down: .zoomOut))
        #expect(Config.HoldScroll.named["tabs"] == .actions(up: .previousTab, down: .nextTab))
        #expect(Config.HoldScroll.named["spaces"] == .actions(up: .spaceLeft, down: .spaceRight))
    }

    @Test func upAndDownTakeAnyOneShotAction() throws {
        let config = try decode(#"{"buttons": {"back": {"click": "navigateBack", "scroll": {"up": {"keys": "cmd+]"}, "down": "missionControl"}}}}"#)
        let back = try #require(table(config.bindings[Self.back]))
        #expect(back.click == .navigateBack)
        guard case .actions(.keys, .missionControl)? = back.scroll else { Issue.record("\(String(describing: back.scroll))"); return }
        #expect(back.scroll?.name == nil)
        let one = try decode(#"{"buttons": {"back": {"scroll": {"down": "mute"}}}}"#)
        #expect(table(one.bindings[Self.back])?.scroll == .actions(up: .none, down: .mute))
    }

    @Test func badValuesNameTheField() {
        #expect(message(#"{"buttons": {"back": {"scroll": "loud"}}}"#)?.hasPrefix("buttons.back.scroll: unknown scroll “loud”") == true)
        #expect(message(#"{"buttons": {"back": {"scroll": {}}}}"#)?.hasPrefix("buttons.back.scroll: expected up, down or both") == true)
        #expect(message(#"{"buttons": {"back": {"scroll": {"left": "mute"}}}}"#)?.hasPrefix("buttons.back.scroll.left: use up and down") == true)
        #expect(message(#"{"buttons": {"back": {"scroll": {"up": "precisePointer"}}}}"#)?
            .hasPrefix("buttons.back.scroll.up: precisePointer works only") == true)
        #expect(message(#"{"buttons": {"back": {"scroll": 3}}}"#)?.hasPrefix("buttons.back.scroll") == true)
    }

    @Test func aButtonHasOneHoldForm() {
        #expect(message(#"{"buttons": {"back": {"hold": "mute", "scroll": "volume"}}}"#)?
            .hasPrefix("buttons.back.hold: a button has one hold form") == true)
        #expect(message(#"{"buttons": {"back": {"scroll": "volume", "up": "missionControl"}}}"#)?
            .hasPrefix("buttons.back.scroll: a button has one hold form") == true)
        #expect(message(#"{"apps": {"x": {"buttons": {"back": {"scroll": "zoom", "left": "spaceLeft"}}}}}"#)?
            .hasPrefix("apps.x.buttons.back.scroll: ") == true)
    }

    @Test func aWiderScopesHoldFormIsReplacedWhole() throws {
        // An app's scroll replaces the top level's Hold and Move, and keeps its click.
        let config = try decode(#"""
            {"buttons": {"back": {"click": "navigateBack", "up": "missionControl", "down": "appExpose"}},
             "apps": {"com.apple.Safari": {"buttons": {"back": {"scroll": "tabs"}}}}}
            """#)
        let app = try #require(config.settings(forApp: "com.apple.Safari"))
        let inApp = try #require(table(app.bindings[Self.back]))
        #expect(inApp.click == .navigateBack && inApp.scroll == Config.HoldScroll.named["tabs"] && !inApp.moves)
        // And a mouse's hold replaces the top level's scroll.
        let mouse = try decode(#"""
            {"buttons": {"back": {"scroll": "volume"}},
             "devices": {"\#(Self.device)": {"buttons": {"back": {"hold": "mute"}}}}}
            """#)
        let resolved = mouse.forDevice(Self.device)
        let onMouse = try #require(table(resolved.bindings[Self.back]))
        #expect(onMouse.hold == .mute && onMouse.scroll == nil)
        #expect(table(mouse.bindings[Self.back])?.scroll == Config.HoldScroll.named["volume"])
    }

    @Test func aScrollingTableIsATable() throws {
        // `scroll` alone makes the object a table, not an action.
        let config = try decode(#"{"buttons": {"forward": {"scroll": "sideways"}}}"#)
        #expect(table(config.bindings[0x0056])?.scroll == .sideways)
    }
}
