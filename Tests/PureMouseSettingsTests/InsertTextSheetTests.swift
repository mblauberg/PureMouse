import Foundation
import PureMouseAppSupport
import Testing
@testable import PureMouseSettingsUI

// Insert Text… (#162): its picker entry, the editor it opens, and when it can be saved.

@Test func insertTextFollowsTheMenuItemEntry() {
    let custom = PickerEntry.all(allowsDefault: true, allowsGesture: true).filter { $0.group == "Custom" }
    let index = custom.firstIndex { $0.id == "text" }
    let entry = index.map { custom[$0] }
    #expect(entry?.label == "Insert Text…")
    #expect(index.map { custom[$0 - 1].id } == "menu")
    #expect(entry?.kind == .editor(.insertText))
    #expect(entry?.matches(.insertText("Kind regards,\nMatt")) == true)
    #expect(entry?.matches(.runShortcut("Start Focus")) == false)
}

@Test func theInsertTextEditorStartsFromItsOwnAction() {
    let target = BindingTarget(button: "back")
    #expect(SheetRequest(kind: .insertText, target: target, current: .insertText("A\nB")).initial == "A\nB")
    #expect(SheetRequest(kind: .insertText, target: target, current: .open("com.apple.Notes")).initial == "")
}

@MainActor @Test func theInsertTextSheetSaysWhatItTypes() {
    #expect(InsertTextSheet.title == "Insert Text")
    #expect(InsertTextSheet.caption == "Types this text where you're typing, line breaks included.")
    #expect(InsertTextSheet.tooLong.hasSuffix(".") && InsertTextSheet.tooLong.contains("1000"))
    #expect(ActionButton.tooltip(for: .insertText("Kind regards,\nMatt")) == "Types \u{201C}Kind regards, Matt\u{201D}")
}

@Test func itSavesOnlySomethingToTypeWithinTheCap() {
    #expect(!InsertTextSheet.isValid(""))
    #expect(InsertTextSheet.isValid(" "))
    #expect(InsertTextSheet.isValid("\n"))
    #expect(InsertTextSheet.isValid(String(repeating: "👩‍👩‍👧‍👦", count: 1000)))
    #expect(!InsertTextSheet.isValid(String(repeating: "a", count: 1001)))
    #expect(InsertTextSheet.isTooLong(String(repeating: "a", count: 1001)))
    #expect(!InsertTextSheet.isTooLong(""))
}
