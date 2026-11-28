import Foundation
import PureMouseAppSupport
import Testing
@testable import PureMouseSettingsUI

// Run Shortcut… (#162): its picker entry, the editor it opens, and when the editor warns.

@Test func runShortcutFollowsTheOpenEntry() {
    let custom = PickerEntry.all(allowsDefault: true, allowsGesture: true).filter { $0.group == "Custom" }
    let entry = custom.first { $0.id == "runShortcut" }
    #expect(entry?.id == "runShortcut" && entry?.label == "Run Shortcut…")
    #expect(entry?.kind == .editor(.runShortcut))
    #expect(entry?.matches(.runShortcut("Start Focus")) == true)
    #expect(entry?.matches(.run("shortcuts run 'Start Focus'")) == false)
}

@Test func theRunShortcutEditorStartsFromItsOwnAction() {
    let target = BindingTarget(button: "back")
    #expect(SheetRequest(kind: .runShortcut, target: target, current: .runShortcut("A")).initial == "A")
    #expect(SheetRequest(kind: .runShortcut, target: target, current: .open("com.apple.Notes")).initial == "")
}

@MainActor @Test func theRunShortcutSheetSaysWhatItRuns() {
    #expect(RunShortcutSheet.title == "Run Shortcut")
    #expect(RunShortcutSheet.caption.hasSuffix(".") && RunShortcutSheet.missing.hasSuffix("."))
    #expect(ActionButton.tooltip(for: .runShortcut("Start Focus")) == "Runs the Shortcut \u{201C}Start Focus\u{201D}")
}

@Test func itWarnsOnlyWhenTheListHasLoadedAndLacksTheName() {
    #expect(!RunShortcutSheet.isMissing("A", from: nil))          // still loading
    #expect(!RunShortcutSheet.isMissing("A", from: []))           // no list to check against
    #expect(!RunShortcutSheet.isMissing("", from: ["B"]))         // nothing typed yet
    #expect(!RunShortcutSheet.isMissing("B", from: ["B"]))
    #expect(RunShortcutSheet.isMissing("A", from: ["B"]))
}
