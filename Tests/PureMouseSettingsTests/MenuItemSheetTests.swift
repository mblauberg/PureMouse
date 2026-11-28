import Foundation
import PureMouseAppSupport
import PureMouseKit
import Testing
@testable import PureMouseSettingsUI

// Menu Item… (#162): its picker entry, the editor it opens, what the editor warns about and what
// Save writes.

@Test func menuItemFollowsTheRunShortcutEntry() {
    let custom = PickerEntry.all(allowsDefault: true, allowsGesture: true).filter { $0.group == "Custom" }
    let index = custom.firstIndex { $0.id == "menu" }
    #expect(index.map { custom[$0 - 1].id } == "runShortcut")
    let entry = index.map { custom[$0] }
    #expect(entry?.label == "Menu Item…" && entry?.kind == .editor(.menuItem))
    #expect(entry?.matches(.menuItem(["Format", "Font", "Bold"])) == true)
    #expect(entry?.matches(.keys("cmd+b")) == false)
    #expect(SheetRequest.Kind.menuItem.entryID == "menu")
}

@Test func theMenuItemEditorStartsFromItsOwnActionAsOneLine() {
    let target = BindingTarget(button: "back")
    #expect(SheetRequest(kind: .menuItem, target: target, current: .menuItem(["Format", "Font", "Bold"])).initial
        == "Format > Font > Bold")
    #expect(SheetRequest(kind: .menuItem, target: target, current: .keys("cmd+b")).initial == "")
}

@MainActor @Test func theMenuItemSheetSaysWhatItChooses() {
    #expect(MenuItemSheet.title == "Menu Item")
    #expect(MenuItemSheet.prompt == "Format > Font > Bold")
    #expect(MenuItemSheet.caption == "Chooses this item in the app you're using. Put > between a menu and the item in it.")
    for text in [MenuItemSheet.tooFew, MenuItemSheet.blank, MenuItemSheet.tooMany, MenuItemSheet.tooLong] {
        #expect(text.hasSuffix("."))
    }
    #expect(MenuItemSheet.tooMany.contains("5") && MenuItemSheet.tooLong.contains("200"))
    #expect(ActionButton.tooltip(for: .menuItem(["Format", "Font", "Bold"])) == "Chooses Format > Font > Bold")
}

@MainActor @Test func itSavesAMenuAndAnItemWithinTheLimits() {
    let none = ButtonAction.standard
    #expect(MenuItemSheet.isValid("Edit > Copy", opened: none))
    #expect(MenuItemSheet.isValid("Format->Font->Bold", opened: none))
    #expect(!MenuItemSheet.isValid("", opened: none) && !MenuItemSheet.isValid("Edit", opened: none))
    #expect(!MenuItemSheet.isValid("Edit >", opened: none) && !MenuItemSheet.isValid("A > B > C > D > E > F", opened: none))
    #expect(MenuItemSheet.isValid("A > B > C > D > E", opened: none))
    #expect(!MenuItemSheet.isValid("Window > " + String(repeating: "a", count: 201), opened: none))
}

@MainActor @Test func itWarnsOnlyOnceSomethingIsTyped() {
    let none = ButtonAction.standard
    #expect(MenuItemSheet.problem("", opened: none) == nil)
    #expect(MenuItemSheet.problem("  ", opened: none) == nil)
    #expect(MenuItemSheet.problem("Edit > Copy", opened: none) == nil)
    #expect(MenuItemSheet.problem("Edit", opened: none) == MenuItemSheet.tooFew)
    #expect(MenuItemSheet.problem("Edit > > Copy", opened: none) == MenuItemSheet.blank)
    #expect(MenuItemSheet.problem("A > B > C > D > E > F", opened: none) == MenuItemSheet.tooMany)
    #expect(MenuItemSheet.problem("Window > " + String(repeating: "a", count: 201), opened: none) == MenuItemSheet.tooLong)
}

@MainActor @Test func saveWritesTheTitlesAndKeepsAnUnchangedPath() {
    #expect(MenuItemSheet.path(for: " Edit >Find>  Find…", opened: .standard) == ["Edit", "Find", "Find…"])
    // Opened and saved as it was, a path keeps its titles exactly, a `>` in one included.
    let odd = ButtonAction.menuItem(["View", "Sort > Name", " Ascending "])
    let request = SheetRequest(kind: .menuItem, target: BindingTarget(button: "back"), current: odd)
    #expect(MenuItemSheet.path(for: request.initial, opened: request.current) == ["View", "Sort > Name", " Ascending "])
    #expect(MenuItemSheet.isValid(request.initial, opened: request.current))
    // Edited, it is read from the line.
    #expect(MenuItemSheet.path(for: "View > Sort", opened: odd) == ["View", "Sort"])
    #expect(ButtonAction.menuItem(MenuItemSheet.path(for: "Edit > Copy", opened: .standard)).json as? [String: [String]]
        == ["menu": ["Edit", "Copy"]])
}
