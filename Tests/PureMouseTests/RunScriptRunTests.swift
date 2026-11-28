import Foundation
import PureMouseKit
import Testing
@testable import puremouse

/// `applescript` actions (#162, Run Script): the arguments osascript is given, the one line a
/// failure logs, and real runs of `/usr/bin/osascript` that need no permission.
@Suite struct RunScriptRunTests {
    /// What `startAppleScript` reported, waited for at most 20 s.
    final class Outcome: @unchecked Sendable {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var line: String?

        func finish(_ line: String?) {
            lock.withLock { self.line = line }
            done.signal()
        }

        /// The line, or nil inside `.some` for a clean run; nil when the run never finished.
        func wait() -> String?? {
            guard done.wait(timeout: .now() + 20) == .success else { return nil }
            return .some(lock.withLock { line })
        }
    }

    func run(_ source: String) -> String?? {
        let outcome = Outcome()
        SystemActions.startAppleScript(source) { outcome.finish($0) }
        return outcome.wait()
    }

    @Test func theSourceIsOneScriptArgument() {
        #expect(SystemActions.appleScriptArguments(for: "beep") == ["-e", "beep"])
        #expect(SystemActions.appleScriptArguments(for: "tell application \"Finder\"\nactivate\nend tell")
            == ["-e", "tell application \"Finder\"\nactivate\nend tell"])
        // A comment first is still -e's value, not an option.
        #expect(SystemActions.appleScriptArguments(for: "-- note\nbeep") == ["-e", "-- note\nbeep"])
    }

    @Test func aFailureIsOneLineNamingTheScript() {
        #expect(SystemActions.appleScriptMessage("beep", status: 0, reason: .exit, errors: "") == nil)
        #expect(SystemActions.appleScriptMessage("beep", status: 1, reason: .exit, errors: "0:4: syntax error: … (-2741)")
            == #"applescript "beep" exited 1"#)
        #expect(SystemActions.appleScriptMessage("tell app \"A\"\nquit\nend tell", status: 9, reason: .uncaughtSignal, errors: "")
            == #"applescript "tell app "A" quit end tell" ended by signal 9"#)
    }

    @Test func aRefusedAutomationIsNamed() {
        for code in ["-1743", "-1744"] {
            let errors = "12:40: execution error: Not authorised to send Apple events to Music. (\(code))\n"
            #expect(SystemActions.appleScriptMessage("tell application \"Music\" to playpause", status: 1, reason: .exit,
                                                     errors: errors)
                == #"applescript "tell application "Music" to playpause" exited 1: not allowed to control another app (Privacy & Security › Automation)"#)
        }
        // The error's own words never reach the log.
        let line = SystemActions.appleScriptMessage("x", status: 1, reason: .exit, errors: "error \"secret\" (-1743)")
        #expect(line?.contains("secret") == false)
    }

    @Test func onlyTheEndOfStderrIsKept() {
        let errors = ScriptErrors()
        errors.append(Data(String(repeating: "x", count: 10_000).utf8))
        errors.append(Data(" (-1743)\n".utf8))
        #expect(errors.text.utf8.count == ScriptErrors.kept && errors.text.hasSuffix(" (-1743)\n"))
    }

    @Test func needsNoPermissionToPostEvents() {
        let script = Action.appleScript("beep")
        #expect(!script.postsEvents)
        #expect(Config.Binding.action(script).isPerformable(canPostEvents: false))
    }

    // MARK: osascript itself

    @Test func aScriptThatSucceedsLogsNothing() {
        #expect(run("set total to 1 + 1\nreturn total") == .some(nil))
        #expect(run("-- a comment first\nreturn \"done\"") == .some(nil))
    }

    @Test func aScriptThatFailsLogsOneLine() {
        #expect(run("error \"something went wrong\"") == .some(#"applescript "error "something went wrong"" exited 1"#))
    }

    @Test func aRefusalFromOsascriptIsNamed() {
        // The error number macOS gives a script it does not let control an app, raised by hand.
        #expect(run("error number -1743") == .some(
            #"applescript "error number -1743" exited 1: not allowed to control another app (Privacy & Security › Automation)"#))
    }

    @Test func aScriptThatLogsALotStillFinishes() {
        // Far more than a pipe holds: stderr is drained while the script runs.
        let source = "repeat 4000 times\nlog \"" + String(repeating: "x", count: 40) + "\"\nend repeat\nerror number -1743"
        let line = run(source)
        #expect(line??.hasSuffix("(Privacy & Security › Automation)") == true, "\(String(describing: line))")
    }
}
