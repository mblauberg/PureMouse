import Foundation
import Testing
@testable import PureMouseKit

/// `{"sequence": […]}` (#162, Sequence): where it decodes, what a step can be, its limits, and how
/// a bad step is reported.
@Suite struct SequenceActionTests {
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

    @Test func decodesItsStepsInOrderAsAnActionTheSessionRuns() throws {
        let sequence = try action(#"""
            {"sequence": [{"keys": "cmd+c"}, {"wait": 200}, {"open": "com.apple.Notes"}, {"wait": 0}, "missionControl"]}
            """#)
        #expect(sequence == .sequence(ActionSequence(steps: [
            .action(.keys(Keystroke("cmd+c")!)), .wait(200), .action(.open(.app("com.apple.Notes"))), .wait(0),
            .action(.missionControl),
        ])))
        #expect(sequence.name == "sequence" && sequence.actsOnDevice && !sequence.isWhileHeld)
    }

    @Test func aLabelIsKeptAsWritten() throws {
        let labelled = try action(#"{"sequence": ["mute"], "label": " Quiet "}"#)
        #expect(labelled == .sequence(ActionSequence(steps: [.action(.mute)], label: " Quiet ")))
        #expect(try action(#"{"sequence": ["mute"]}"#) == .sequence(ActionSequence(steps: [.action(.mute)])))
    }

    @Test func everyOneShotActionCanBeAStep() throws {
        let sequence = try action(#"""
            {"sequence": [{"run": "say hi"}, {"runShortcut": "Log Water"}, {"text": "Hello"},
                          {"applescript": "beep"}, {"menu": ["Edit", "Paste"]}, {"haptic": "knock"},
                          "dragLock", {"switchComputer": 2}]}
            """#)
        guard case .sequence(let steps) = sequence else { Issue.record("not a sequence"); return }
        #expect(steps.steps.count == 8)
        #expect(steps.steps.last == .action(.switchComputer(2)))
    }

    @Test func decodesOnEveryTriggerAScopeAndTheThumbWheel() throws {
        let config = try decode(#"""
            {"buttons": {"back": {"sequence": ["mute", {"wait": 100}, "mute"]},
                         "forward": {"click": "navigateForward", "hold": {"sequence": ["launchpad"]},
                                     "doubleClick": {"sequence": ["appExpose"]}},
                         "gesture": {"up": {"sequence": ["missionControl"]}},
                         "top": {"scroll": {"up": {"sequence": ["zoomIn"]}, "down": "zoomOut"}}},
             "thumbWheel": {"left": {"sequence": ["previousTab"]}, "right": "nextTab"}}
            """#)
        guard case .action(.sequence(let back)) = config.bindings[0x0053] else { Issue.record("back"); return }
        #expect(back.steps == [.action(.mute), .wait(100), .action(.mute)])
        guard case .gesture(let forward) = config.bindings[0x0056] else { Issue.record("forward"); return }
        #expect(forward.hold == .sequence(ActionSequence(steps: [.action(.launchpad)])))
        #expect(forward.doubleClick == .sequence(ActionSequence(steps: [.action(.appExpose)])))
        #expect(config.thumbWheel?.mode == .actions(left: .sequence(ActionSequence(steps: [.action(.previousTab)])),
                                                    right: .nextTab))
        try ConfigCheck.validate(Data(#"""
            {"devices": {"pb034": {"buttons": {"back": {"sequence": ["mute"]}}}},
             "apps": {"com.apple.Safari": {"buttons": {"forward": {"sequence": [{"keys": "cmd+l"}, {"text": "x"}]}}}}}
            """#.utf8))
    }

    @Test func theLimitsAreRanges() throws {
        #expect(ActionSequence.stepRange == 1...8)
        #expect(ActionSequence.waitRange == 0...2000)
        #expect(ActionSequence.runLimit == .seconds(10))
        let eight = try action(#"{"sequence": ["mute", "mute", "mute", "mute", "mute", "mute", "mute", {"wait": 2000}]}"#)
        guard case .sequence(let sequence) = eight else { Issue.record("eight"); return }
        #expect(sequence.steps.count == 8 && sequence.steps.last == .wait(2000))
    }

    @Test func aBadSequenceNamesTheField() {
        for (json, field, words) in [
            (#"{"buttons": {"back": {"sequence": []}}}"#, "buttons.back.sequence", "expected 1–8 steps, got 0"),
            (#"{"buttons": {"back": {"sequence": ["mute", "mute", "mute", "mute", "mute", "mute", "mute", "mute", "mute"]}}}"#,
             "buttons.back.sequence", "expected 1–8 steps, got 9"),
            (#"{"buttons": {"back": {"sequence": "mute"}}}"#, "buttons.back.sequence", "expected a list of steps"),
            (#"{"buttons": {"back": {"sequence": ["mute", {"wait": 2001}]}}}"#, "buttons.back.sequence[1].wait",
             "expected a wait of 0–2000 ms, got 2001"),
            (#"{"buttons": {"back": {"sequence": ["mute", {"wait": -1}]}}}"#, "buttons.back.sequence[1].wait", "got -1"),
            (#"{"buttons": {"back": {"sequence": [{"wait": 1.5}]}}}"#, "buttons.back.sequence[0].wait", "whole milliseconds"),
            (#"{"buttons": {"back": {"sequence": ["mute", "mute", {"sequence": ["mute"]}]}}}"#,
             "buttons.back.sequence[2].sequence", "cannot hold another sequence"),
            (#"{"buttons": {"back": {"sequence": ["mute", "precisePointer"]}}}"#, "buttons.back.sequence[1]",
             "precisePointer works only as a button's click or hold"),
            (#"{"buttons": {"back": {"sequence": [{"precisePointer": 400}]}}}"#, "buttons.back.sequence[0]",
             "precisePointer works only"),
            (#"{"buttons": {"back": {"sequence": ["none"]}}}"#, "buttons.back.sequence[0]", "not none"),
            (#"{"buttons": {"back": {"sequence": ["mute", "teleport"]}}}"#, "buttons.back.sequence[1]", "unknown action"),
            (#"{"buttons": {"back": {"sequence": [{"switchComputer": 2}, "mute"]}}}"#, "buttons.back.sequence[0]",
             "switchComputer can only be the last step"),
            (#"{"buttons": {"back": {"sequence": ["mute"], "label": "  "}}}"#, "buttons.back.label", "expected a name"),
            (#"{"buttons": {"back": {"sequence": ["mute"], "label": "\#(String(repeating: "a", count: 61))"}}}"#,
             "buttons.back.label", "at most 60 characters, got 61"),
            (#"{"apps": {"com.apple.Safari": {"buttons": {"back": {"sequence": []}}}}}"#, "back.sequence", "got 0"),
            (#"{"thumbWheel": {"left": {"sequence": [{"wait": 5000}]}}}"#, "thumbWheel.left.sequence[0].wait", "got 5000"),
            (#"{"buttons": {"top": {"scroll": {"up": {"sequence": ["none"]}}}}}"#, "top.scroll.up.sequence[0]", "not none"),
        ] {
            let text = message(json)
            #expect(text?.contains(field) == true && text?.contains(words) == true, "\(json): \(text ?? "accepted")")
        }
    }

    @Test func switchComputerAsTheLastStepIsAccepted() throws {
        let last = try action(#"{"sequence": [{"keys": "cmd+s"}, {"wait": 300}, {"switchComputer": 2}]}"#)
        #expect(last == .sequence(ActionSequence(steps: [.action(.keys(Keystroke("cmd+s")!)), .wait(300),
                                                         .action(.switchComputer(2))])))
    }

    @Test func aWaitIsReadBeforeAnythingElseInItsStep() throws {
        // A step is one thing: an object naming a wait is the wait.
        #expect(try action(#"{"sequence": [{"wait": 10, "keys": "cmd+c"}]}"#)
            == .sequence(ActionSequence(steps: [.wait(10)])))
    }

    @Test func anEarlierKeyWinsAsForEveryAction() throws {
        #expect(try action(#"{"menu": ["Edit", "Copy"], "sequence": ["mute"]}"#) == .menuItem(["Edit", "Copy"]))
        #expect(try action(#"{"sequence": ["mute"], "haptic": "knock"}"#)
            == .sequence(ActionSequence(steps: [.action(.mute)])))
    }

    @Test func theUnknownActionMessageNamesSequence() {
        #expect(message(#"{"buttons": {"back": {"nothing": 1}}}"#)?.contains(#"{"sequence": [...]}"#) == true)
    }
}
