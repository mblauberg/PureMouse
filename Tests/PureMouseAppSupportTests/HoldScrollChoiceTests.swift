import Foundation
import PureMouseKit
import Testing
@testable import PureMouseAppSupport

// Hold and Scroll's child row (#161) as Settings reads and writes it: what is in effect per scope,
// what choosing writes, and Custom's two actions. Every value written decodes with Kit.

private func tree(_ json: String) throws -> ConfigTree { try ConfigTree(data: Data(json.utf8)) }

private let mouse = ConfigScope.device("mb03440910000")!
private let safari = ConfigTree.appScope("com.apple.Safari")

private func table(_ tree: ConfigTree, _ button: String = "back") -> [String: Any]? {
    (tree.root["buttons"] as? [String: Any])?[button] as? [String: Any]
}

private func backTable(_ binding: Config.Binding?) -> Config.Binding.Gesture? {
    if case .gesture(let table)? = binding { table } else { nil }
}

private func decode(_ tree: ConfigTree) throws -> Config { try JSONDecoder().decode(Config.self, from: tree.data()) }

@Test func theValuesReadInTheOrderTheRowListsThem() {
    #expect(HoldScrollChoice.menu.map { HoldScrollChoice.label($0) }
        == ["Volume", "Zoom", "Tabs", "Spaces", "Scroll Sideways", "Scroll Slowly", "Custom"])
    #expect(HoldScrollChoice.title == "Hold and Scroll")
    #expect(HoldScrollChoice.directions.map { HoldScrollChoice.directionTitle($0) } == ["Scroll up", "Scroll down"])
    // Every value Settings writes is one Kit reads.
    for value in HoldScrollChoice.values { #expect(Config.HoldScroll.named[value] != nil) }
    #expect(Config.HoldScroll.named[HoldScrollChoice.seed] != nil)
    #expect(HoldScrollChoice.direction(ofTrigger: "scroll.up") == "up" && HoldScrollChoice.direction(ofTrigger: "up") == nil)
    #expect(HoldScrollChoice.trigger("down") == "scroll.down" && Gesture.label("scroll.down") == "Scroll down")
}

