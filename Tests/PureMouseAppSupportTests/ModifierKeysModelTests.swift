import Foundation
import PureMouseKit
import Testing
@testable import PureMouseAppSupport

// Modifier Keys (#161) as Settings reads and writes them in Scrolling's Advanced… sheet.

private func tree(_ json: String) throws -> ConfigTree { try ConfigTree(data: Data(json.utf8)) }

private let mouse = ConfigScope.device("mb03440910000")!

@Test func withNothingSetShiftScrollsSidewaysOnlyWhileSmoothScrollingIsOn() throws {
    let on = try tree("{}")
    #expect(ModifierKeyChoice.value(.shift, in: on, scope: .global) == "sideways")
    #expect(ModifierKeyChoice.value(.option, in: on, scope: .global) == "none")
    let off = try tree(#"{"smoothScroll": {"enabled": false}}"#)
    #expect(ModifierKeyChoice.value(.shift, in: off, scope: .global) == "none", "the wheel is native: Shift does what macOS does")
}

@Test func aRowShowsTheEntryInEffectAndCustomForUpAndDown() throws {
    let config = try tree(#"""
        {"modifiers": {"option": {"scroll": "slow"}, "control": {"scroll": {"up": "mute"}}, "shift": {"scroll": "none"}},
         "devices": {"mb03440910000": {"modifiers": {"command": {"scroll": "zoom"}}}}}
        """#)
    #expect(ModifierKeyChoice.value(.option, in: config, scope: .global) == "slow")
    #expect(ModifierKeyChoice.value(.control, in: config, scope: .global) == "custom")
    #expect(ModifierKeyChoice.value(.shift, in: config, scope: .global) == "none")
    #expect(ModifierKeyChoice.value(.command, in: config, scope: .global) == "none")
    // A mouse inherits All Mice's per key and sets its own.
    #expect(ModifierKeyChoice.value(.option, in: config, scope: mouse) == "slow")
    #expect(ModifierKeyChoice.value(.command, in: config, scope: mouse) == "zoom")
}

@Test func choosingWritesTheEntryAndItDecodes() throws {
    var config = try tree("{}")
    ModifierKeyChoice.choose("zoom", for: .command, in: &config, scope: .global)
    ModifierKeyChoice.choose("tabs", for: .option, in: &config, scope: mouse)
    #expect(ModifierKeyChoice.value(.command, in: config, scope: .global) == "zoom")
    #expect(ModifierKeyChoice.value(.option, in: config, scope: mouse) == "tabs")
    #expect(ModifierKeyChoice.value(.option, in: config, scope: .global) == "none")
    let decoded = try JSONDecoder().decode(Config.self, from: config.data())
    #expect(decoded.modifiers.scroll[.command] == .actions(up: .zoomIn, down: .zoomOut) && decoded.modifiers.takesOverWheel)
    #expect(decoded.forDevice("mb03440910000").modifiers.scroll[.option] == .actions(up: .previousTab, down: .nextTab))
}

@Test func valuesReadInWords() {
    #expect(ModifierKeyChoice.values.map(ModifierKeyChoice.label)
        == ["Normal Scrolling", "Scroll Sideways", "Scroll Slowly", "Zoom", "Volume", "Tabs", "Spaces"])
    #expect(Config.Modifiers.Key.allCases.map(ModifierKeyChoice.title) == ["Shift", "Option", "Command", "Control"])
    // Every value Settings writes is one Kit reads.
    for value in ModifierKeyChoice.values where value != "none" { #expect(Config.HoldScroll.named[value] != nil) }
}

@Test func choosingCustomKeepsTheFilesUpAndDown() throws {
    var config = try tree(#"{"modifiers": {"control": {"scroll": {"up": "mute"}}}}"#)
    ModifierKeyChoice.choose(ModifierKeyChoice.customValue, for: .control, in: &config, scope: .global)
    #expect(ModifierKeyChoice.value(.control, in: config, scope: .global) == "custom")
    #expect(config[["modifiers", "control", "scroll", "up"]] as? String == "mute")
}

// An app's page: its own entry per key, else what the mice do.

@Test func anAppSetsAKeyOrLeavesItToTheMice() throws {
    var config = try tree(#"""
        {"modifiers": {"option": {"scroll": "slow"}},
         "devices": {"mb03440910000": {"modifiers": {"option": {"scroll": "tabs"}}}},
         "apps": {"com.apple.Safari": {"modifiers": {"command": {"scroll": "zoom"}, "control": {"scroll": {"up": "mute"}}}}}}
        """#)
    let app = "com.apple.Safari"
    #expect(ModifierKeyChoice.own(.command, in: config, app: app) == "zoom")
    #expect(ModifierKeyChoice.own(.control, in: config, app: app) == "custom")
    #expect(ModifierKeyChoice.own(.option, in: config, app: app) == nil)
    #expect(ModifierKeyChoice.summary(in: config, app: app) == "Command: Zoom. Control: Custom.")
    #expect(ModifierKeyChoice.summary(in: config, app: "com.apple.Notes") == nil)

    // Two mice that differ vary; one mouse reads as itself.
    #expect(ModifierKeyChoice.inherited(.option, in: config, mice: [.global, mouse]).values == ["slow", "tabs"])
    #expect(ModifierKeyChoice.inherited(.option, in: config, mice: [mouse]).values == ["tabs"])
    #expect(ModifierKeyChoice.inherited(.shift, in: config, mice: []).values == ["sideways"])

    ModifierKeyChoice.choose("volume", for: .option, in: &config, scope: ConfigTree.appScope(app))
    #expect(ModifierKeyChoice.own(.option, in: config, app: app) == "volume")
    let decoded = try JSONDecoder().decode(Config.self, from: config.data())
    #expect(decoded.settings(forApp: app)?.modifiers.scroll[.option] == .actions(up: .volumeUp, down: .volumeDown))

    // Resetting every key leaves no empty `modifiers` behind.
    for key in Config.Modifiers.Key.allCases { ModifierKeyChoice.reset(key, in: &config, app: app) }
    #expect(ModifierKeyChoice.summary(in: config, app: app) == nil)
    #expect(config[["apps", app, "modifiers"]] == nil)
}

@Test func anAppThatSetsOnlyAModifierKeyListsScrolling() throws {
    let config = try tree(#"{"apps": {"a.b": {"modifiers": {"command": {"scroll": "zoom"}}}, "c.d": {"modifiers": {}}}}"#)
    #expect(config.appSummary("a.b") == "Scrolling")
    #expect(config.appSummary("c.d") == AppList.noCustomSettings)
}
