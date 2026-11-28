import Foundation
import PureMouseAppSupport
import PureMouseKit
import Testing
@testable import PureMouseSettingsUI

// Sequence… (#162): its picker entry, what a step's picker offers, what the sheet warns about and
// what Save writes.

@Test func sequenceFollowsTheInsertTextEntry() {
    let custom = PickerEntry.all(allowsDefault: true, allowsGesture: true).filter { $0.group == "Custom" }
    #expect(custom.last?.id == "sequence")
    #expect(custom.dropLast().last?.id == "text")
    let entry = custom.last
    #expect(entry?.label == "Sequence…" && entry?.kind == .editor(.sequence))
    #expect(entry?.matches(.sequence([.wait(100)], label: nil)) == true)
    #expect(entry?.matches(.keys("cmd+b")) == false)
    #expect(SheetRequest.Kind.sequence.entryID == "sequence")
}

@Test func aStepsPickerOffersOneShotActionsOnly() {
    let entries = PickerEntry.all(allowsDefault: false, allowsGesture: false, row: .step(0, of: 2))
    let ids = entries.map(\.id)
    #expect(!ids.contains("none") && !ids.contains("default") && !ids.contains("sequence"))
    #expect(!ids.contains("precisePointer") && !ids.contains("gesture") && !ids.contains("holdAndScroll"))
    #expect(!entries.contains { $0.group == "More Ways to Press" })
    // Every other editor is there, and swaps the sheet's content.
    #expect(entries.filter { $0.group == "Custom" }.map(\.id) == ["keys", "applescript", "open", "runShortcut", "menu", "text"])
    #expect(ids.contains("mute"))
}

@MainActor @Test func switchToComputerIsOnlyForTheLastStep() {
    let three = ActionButton.switchComputerAvailability(for: .standard, devices: [])
    let first = PickerEntry.all(allowsDefault: false, allowsGesture: false, computers: three, row: .step(0, of: 2))
        .filter { $0.id.hasPrefix("switchComputer.") }
    #expect(first.count == 3 && first.allSatisfy { $0.isDisabled && $0.caption == "Only as the last step." })
    let last = PickerEntry.all(allowsDefault: false, allowsGesture: false, computers: three, row: .step(1, of: 2))
        .filter { $0.id.hasPrefix("switchComputer.") }
    #expect(last.count == 3 && last.allSatisfy { !$0.isDisabled && $0.caption == nil })
}

@Test func theSequenceEditorStartsFromItsStepsAndName() {
    let target = BindingTarget(button: "back")
    let action = ButtonAction.sequence([.action(.keys("cmd+c")), .wait(200)], label: "Copy")
    #expect(SheetRequest(kind: .sequence, target: target, current: action).initial == "Copy")
    #expect(SheetRequest(kind: .sequence, target: target, current: .sequence([.wait(100)], label: nil)).initial == "")
    #expect(SheetRequest(kind: .sequence, target: target, current: .keys("cmd+b")).initial == "")
    #expect(SequenceSheet.steps(of: action) == [.action(.keys("cmd+c")), .wait(200)])
    // A new one starts with one step to choose.
    #expect(SequenceSheet.steps(of: .keys("cmd+b")) == [.action(.standard)])
}

@MainActor @Test func theSequenceSheetSaysWhatItRuns() {
    #expect(SequenceSheet.title == "Sequence")
    #expect(SequenceSheet.caption == "Runs the steps in order, for 10 seconds at most.")
    for text in [SequenceSheet.empty, SequenceSheet.unchosen, SequenceSheet.switchNotLast, SequenceSheet.nameTooLong,
                 SequenceSheet.full] {
        #expect(text.hasSuffix("."))
    }
    #expect(SequenceSheet.nameTooLong.contains("60") && SequenceSheet.full.contains("8"))
    #expect(ActionButton.tooltip(for: .sequence([.action(.keys("cmd+c")), .wait(200)], label: nil))
        == "\(ButtonAction.keys("cmd+c").label), Wait 0.2 s")
}

@MainActor @Test func saveWaitsForEveryStepAndKeepsSwitchToComputerLast() {
    let copy = SequenceStep.action(.keys("cmd+c"))
    #expect(SequenceSheet.problem([copy, .wait(200)], name: "") == nil)
    #expect(SequenceSheet.problem([], name: "") == SequenceSheet.empty)
    #expect(SequenceSheet.problem([copy, .action(.standard)], name: "") == SequenceSheet.unchosen)
    #expect(SequenceSheet.problem([.action(.switchComputer(2)), copy], name: "") == SequenceSheet.switchNotLast)
    #expect(SequenceSheet.problem([copy, .action(.switchComputer(2))], name: "") == nil)
    #expect(SequenceSheet.problem([copy], name: String(repeating: "a", count: 61)) == SequenceSheet.nameTooLong)
    #expect(SequenceSheet.problem([copy], name: " " + String(repeating: "a", count: 60) + " ") == nil)
    // A step still to choose only keeps Save dimmed: a new sequence starts that way.
    #expect(SequenceSheet.shownProblem([.action(.standard)], name: "") == nil)
    #expect(SequenceSheet.shownProblem([], name: "") == nil)
    #expect(SequenceSheet.shownProblem([.action(.switchComputer(1)), copy], name: "") == SequenceSheet.switchNotLast)
}

@MainActor @Test func saveWritesTheStepsAndTheNameTrimmed() throws {
    let steps: [SequenceStep] = [.action(.keys("cmd+c")), .wait(200), .action(.open("com.apple.Notes"))]
    #expect(SequenceSheet.action(steps, name: " Copy to Notes ") == .sequence(steps, label: "Copy to Notes"))
    #expect(SequenceSheet.action(steps, name: "  ") == .sequence(steps, label: nil))
    var config = ConfigTree()
    config.bind("back", to: SequenceSheet.action(steps, name: "Notes"))
    try ConfigCheck.validate(config.data())
}

@MainActor @Test func aWaitsChoicesKeepAHandWrittenOne() {
    #expect(SequenceSheet.waitChoices(including: 200) == SequenceSheet.waits)
    #expect(SequenceSheet.waitChoices(including: 250) == [100, 200, 250, 300, 500, 1000, 1500, 2000])
    #expect(SequenceSheet.waitChoices(including: 0).first == 0)
    #expect(SequenceSheet.waits.allSatisfy { ActionSequence.waitRange.contains($0) })
}

@MainActor @Test func aStepsEditorSaysWhichStepItIsFor() {
    let target = BindingTarget(button: "back", app: "com.apple.Safari", appName: "Safari")
    #expect(SequenceSheet.target(ofStep: 1, in: target).subtitle == "For step 2 of this sequence in Safari.")
    #expect(SequenceSheet.target(ofStep: 0, in: BindingTarget(button: "gesture", direction: "up")).subtitle
        == "For step 1 of this sequence.")
    #expect(SequenceSheet.target(ofStep: 0, in: target).app == "com.apple.Safari")
    #expect(SequenceSheet.stepName(2) == "Step 3")
}
