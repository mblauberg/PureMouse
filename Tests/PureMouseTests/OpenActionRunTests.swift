import Foundation
import PureMouseKit
import Testing
@testable import puremouse

/// `open` actions (#162): the arguments `/usr/bin/open` is given, and how a failure is logged.
@Suite struct OpenActionRunTests {
    @Test func eachTargetIsOneArgumentOrBundleID() {
        #expect(SystemActions.openArguments(for: .address("https://example.com/a b")) == ["https://example.com/a b"])
        #expect(SystemActions.openArguments(for: .path("/Applications/Safari.app")) == ["/Applications/Safari.app"])
        #expect(SystemActions.openArguments(for: .path("~/Downloads")) == [NSHomeDirectory() + "/Downloads"])
        #expect(SystemActions.openArguments(for: .app("com.apple.Notes")) == ["-b", "com.apple.Notes"])
    }

    @Test func noArgumentReadsAsAnOption() throws {
        for spec in ["~", "~/-n", "/-a", "https://-x", "com.apple.Notes"] {
            let target = try #require(OpenTarget(spec))
            let arguments = SystemActions.openArguments(for: target)
            #expect(!(arguments.last ?? "").hasPrefix("-"), "\(spec)")
        }
    }

    @Test func aFailureIsOneLineNamingWhatWasOpened() {
        #expect(SystemActions.exitMessage("com.apple.Nope", status: 0, reason: .exit, verb: "open") == nil)
        #expect(SystemActions.exitMessage("com.apple.Nope", status: 1, reason: .exit, verb: "open")
            == #"open "com.apple.Nope" exited 1"#)
    }

    @Test func needsNoPermissionToPostEvents() {
        let open = Action.open(.app("com.apple.Notes"))
        #expect(!open.postsEvents)
        #expect(Config.Binding.action(open).isPerformable(canPostEvents: false))
    }
}
