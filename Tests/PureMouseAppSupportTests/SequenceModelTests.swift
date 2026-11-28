import Foundation
import PureMouseKit
import Testing
@testable import PureMouseAppSupport

// Sequence (#162) as Settings reads, names and writes it: `{"sequence": […], "label": …}`.

@Test func aSequenceBindingReadsItsStepsInOrder() {
    let json: [String: Any] = ["sequence": ["mute", ["wait": 200], ["open": "com.apple.Notes"], ["keys": "cmd+v"]] as [Any]]
    #expect(ButtonAction(json: json)
        == .sequence([.action(.named("mute")), .wait(200), .action(.open("com.apple.Notes")), .action(.keys("cmd+v"))],
                     label: nil))
    #expect(ButtonAction(json: ["sequence": ["mute"], "label": "Quiet"] as [String: Any])
        == .sequence([.action(.named("mute"))], label: "Quiet"))
}

@Test func aSequenceRowCountsItsStepsOrShowsItsName() {
    let steps: [SequenceStep] = [.action(.keys("cmd+c")), .wait(200), .action(.keys("cmd+v"))]
    #expect(ButtonAction.sequence(steps, label: nil).label == "Sequence: 3 steps")
    #expect(ButtonAction.sequence([.action(.named("mute"))], label: nil).label == "Sequence: 1 step")
    #expect(ButtonAction.sequence(steps, label: " Copy to Notes ").label == "Copy to Notes")
    #expect(ButtonAction.sequence(steps, label: "  ").label == "Sequence: 3 steps")
}

@Test func aWaitReadsInSeconds() {
    #expect(SequenceStep.waitLabel(200) == "Wait 0.2 s")
    #expect(SequenceStep.waitLabel(1500) == "Wait 1.5 s")
    #expect(SequenceStep.waitLabel(2000) == "Wait 2 s")
    #expect(SequenceStep.seconds(0) == "0" && SequenceStep.seconds(50) == "0.05" && SequenceStep.seconds(5) == "0.005")
    #expect(SequenceStep.wait(100).label == "Wait 0.1 s")
    #expect(SequenceStep.action(.keys("cmd+c")).label == ButtonAction.keys("cmd+c").label)
}

@Test func aSequenceBindingIsWrittenAsItsObjectAndKitReadsIt() throws {
    var config = ConfigTree()
    let steps: [SequenceStep] = [.action(.named("mute")), .wait(200), .action(.open("com.apple.Notes"))]
    config.bind("back", to: .sequence(steps, label: "Notes"))
    let written = config[["buttons", "back"]] as? [String: Any]
    #expect(written?["label"] as? String == "Notes")
    #expect((written?["sequence"] as? [Any])?.count == 3)
    #expect(config.binding("back") == .sequence(steps, label: "Notes"))
    config.bind("forward", to: .sequence([.action(.keys("cmd+c"))], label: nil))
    #expect((config[["buttons", "forward"]] as? [String: Any])?.keys.sorted() == ["sequence"])
    // What Settings writes, Kit reads, and ConfigCheck takes.
    let data = config.data()
    try ConfigCheck.validate(data)
    let kit = try JSONDecoder().decode(Config.self, from: data)
    guard case .action(.sequence(let back)) = kit.bindings[0x0053] else { Issue.record("back"); return }
    #expect(back.label == "Notes" && back.steps.count == 3)
    #expect(back.steps[1] == .wait(200))
    config.bind("gesture", direction: "up", to: .sequence(steps, label: nil))
    #expect((config[["buttons", "gesture", "up", "sequence"]] as? [Any])?.count == 3)
}
