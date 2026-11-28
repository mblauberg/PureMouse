import Foundation
import PureMouseAppSupport
import PureMouseKit
import Testing
@testable import PureMouseSettingsUI

// Run Script… (#162): one picker entry for AppleScript and Shell, the editor it opens, which mode
// it opens in, and what Save writes. It replaces Run Command…, whose `run` bindings are its Shell.

@MainActor @Test func runScriptTakesRunCommandsPlaceInTheCustomSection() {
    let custom = PickerEntry.all(allowsDefault: true, allowsGesture: true).filter { $0.group == "Custom" }
    #expect(custom.map(\.id).prefix(2) == ["keys", "applescript"])
    let entry = custom.first { $0.id == "applescript" }
    #expect(entry?.label == "Run Script…" && entry?.kind == .editor(.script))
    // No separate Run Command… entry: a shell command is the same entry's.
    #expect(!custom.contains { $0.label.contains("Command") })
    #expect(custom.filter { $0.matches(.run("open -a Safari")) }.map(\.id) == ["applescript"])
    #expect(entry?.matches(.appleScript("beep")) == true)
    #expect(entry?.matches(.insertText("beep")) == false)
}

@MainActor @Test func theEditorStartsFromEitherForm() {
    let target = BindingTarget(button: "back")
    let shell = SheetRequest(kind: .script, target: target, current: .run("open -a Safari"))
    #expect(shell.initial == "open -a Safari" && ScriptSheet.Language(shell.current) == .shell)
    let script = SheetRequest(kind: .script, target: target, current: .appleScript("beep"))
    #expect(script.initial == "beep" && ScriptSheet.Language(script.current) == .appleScript)
    // Anything else opens empty, on AppleScript.
    let other = SheetRequest(kind: .script, target: target, current: .keys("cmd+w"))
    #expect(other.initial == "" && ScriptSheet.Language(other.current) == nil)
    #expect(SheetRequest(kind: .script, target: target, initial: "beep").current == .standard)
}

@MainActor @Test func aShellBindingSavesBackAsItWas() {
    // Acceptance 4 (#162): opened in Shell and saved unchanged, a `run` binding is the same `run`.
    let command = "open -a Safari"
    let request = SheetRequest(kind: .script, target: BindingTarget(button: "back"), current: .run(command))
    let language = ScriptSheet.Language(request.current) ?? .appleScript
    let saved = language.action(ScriptSheet.trimmed(request.initial))
    #expect(saved == .run(command))
    #expect(saved.json as? [String: String] == ["run": command])
    #expect(ScriptSheet.Language.appleScript.action("beep") == .appleScript("beep"))
}

@MainActor @Test func theScriptSheetSaysWhatItRuns() {
    #expect(ScriptSheet.title == "Run Script" && SheetRequest.Kind.script.entryLabel == "Run Script…")
    #expect(ScriptSheet.Language.allCases.map(\.title) == ["AppleScript", "Shell"])
    // The field and the switch share the sheet, so the field is never named after a segment.
    #expect(ScriptSheet.Language.allCases.map(\.fieldLabel) == ["Script", "Command"])
    let titles = Set(ScriptSheet.Language.allCases.map(\.title))
    #expect(ScriptSheet.Language.allCases.allSatisfy { !titles.contains($0.fieldLabel) })
    #expect(ScriptSheet.appleScriptCaption == "macOS asks before a script controls another app. Output isn't shown.")
    #expect(ScriptSheet.shellCaption == "Runs as your user account. Output isn't shown.")
    #expect(ScriptSheet.tooLong == "Use 4096 characters or fewer.")
    #expect(ActionButton.tooltip(for: .appleScript("tell application \"Finder\"\n\tactivate\nend tell"))
        == "Runs: tell application \"Finder\" activate end tell")
    #expect(ActionButton.tooltip(for: .run("open -a Safari")) == "Runs: open -a Safari")
}

@MainActor @Test func itSavesOnlySomethingToRunAndCapsOnlyAppleScript() {
    for language in ScriptSheet.Language.allCases {
        #expect(!ScriptSheet.isValid("", in: language))
        #expect(!ScriptSheet.isValid(" \n\t", in: language))
        #expect(ScriptSheet.isValid("beep", in: language))
    }
    let atCap = String(repeating: "a", count: PureMouseKit.Action.scriptLimit)
    #expect(ScriptSheet.isValid(atCap, in: .appleScript))
    // The spaces around it are not saved, so they do not count.
    #expect(ScriptSheet.isValid("\n" + atCap + "\n", in: .appleScript))
    #expect(!ScriptSheet.isValid(atCap + "a", in: .appleScript) && ScriptSheet.isTooLong(atCap + "a", in: .appleScript))
    // A shell command has no cap, as `run` never had.
    #expect(ScriptSheet.isValid(atCap + "a", in: .shell) && !ScriptSheet.isTooLong(atCap + "a", in: .shell))
    #expect(ScriptSheet.trimmed("  beep\n") == "beep")
}
