import CoreGraphics
import HIDPP
import HIDPPTesting
import PureMouseKit
import Testing
@testable import puremouse

/// Modifier Keys (#161) on the M750's notched wheel (0x2130): the key held alone when the wheel
/// turns picks what the wheel does.
@Suite(.quietLog) @MainActor
struct ModifierKeysSessionTests {
    static let back: UInt16 = 0x53

    @MainActor
    final class Recorder {
        let triggers = TriggerRecorder()
        let scrolls = ScrollRecorder()
        var key: Config.Modifiers.Key?
        var app: String?
        /// How many times the app under the pointer was asked for.
        var lookups = 0
        /// The session's clock when set; the real one otherwise.
        var now: ContinuousClock.Instant?

        var environment: SessionEnvironment {
            var environment = triggers.environment
            environment.frameClock = { self.scrolls.frames }
            environment.postScroll = { [unowned self] in scrolls.record($0, $1) }
            environment.naturalScrolling = { true }
            environment.heldModifier = { [unowned self] in key }
            environment.appUnderPointer = { [unowned self] in
                lookups += 1
                return app
            }
            environment.now = { [unowned self] in now ?? .now }
            return environment
        }
    }

    private func session(_ json: String) async throws -> (SessionHarness, Recorder) {
        let recorder = Recorder()
        let h = try await SessionHarness(.m750, config: SessionHarness.config(json), environment: recorder.environment)
        try await h.session.apply()
        return (h, recorder)
    }

    private static let unsmoothed = #""smoothScroll": {"smoothingMs": 0, "acceleration": 0}"#

    private func notch(_ h: SessionHarness, _ count: Int8) {
        h.fake.emit(0x2130, params: [UInt8(bitPattern: count)])
    }

    @Test func aKeyIsReadAloneAndCapsLockIsNotOne() {
        #expect(ModifierKeys.held([]) == nil)
        #expect(ModifierKeys.held(.maskAlternate) == .option)
        #expect(ModifierKeys.held([.maskCommand, .maskAlphaShift]) == .command)
        #expect(ModifierKeys.held([.maskShift, .maskAlternate]) == nil, "Shift with Option is neither")
        #expect(ModifierKeys.held([.maskControl, .maskSecondaryFn]) == .control)
        for key in Config.Modifiers.Key.allCases {
            #expect(ModifierKeys.held(ModifierKeys.mask(key)) == key)
        }
    }

    @Test func withNothingConfiguredShiftScrollsSidewaysAndTheOthersNormally() async throws {
        let (h, r) = try await session("{\(Self.unsmoothed)}")
        defer { h.close() }
        r.key = .shift
        notch(h, 1)
        #expect(r.scrolls.dx == ScrollRecorder.upwardNotch && r.scrolls.dy == 0)
        r.key = .option
        notch(h, 1)
        #expect(r.scrolls.dy == ScrollRecorder.upwardNotch && r.triggers.acted.isEmpty)
    }

