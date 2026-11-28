import Foundation
import PureMouseAppSupport
import Testing
@testable import PureMouseSettingsUI

// Open… (#162): its picker entry, the editor it opens, and what Choose… writes.

@Test func openFollowsTheRunScriptEntry() {
    let entries = PickerEntry.all(allowsDefault: true, allowsGesture: true)
    let custom = entries.filter { $0.group == "Custom" }
    #expect(custom.map(\.id) == ["keys", "applescript", "open", "runShortcut", "menu", "text", "sequence"])
    #expect(custom.map(\.label) == ["Keyboard Shortcut…", "Run Script…", "Open…", "Run Shortcut…", "Menu Item…", "Insert Text…", "Sequence…"])
    let open = custom.first { $0.id == "open" }
    #expect(open?.kind == .editor(.open))
    #expect(open?.matches(.open("com.apple.Notes")) == true)
    #expect(open?.matches(.run("open -a Notes")) == false)
}

@Test func eachEditorStartsFromItsOwnAction() {
    let target = BindingTarget(button: "back")
    #expect(SheetRequest(kind: .open, target: target, current: .open("~/Downloads")).initial == "~/Downloads")
    #expect(SheetRequest(kind: .open, target: target, current: .keys("cmd+w")).initial == "")
    #expect(SheetRequest(kind: .shortcut, target: target, current: .keys("cmd+w")).initial == "cmd+w")
    #expect(SheetRequest(kind: .script, target: target, current: .run("say hi")).initial == "say hi")
    #expect(SheetRequest(kind: .script, target: target, current: .open("x.y")).initial == "")
}

@MainActor @Test func theOpenSheetSaysWhatItOpens() {
    #expect(OpenSheet.title == "Open")
    #expect(OpenSheet.caption.hasSuffix(".") && OpenSheet.invalid.hasSuffix("."))
    #expect(ActionButton.tooltip(for: .open("com.apple.Notes")) == "Opens com.apple.Notes")
}

@Test func chooseWritesAnAppByBundleIDAndAFileByPath() throws {
    let home = FileManager.default.homeDirectoryForCurrentUser
    #expect(OpenSheet.spec(for: home.appending(path: "Documents/Report.pdf")) == "~/Documents/Report.pdf")
    #expect(OpenSheet.spec(for: URL(fileURLWithPath: "/tmp")) == "/tmp")
    // An app bundle: its bundle ID, read from its Info.plist.
    let app = FileManager.default.temporaryDirectory.appending(path: "OpenSheetTests-\(UUID().uuidString)/Fake.app")
    try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
    let plist: [String: Any] = ["CFBundleIdentifier": "com.example.Fake", "CFBundlePackageType": "APPL"]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        .write(to: app.appending(path: "Contents/Info.plist"))
    #expect(OpenSheet.spec(for: app) == "com.example.Fake")
}
