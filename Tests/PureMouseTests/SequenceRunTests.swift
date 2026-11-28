import Foundation
import HIDPP
import HIDPPTesting
import PureMouseKit
import Testing
@testable import puremouse

/// Sequence (#162): a run performs its steps in order, each wait is one deadline, a run lasts at
/// most `ActionSequence.runLimit`, a second press while one runs is ignored, and whatever drops
/// the presses stops it with nothing kept.
@Suite(.quietLog) @MainActor
struct SequenceRunTests {
    static let back: UInt16 = 0x53
    static let forward: UInt16 = 0x56

    /// The recorder is returned so the test keeps it alive: the session's environment holds it
    /// unowned.
    private func session(_ json: String, clock: HandClock? = nil,
                         _ fake: FakeDevice = .mxMaster3S) async throws -> (SessionHarness, TriggerRecorder) {
        let recorder = TriggerRecorder()
        var environment = recorder.environment
        if let clock { environment.now = { clock.now } }
        let h = try await SessionHarness(fake, config: SessionHarness.config(json), environment: environment)
        try await h.session.apply()
        return (h, recorder)
    }

    private static let copyThenPlay = #"""
        {"buttons": {"back": {"sequence": ["mute", {"wait": 200}, {"keys": "cmd+c"}, {"wait": 0}, "playPause"]}}}
        """#

    @Test func theStepsGoInOrderAndEachWaitIsOneDeadline() async throws {
        let (h, r) = try await session(Self.copyThenPlay)
        defer { h.close() }
        await h.press(Self.back)
        #expect(r.performed == [.mute])
        #expect(r.deadlines.pending.map(\.delay) == [.milliseconds(200)])
        r.deadlines.fire()
        // A wait of 0 arms nothing: the next step goes at once.
        #expect(r.performed == [.mute, .keys(Keystroke("cmd+c")!), .playPause])
        #expect(r.deadlines.armed.count == 1 && r.deadlines.pending.isEmpty)
        await h.release()
        // Nothing is kept once the run ends.
        #expect(h.session.sequences.isEmpty)
    }

    @Test func aRunGoesOnAfterItsButtonIsLetGo() async throws {
        let (h, r) = try await session(Self.copyThenPlay)
        defer { h.close() }
        await h.press(Self.back)
        await h.release()
        r.deadlines.fire()
        #expect(r.performed.count == 3 && h.session.sequences.isEmpty)
    }

    @Test func aSecondPressWhileItRunsIsIgnored() async throws {
        let (h, r) = try await session(#"{"buttons": {"back": {"sequence": ["mute", {"wait": 500}, "playPause"]}}}"#)
        defer { h.close() }
        await h.press(Self.back)
        await h.release()
        await h.press(Self.back)
        await h.release()
        #expect(r.performed == [.mute] && r.deadlines.pending.count == 1)
        r.deadlines.fire()
        #expect(r.performed == [.mute, .playPause] && h.session.sequences.isEmpty)
        // Once it has ended, a press starts it again.
        await h.press(Self.back)
        #expect(r.performed == [.mute, .playPause, .mute])
        await h.release()
    }

    @Test func eachControlRunsItsOwn() async throws {
        let (h, r) = try await session(#"""
            {"buttons": {"back": {"sequence": ["mute", {"wait": 500}, "playPause"]},
                         "forward": {"sequence": ["nextTrack", {"wait": 300}, "previousTrack"]}}}
            """#)
        defer { h.close() }
        await h.press(Self.back)
        await h.release()
        await h.press(Self.forward)
        await h.release()
        #expect(r.performed == [.mute, .nextTrack])
        #expect(r.deadlines.pending.map(\.delay) == [.milliseconds(500), .milliseconds(300)])
        r.deadlines.fire()
        r.deadlines.fire()
        #expect(r.performed == [.mute, .nextTrack, .playPause, .previousTrack])
        #expect(h.session.sequences.isEmpty)
    }

    @Test func aTriggerOtherThanTheClickRunsOne() async throws {
        let (h, r) = try await session(#"""
            {"holdMs": 400, "buttons": {"back": {"click": "navigateBack", "hold": {"sequence": ["mute", {"wait": 100}, "playPause"]}}}}
            """#)
        defer { h.close() }
        await h.press(Self.back)
        r.deadlines.fire()  // the hold
        #expect(r.performed == [.mute])
        await h.release()
        r.deadlines.fire()  // the wait
        #expect(r.performed == [.mute, .playPause] && h.session.sequences.isEmpty)
    }

    // MARK: The limit

    @Test func aStepPastTheLimitIsLeftUndone() async throws {
        let clock = HandClock()
        let (h, r) = try await session(#"{"buttons": {"back": {"sequence": ["mute", {"wait": 2000}, "playPause"]}}}"#,
                                       clock: clock)
        defer { h.close() }
        await h.press(Self.back)
        await h.release()
        clock.now += .seconds(10)
        r.deadlines.fire()
        #expect(r.performed == [.mute])
        #expect(h.session.sequences.isEmpty && r.deadlines.pending.isEmpty)
    }

    @Test func aWaitThatWouldEndPastTheLimitEndsTheRun() async throws {
        let clock = HandClock()
        let (h, r) = try await session(#"""
            {"buttons": {"back": {"sequence": ["mute", {"wait": 2000}, "playPause", {"wait": 2000}, "nextTrack"]}}}
            """#, clock: clock)
        defer { h.close() }
        await h.press(Self.back)
        await h.release()
        clock.now += .seconds(9)
        r.deadlines.fire()
        // 9 s in, the step still goes; the next wait would end at 11 s, so nothing more is armed.
        #expect(r.performed == [.mute, .playPause])
        #expect(r.deadlines.armed.count == 1 && h.session.sequences.isEmpty)
    }

    // MARK: Stopping

    private static let long = #"{"buttons": {"back": {"sequence": ["mute", {"wait": 2000}, "playPause"]}}}"#

    /// Starts `long` and checks it is waiting.
    private func started() async throws -> (SessionHarness, TriggerRecorder) {
        try await started(.mxMaster3S)
    }

    private func started(_ fake: FakeDevice) async throws -> (SessionHarness, TriggerRecorder) {
        let (h, r) = try await session(Self.long, fake)
        await h.press(Self.back)
        await h.release()
        #expect(r.performed == [.mute] && r.deadlines.pending.count == 1 && h.session.sequences.count == 1)
        return (h, r)
    }

    /// The run is gone, its wait cancelled, and the wait firing late anyway does nothing.
    private func expectStopped(_ h: SessionHarness, _ r: TriggerRecorder) {
        #expect(h.session.sequences.isEmpty && r.deadlines.pending.isEmpty)
        r.deadlines.armed.last?.fire()
        #expect(r.performed == [.mute])
    }

    @Test func aReloadStopsIt() async throws {
        let (h, r) = try await started()
        defer { h.close() }
        h.session.close()
        expectStopped(h, r)
    }

    @Test func pauseAndQuitStopIt() async throws {
        let (h, r) = try await started()
        defer { h.close() }
        await h.session.restore()
        expectStopped(h, r)
    }

    @Test func aDisconnectStopsIt() async throws {
        let fake = FakeDevice.mxMaster3S
        fake.onReceiver(slot: 1)
        let (h, r) = try await started(fake)
        defer { h.close() }
        h.session.handle(Report(reportID: .short, deviceIndex: h.device.index,
            featureIndex: 0x41, function: 0, softwareID: 0, params: [0x40]))
        expectStopped(h, r)
    }

    @Test func aHandOffStopsIt() async throws {
        let (h, r) = try await started()
        defer { h.close() }
        h.session.setAway(true)
        await h.settle()
        expectStopped(h, r)
    }

    @Test func aStoppedRunCanStartAgain() async throws {
        let (h, r) = try await started()
        defer { h.close() }
        h.session.dropHeld()
        await h.press(Self.back)
        await h.release()
        #expect(r.performed == [.mute, .mute] && h.session.sequences.count == 1)
    }

    @Test func switchToComputerAsTheLastStepSwitchesOnceAndEndsTheRun() async throws {
        let fake = FakeDevice.mxMaster3S
        fake.hosts = ["Studio", "MacBook Air", nil]
        fake.currentHost = 0
        let (h, r) = try await session(#"{"buttons": {"back": {"sequence": ["mute", {"wait": 100}, {"switchComputer": 2}]}}}"#,
                                       fake)
        defer { h.close() }
        await h.press(Self.back)
        await h.release()
        r.deadlines.fire()
        await h.settle()
        #expect(h.fake.requests(feature: 0x1814, function: 1).count == 1 && h.fake.currentHost == 1)
        #expect(r.performed == [.mute] && h.session.sequences.isEmpty && r.deadlines.pending.isEmpty)
    }

    // MARK: Permissions

    @Test func aSequenceNeedsAccessibilityWhenAStepPostsEvents() {
        let quiet = Action.sequence(ActionSequence(steps: [.action(.run("true")), .wait(100), .action(.open(.app("com.apple.Notes")))]))
        let typing = Action.sequence(ActionSequence(steps: [.action(.run("true")), .action(.insertText("Hi"))]))
        #expect(!quiet.postsEvents && typing.postsEvents)
        #expect(Config.Binding.action(quiet).isPerformable(canPostEvents: false))
        #expect(!Config.Binding.action(typing).isPerformable(canPostEvents: false))
        #expect(quiet.actsOnDevice)
    }
}