    @Test func optionScrollsSlowly() async throws {
        let (h, r) = try await session(#"{\#(Self.unsmoothed), "modifiers": {"option": {"scroll": "slow"}}}"#)
        defer { h.close() }
        r.key = .option
        notch(h, 3)
        #expect(abs(r.scrolls.dy - ScrollRecorder.upwardNotch) <= 1 && r.scrolls.dx == 0)
    }

    @Test func commandZoomsOneStepANotchWithoutScrolling() async throws {
        let (h, r) = try await session(#"{\#(Self.unsmoothed), "modifiers": {"command": {"scroll": "zoom"}}}"#)
        defer { h.close() }
        r.key = .command
        notch(h, 1)
        #expect(r.triggers.acted == [.zoomIn])
        r.key = nil
        notch(h, 1)
        #expect(r.triggers.acted == [.zoomIn] && r.scrolls.dy == ScrollRecorder.upwardNotch)
    }

    @Test func noneTurnsShiftsBuiltInEntryOff() async throws {
        let (h, r) = try await session(#"{\#(Self.unsmoothed), "modifiers": {"shift": {"scroll": "none"}}}"#)
        defer { h.close() }
        r.key = .shift
        notch(h, 1)
        #expect(r.scrolls.dy == ScrollRecorder.upwardNotch && r.scrolls.dx == 0)
    }

    @Test func aHeldButtonsScrollComesFirst() async throws {
        let (h, r) = try await session(#"""
            {\#(Self.unsmoothed), "buttons": {"back": {"scroll": "volume"}},
             "modifiers": {"command": {"scroll": "zoom"}}}
            """#)
        defer { h.close() }
        r.key = .command
        await h.press(Self.back)
        notch(h, 1)
        await h.release()
        #expect(r.triggers.acted == [.volumeUp])
    }

    @Test func aPairKeepsItsPacingWhileTheKeyIsHeld() async throws {
        let (h, r) = try await session(#"{\#(Self.unsmoothed), "modifiers": {"control": {"scroll": "spaces"}}}"#)
        defer { h.close() }
        r.key = .control
        notch(h, 1)
        notch(h, 1)
        #expect(r.triggers.acted == [.spaceLeft], "a second switch at once waits for the animation")
        #expect(h.session.modifierStepper?.key == .control)
        r.key = nil
        notch(h, 1)
        #expect(h.session.modifierStepper == nil)
    }

    @Test func anAppSetsItsOwnPerKey() async throws {
        let (h, r) = try await session(#"""
            {\#(Self.unsmoothed), "modifiers": {"option": {"scroll": "slow"}},
             "apps": {"com.apple.Safari": {"modifiers": {"option": {"scroll": "tabs"}}},
                      "com.valvesoftware.dota2": {"enabled": false}}}
            """#)
        defer { h.close() }
        r.key = .option
        r.app = "com.apple.Safari"
        notch(h, -1)
        #expect(r.triggers.acted == [.nextTab] && r.scrolls.posts.isEmpty)
        r.app = "com.valvesoftware.dota2"
        r.key = .shift
        notch(h, 1)
        #expect(r.scrolls.dy == ScrollRecorder.upwardNotch && r.scrolls.dx == 0, "an app that is off scrolls as macOS does")
    }

    @Test func theAppIsLookedUpOncePerMovement() async throws {
        // Finding the app under the pointer asks the window server, so a movement keeps the app
        // it began over until the wheel rests for the thumb wheel's gap.
        let (h, r) = try await session(#"""
            {\#(Self.unsmoothed), "modifiers": {"option": {"scroll": "slow"}},
             "apps": {"com.apple.Safari": {"modifiers": {"option": {"scroll": "tabs"}}}}}
            """#)
        defer { h.close() }
        let start = ContinuousClock.now
        r.now = start
        r.key = .option
        r.app = "com.apple.Safari"
        notch(h, -1)
        let first = r.lookups
        #expect(first > 0 && r.triggers.acted == [.nextTab])
        notch(h, -1)
        r.app = "com.apple.Notes"
        notch(h, -1)
        #expect(r.lookups == first, "the same movement")
        #expect(r.scrolls.posts.isEmpty, "still Safari's tabs, not Slow everywhere else")
        r.now = start + Session.thumbGap
        notch(h, 3)  // Slow takes three notches to one
        #expect(r.lookups > first && !r.scrolls.posts.isEmpty, "a new movement over Notes scrolls slowly")
    }

    @Test func aConfiguredKeyTakesTheWheelOverWithoutSmoothScrolling() async throws {
        let (h, r) = try await session(#"{"smoothScroll": {"enabled": false}, "modifiers": {"command": {"scroll": "zoom"}}}"#)
        defer { h.close() }
        #expect(h.fake.lowResWheelDiverted)
        r.key = .command
        notch(h, -1)
        #expect(r.triggers.acted == [.zoomOut])
    }

    @Test func theBuiltInShiftEntryAloneLeavesTheWheelNative() async throws {
        let (h, _) = try await session(#"{"smoothScroll": {"enabled": false}}"#)
        defer { h.close() }
        #expect(!h.fake.lowResWheelDiverted)
        let (off, _) = try await session(#"{"smoothScroll": {"enabled": false}, "modifiers": {"shift": {"scroll": "none"}}}"#)
        defer { off.close() }
        #expect(!off.fake.lowResWheelDiverted)
    }
}
