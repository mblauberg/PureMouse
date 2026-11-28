import Foundation
import PureMouseKit
import Testing
@testable import puremouse

/// `runShortcut` actions (#162): the arguments `/usr/bin/shortcuts` is given, and how a failure is logged.
@Suite struct RunShortcutRunTests {
    @Test func theNameIsOneArgument() {
        #expect(SystemActions.shortcutArguments(for: "Start Focus") == ["run", "Start Focus"])
        #expect(SystemActions.shortcutArguments(for: "a; rm -rf ~") == ["run", "a; rm -rf ~"])
    }

    @Test func aNameLikeAnOptionComesAfterTheTerminator() {
        #expect(SystemActions.shortcutArguments(for: "-h") == ["run", "--", "-h"])
        #expect(SystemActions.shortcutArguments(for: "--input-path") == ["run", "--", "--input-path"])
    }

    @Test func aFailureIsOneLineNamingTheShortcut() {
        #expect(SystemActions.exitMessage("Start Focus", status: 0, reason: .exit, verb: "runShortcut") == nil)
        #expect(SystemActions.exitMessage("Start Focus", status: 1, reason: .exit, verb: "runShortcut")
            == #"runShortcut "Start Focus" exited 1"#)
    }

    @Test func needsNoPermissionToPostEvents() {
        let run = Action.runShortcut("Start Focus")
        #expect(!run.postsEvents)
        #expect(Config.Binding.action(run).isPerformable(canPostEvents: false))
    }
}
