import Foundation
import PureMouseKit
import Testing
@testable import PureMouseAppSupport

// Hold and Scroll (#161) as Settings reads it: the Hold row shows it, and another hold form
// chosen there replaces it, as one hold form replaces another.

private func tree(_ json: String) throws -> ConfigTree { try ConfigTree(data: Data(json.utf8)) }

private func back(_ tree: ConfigTree) -> [String: Any]? { tree.root["buttons"].flatMap { ($0 as? [String: Any])?["back"] as? [String: Any] } }

@Test func theHoldRowShowsHoldAndScroll() throws {
    let config = try tree(#"{"buttons": {"back": {"click": "navigateBack", "scroll": "spaces"}}}"#)
    let row = config.scopedButton("back", in: .global)
    #expect(row.own == .gesture && row.click == .named("navigateBack"))
    #expect(row.hold.own == .holdAndScroll("spaces") && row.hold.isSet)
    #expect(row.hold.effective.label == "Hold and Scroll: Spaces")
    #expect(row.directions.isEmpty)
    #expect(ButtonAction.holdAndScroll("sideways").label == "Hold and Scroll: Scroll Sideways")
    #expect(ButtonAction.holdAndScroll("slow").label == "Hold and Scroll: Scroll Slowly")
    let custom = try tree(#"{"buttons": {"back": {"scroll": {"up": "mute"}}}}"#)
    #expect(custom.scopedButton("back", in: .global).hold.own == .holdAndScroll("custom"))
    #expect(ButtonAction.holdAndScroll("custom").label == "Hold and Scroll: Custom")
}

@Test func anAppInheritsTheWiderHoldAndScroll() throws {
    let config = try tree(#"{"buttons": {"back": {"scroll": "volume"}}, "apps": {"com.apple.Safari": {"buttons": {"back": {"click": "mute"}}}}}"#)
    let row = config.appButton("com.apple.Safari", button: "back")
    #expect(row.hold.own == .standard && row.hold.inherited == .holdAndScroll("volume"))
    // Its own hold hides the wider scroll.
    let own = try tree(#"{"buttons": {"back": {"scroll": "volume"}}, "apps": {"com.apple.Safari": {"buttons": {"back": {"hold": "mute"}}}}}"#)
    #expect(own.appButton("com.apple.Safari", button: "back").hold.own == .named("mute"))
}

@Test func anotherHoldFormReplacesIt() throws {
    let json = #"{"buttons": {"back": {"click": "navigateBack", "scroll": "spaces"}}}"#
    var hold = try tree(json)
    hold.bindTrigger("back", "hold", to: .named("mute"))
    #expect(back(hold)?["hold"] as? String == "mute" && back(hold)?["scroll"] == nil)
    #expect(back(hold)?["click"] as? String == "navigateBack")

    var cleared = try tree(json)
    cleared.bindTrigger("back", "hold", to: .standard)
    #expect(back(cleared)?["scroll"] == nil)

    var moves = try tree(json)
    moves.bindHoldAndMove("back")
    #expect(back(moves)?["scroll"] == nil && back(moves)?["up"] != nil)

    var direction = try tree(json)
    direction.bind("back", direction: "up", to: .named("missionControl"))
    #expect(back(direction)?["scroll"] == nil && back(direction)?["up"] as? String == "missionControl")
}

@Test func otherTriggersLeaveItAlone() throws {
    var config = try tree(#"{"buttons": {"back": {"scroll": "zoom"}}}"#)
    config.bindTrigger("back", "doubleClick", to: .named("missionControl"))
    #expect(back(config)?["scroll"] as? String == "zoom" && back(config)?["doubleClick"] as? String == "missionControl")
}

@Test func mergingReplacesTheWiderHoldFormWhole() {
    let wider: [String: Any] = ["click": "navigateBack", "up": "missionControl", "down": "appExpose"]
    let merged = Gesture.merge(["scroll": "tabs"], over: wider)
    #expect(merged["up"] == nil && merged["down"] == nil && merged["scroll"] as? String == "tabs")
    #expect(merged["click"] as? String == "navigateBack")
    let back = Gesture.merge(["hold": "mute"], over: ["scroll": "tabs"])
    #expect(back["scroll"] == nil && back["hold"] as? String == "mute")
    #expect(Gesture.isTable(["scroll": "tabs"]))
}
