import HIDPP
import HIDPPTesting
import PureMouseKit
import Testing
@testable import puremouse

/// Hold and Scroll (#161) on the M750's notched wheel (0x2130): a held button claims the wheel.
@Suite(.quietLog) @MainActor
struct HoldScrollSessionTests {
    static let back: UInt16 = 0x53

    /// Records both what is performed and what is scrolled, with smoothing off so a notch posts at once.
    @MainActor
    final class Recorder {
        let triggers = TriggerRecorder()
        let scrolls = ScrollRecorder()

        var environment: SessionEnvironment {
            var environment = triggers.environment
            environment.frameClock = { self.scrolls.frames }
            environment.postScroll = { [unowned self] in scrolls.record($0, $1) }
            environment.naturalScrolling = { true }
            return environment
        }
    }

    private func session(_ buttons: String, smooth: String = #"{"smoothingMs": 0, "acceleration": 0}"#) async throws
        -> (SessionHarness, Recorder) {
        let recorder = Recorder()
        let json = #"{"smoothScroll": \#(smooth), "buttons": \#(buttons)}"#
        let h = try await SessionHarness(.m750, config: SessionHarness.config(json), environment: recorder.environment)
        try await h.session.apply()
        return (h, recorder)
    }

    private func notch(_ h: SessionHarness, _ count: Int8) {
        h.fake.emit(0x2130, params: [UInt8(bitPattern: count)])
    }

    @Test func turningTheWheelWhileHeldPerformsThePairAndTheReleaseDoesNotClick() async throws {
        let (h, r) = try await session(#"{"back": {"click": "navigateBack", "scroll": "volume"}}"#)
        defer { h.close() }
        await h.press(Self.back)
        notch(h, 1)
        #expect(r.triggers.acted == [.volumeUp])
        notch(h, -1)
        #expect(r.triggers.acted == [.volumeUp, .volumeDown])
        await h.release()
        #expect(r.triggers.acted == [.volumeUp, .volumeDown], "the wheel claimed the press")
        #expect(r.scrolls.posts.isEmpty, "a held button's wheel does not scroll")
    }

    @Test func aReleaseWithoutTurningClicks() async throws {
        let (h, r) = try await session(#"{"back": {"click": "navigateBack", "scroll": "volume"}}"#)
        defer { h.close() }
        await h.press(Self.back)
        await h.release()
        #expect(r.triggers.acted == [.navigateBack])
        #expect(r.triggers.deadlines.pending.isEmpty && h.session.presses.isEmpty && h.session.scrollHold == nil)
    }

    @Test func theWheelScrollsAsUsualOnceTheButtonIsLetGo() async throws {
        let (h, r) = try await session(#"{"back": {"scroll": "volume"}}"#)
        defer { h.close() }
        await h.press(Self.back)
        notch(h, 2)
        await h.release()
        #expect(r.triggers.acted == [.volumeUp, .volumeUp], "media keys are not paced: one per notch")
        notch(h, 1)
        #expect(r.scrolls.dy == ScrollRecorder.upwardNotch && r.triggers.acted.count == 2)
    }

    @Test func spacesArePacedAsOnTheThumbWheel() async throws {
        let (h, r) = try await session(#"{"back": {"scroll": "spaces"}}"#)
        defer { h.close() }
        await h.press(Self.back)
        notch(h, 3)
        #expect(r.triggers.acted == [.spaceLeft], "one report switches once")
        notch(h, -1)
        #expect(r.triggers.acted == [.spaceLeft], "a turn back at once waits for the animation")
    }

    @Test func upAndDownCanBeAnyActions() async throws {
        let (h, r) = try await session(#"{"back": {"scroll": {"up": "missionControl"}}}"#)
        defer { h.close() }
        await h.press(Self.back)
        notch(h, -1)  // down is unset: nothing, and it does not hold up's pacing back
        notch(h, 1)
        await h.release()
        #expect(r.triggers.acted == [.missionControl])
    }

    @Test func sidewaysScrollsHorizontally() async throws {
        let (h, r) = try await session(#"{"back": {"scroll": "sideways"}}"#)
        defer { h.close() }
        await h.press(Self.back)
        notch(h, 1)
        #expect(r.scrolls.dx == ScrollRecorder.upwardNotch && r.scrolls.dy == 0)
        #expect(r.triggers.acted.isEmpty)
    }

    @Test func slowScrollsAThirdAsFar() async throws {
        let (h, r) = try await session(#"{"back": {"scroll": "slow"}}"#)
        defer { h.close() }
        await h.press(Self.back)
        notch(h, 3)
        // Three notches at a third of the distance: one notch's, give or take the rounding pixel.
        #expect(abs(r.scrolls.dy - ScrollRecorder.upwardNotch) <= 1 && r.scrolls.dx == 0)
    }

    @Test func holdAndScrollTakesTheWheelOverWithoutSmoothScrolling() async throws {
        let (h, r) = try await session(#"{"back": {"scroll": "zoom"}}"#, smooth: #"{"enabled": false}"#)
        defer { h.close() }
        #expect(h.fake.lowResWheelDiverted && h.session.wheelsMayBeDiverted)
        await h.press(Self.back)
        notch(h, 1)
        #expect(r.triggers.acted == [.zoomIn])
        await h.release()
        // Not held, the wheel scrolls through PureMouse, unsmoothed as configured.
        notch(h, 1)
        #expect(r.scrolls.posts.count == 1)
    }

    @Test func withoutHoldAndScrollOrSmoothScrollingTheWheelStaysNative() async throws {
        let (h, _) = try await session(#"{"back": {"click": "navigateBack", "hold": "mute"}}"#, smooth: #"{"enabled": false}"#)
        defer { h.close() }
        #expect(!h.fake.lowResWheelDiverted)
    }

    @Test func droppingTheHeldButtonsEndsTheHold() async throws {
        let (h, r) = try await session(#"{"back": {"scroll": "volume"}}"#)
        defer { h.close() }
        await h.press(Self.back)
        h.session.dropHeld()
        #expect(h.session.scrollHold == nil)
        notch(h, 1)
        #expect(r.triggers.acted.isEmpty && r.scrolls.posts.count == 1)
    }
}