@Test func theRowShowsTheValueInEffectInEachScope() throws {
    let config = try tree(#"""
        {"buttons": {"back": {"click": "navigateBack", "scroll": "spaces"}, "forward": {"scroll": {"up": "mute"}}},
         "devices": {"mb03440910000": {"buttons": {"back": {"scroll": "zoom"}}}},
         "apps": {"com.apple.Safari": {"buttons": {"back": {"click": "mute"}}}}}
        """#)
    let global = HoldScrollChoice.reading(of: config.scopedButton("back", in: .global))
    #expect(global.own == "spaces" && global.effective == "spaces" && global.isShown && !global.isCustom)
    #expect(HoldScrollChoice.reading(of: config.scopedButton("forward", in: .global)).isCustom)
    // A mouse sets its own, or inherits All Mice's.
    #expect(HoldScrollChoice.reading(of: config.scopedButton("back", in: mouse)).own == "zoom")
    let other = HoldScrollChoice.reading(of: config.scopedButton("forward", in: mouse))
    #expect(other.own == nil && other.inherited == "custom" && other.isCustom)
    // An app that sets only a click inherits the wider scroll.
    let app = HoldScrollChoice.reading(of: config.appButton("com.apple.Safari", button: "back"))
    #expect(app.own == nil && app.inherited == "spaces" && app.effective == "spaces")
    // No Hold and Scroll: no row.
    #expect(!HoldScrollChoice.reading(of: config.scopedButton("middle", in: .global)).isShown)
    let hold = try tree(#"{"buttons": {"back": {"hold": "mute"}}}"#)
    #expect(!HoldScrollChoice.reading(of: hold.scopedButton("back", in: .global)).isShown)
}

@Test func anOwnHoldFormHidesTheWiderScroll() throws {
    let config = try tree(#"""
        {"buttons": {"back": {"scroll": "volume"}},
         "apps": {"com.apple.Safari": {"buttons": {"back": {"hold": "mute"}}}}}
        """#)
    #expect(!HoldScrollChoice.reading(of: config.appButton("com.apple.Safari", button: "back")).isShown)
}

@Test func choosingWritesScrollAndDropsTheOtherHoldForms() throws {
    var config = try tree(#"{"buttons": {"back": {"click": "navigateBack", "hold": "mute"}}}"#)
    config.bindTrigger("back", "hold", to: .holdAndScroll("tabs"))
    #expect(table(config)?["scroll"] as? String == "tabs" && table(config)?["hold"] == nil)
    #expect(table(config)?["click"] as? String == "navigateBack")

    var moves = try tree(#"{"buttons": {"back": {"click": "navigateBack", "up": "missionControl", "down": "appExpose"}}}"#)
    moves.bindTrigger("back", "hold", to: .holdAndScroll("volume"))
    #expect(table(moves)?["up"] == nil && table(moves)?["down"] == nil && table(moves)?["scroll"] as? String == "volume")
    // The other way: Hold and Move or an action replaces Hold and Scroll.
    moves.bindHoldAndMove("back")
    #expect(table(moves)?["scroll"] == nil && table(moves)?["up"] != nil)
    var back = try tree(#"{"buttons": {"back": {"click": "navigateBack", "scroll": "volume"}}}"#)
    back.bindTrigger("back", "hold", to: .named("mute"))
    #expect(table(back)?["scroll"] == nil && table(back)?["hold"] as? String == "mute")

    for value in HoldScrollChoice.values {
        var each = try tree(#"{"buttons": {"back": {"click": "navigateBack"}}}"#)
        each.bindTrigger("back", "hold", to: .holdAndScroll(value))
        let binding = try #require(backTable(decode(each).bindings[0x53]))
        #expect(binding.scroll == Config.HoldScroll.named[value] && binding.click == .navigateBack && !binding.moves)
    }
}

@Test func onTheGestureButtonTheDefaultDirectionsStayOut() throws {
    var config = try tree(#"""
        {"buttons": {"gesture": {"click": "missionControl", "up": "missionControl", "down": "appExpose",
                                 "left": "spaceLeft", "right": "spaceRight"}}}
        """#)
    config.bindTrigger("gesture", "hold", to: .holdAndScroll("zoom"))
    let written = table(config, "gesture")
    #expect(written?["scroll"] as? String == "zoom" && written?["click"] as? String == "missionControl")
    #expect(["up", "down", "left", "right", "hold"].allSatisfy { written?[$0] == nil })
    let binding = try #require(backTable(decode(config).bindings[0xC3]))
    #expect(binding.scroll == Config.HoldScroll.named["zoom"] && !binding.moves)

    // From nothing at the top level, the default set's directions are not written beside `scroll`.
    var bare = try tree("{}")
    bare.bindTrigger("gesture", "hold", to: .holdAndScroll("tabs"))
    let fresh = try #require(backTable(decode(bare).bindings[0xC3]))
    #expect(fresh.scroll == Config.HoldScroll.named["tabs"] && !fresh.moves)
}

@Test func aMouseAndAnAppWriteTheirOwnAndInheritTheRest() throws {
    var config = try tree(#"{"buttons": {"back": {"click": "navigateBack", "scroll": "volume"}}}"#)
    config.bindTrigger("back", "hold", to: .holdAndScroll("zoom"), in: mouse)
    #expect(HoldScrollChoice.reading(of: config.scopedButton("back", in: mouse)).own == "zoom")
    #expect(HoldScrollChoice.reading(of: config.scopedButton("back", in: .global)).own == "volume", "All Mice stays")
    let decoded = try decode(config)
    let device = try #require(backTable(decoded.forDevice("mb03440910000").bindings[0x53]))
    #expect(device.scroll == Config.HoldScroll.named["zoom"] && device.click == .navigateBack)

    config.bindTrigger("back", "hold", to: .holdAndScroll("tabs"), in: safari)
    let app = HoldScrollChoice.reading(of: config.appButton("com.apple.Safari", button: "back"))
    #expect(app.own == "tabs" && app.effective == "tabs")
    let inApp = try #require(backTable(decode(config).settings(forApp: "com.apple.Safari")?.bindings[0x53]))
    #expect(inApp.scroll == Config.HoldScroll.named["tabs"] && inApp.click == .navigateBack)

    // Same as All Mice: the scope's own is removed, and the wider one shows through again.
    config.bindTrigger("back", "hold", to: .standard, in: safari)
    let again = HoldScrollChoice.reading(of: config.appButton("com.apple.Safari", button: "back"))
    #expect(again.own == nil && again.inherited == "volume")
    config.bindTrigger("back", "hold", to: .standard, in: mouse)
    #expect(HoldScrollChoice.reading(of: config.scopedButton("back", in: mouse)).own == nil)
}

@Test func anAppReplacesAWiderHoldAndMove() throws {
    var config = try tree(#"{"buttons": {"back": {"click": "navigateBack", "up": "missionControl"}}}"#)
    config.bindTrigger("back", "hold", to: .holdAndScroll("volume"), in: safari)
    let inApp = try #require(backTable(decode(config).settings(forApp: "com.apple.Safari")?.bindings[0x53]))
    #expect(inApp.scroll == Config.HoldScroll.named["volume"] && !inApp.moves)
}

@Test func choosingTheValueAlreadySetChangesNothing() throws {
    var config = try tree(#"{"buttons": {"back": {"click": "navigateBack", "scroll": "volume"}}}"#)
    let before = config.data()
    config.bindTrigger("back", "hold", to: .holdAndScroll("volume"))
    #expect(config.data() == before)
    config.bindHoldAndScroll("back", to: "nonsense")
    #expect(config.data() == before)
}

@Test func customWritesTheCurrentPairAndEachActionEdits() throws {
    var config = try tree(#"{"buttons": {"back": {"click": "navigateBack", "scroll": "spaces"}}}"#)
    config.bindTrigger("back", "hold", to: .holdAndScroll(HoldScrollChoice.customValue))
    let scroll = table(config)?["scroll"] as? [String: Any]
    #expect(scroll?["up"] as? String == "spaceLeft" && scroll?["down"] as? String == "spaceRight")
    #expect(HoldScrollChoice.reading(of: config.scopedButton("back", in: .global)).isCustom)
    let pair = config.holdScrollActions("back")
    #expect(pair.up == .named("spaceLeft") && pair.down == .named("spaceRight"))
    let kit = try #require(backTable(decode(config).bindings[0x53]))
    #expect(kit.scroll == .actions(up: .spaceLeft, down: .spaceRight))

    // Choosing Custom again keeps what is there.
    let before = config.data()
    config.bindTrigger("back", "hold", to: .holdAndScroll(HoldScrollChoice.customValue))
    #expect(config.data() == before)

    config.bindTrigger("back", HoldScrollChoice.trigger("up"), to: .named("mute"))
    #expect(config.holdScrollActions("back").up == .named("mute") && config.holdScrollActions("back").down == .named("spaceRight"))
    config.bindTrigger("back", HoldScrollChoice.trigger("down"), to: .keys("cmd+shift+4"))
    #expect(config.holdScrollActions("back").down == .keys("cmd+shift+4"))
    #expect(try backTable(decode(config).bindings[0x53])?.scroll?.actions.count == 2)

    // No Action on one side is written; on both, Kit would refuse the pair, so nothing changes.
    config.bindTrigger("back", HoldScrollChoice.trigger("up"), to: .named("none"))
    #expect(config.holdScrollActions("back").up == .named("none"))
    #expect(try backTable(decode(config).bindings[0x53])?.scroll?.actions.first == Action.none)
    let single = config.data()
    config.bindTrigger("back", HoldScrollChoice.trigger("down"), to: .named("none"))
    #expect(config.data() == single)
}

@Test func customFromSidewaysOrSlowStartsFromVolume() throws {
    for value in ["sideways", "slow"] {
        var config = try tree(#"{"buttons": {"back": {"scroll": "\#(value)"}}}"#)
        #expect(config.holdScrollActions("back").up == .named("volumeUp"))
        config.bindTrigger("back", "hold", to: .holdAndScroll(HoldScrollChoice.customValue))
        let kit = try #require(backTable(decode(config).bindings[0x53]))
        #expect(kit.scroll == .actions(up: .volumeUp, down: .volumeDown))
    }
}

@Test func customActionsFollowTheScopeThatSetsThem() throws {
    var config = try tree(#"{"buttons": {"back": {"scroll": {"up": "mute", "down": "playPause"}}}}"#)
    // A mouse inherits All Mice's pair, and editing one side writes the pair whole under the mouse.
    #expect(config.holdScrollActions("back", in: mouse).up == .named("mute"))
    config.bindTrigger("back", HoldScrollChoice.trigger("down"), to: .named("nextTrack"), in: mouse)
    #expect(config.holdScrollActions("back", in: mouse).up == .named("mute"))
    #expect(config.holdScrollActions("back", in: mouse).down == .named("nextTrack"))
    #expect(config.holdScrollActions("back").down == .named("playPause"), "All Mice stays")
    let device = try #require(backTable(decode(config).forDevice("mb03440910000").bindings[0x53]))
    #expect(device.scroll == .actions(up: .mute, down: .nextTrack))
}

@Test func anEditThatWouldNotDecodeIsNotWritten() throws {
    // A direction row with no custom pair in effect has nothing to edit.
    var config = try tree(#"{"buttons": {"back": {"scroll": "volume"}}}"#)
    let before = config.data()
    config.bindTrigger("back", HoldScrollChoice.trigger("up"), to: .named("mute"))
    #expect(config.data() == before)
}
