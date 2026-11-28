import HIDPP
import HIDPPTesting
import PureMouseKit
import Testing
@testable import puremouse

/// Switch to Computer N (#163): one change-host command (0x1814 function 1) to the mouse pressed,
/// nothing stored on it, and nothing at all to a mouse without Easy-Switch.
@Suite(.quietLog) @MainActor
struct SwitchComputerSessionTests {
    static let back: UInt16 = 0x53
    static let forward: UInt16 = 0x56

    private static func withHosts(_ fake: FakeDevice) -> FakeDevice {
        fake.hosts = ["Studio", "MacBook Air", nil]
        fake.currentHost = 0
        return fake
    }

    private func session(_ json: String, _ fake: FakeDevice = withHosts(.mxMaster3S),
                         configure: Bool = false) async throws -> (SessionHarness, TriggerRecorder) {
        let recorder = TriggerRecorder()
        let h = try await SessionHarness(fake, config: SessionHarness.config(json), environment: recorder.environment)
        if configure {
            h.session.configure()
            try await eventually { h.session.status.hosts != nil && !h.session.isConfiguring }
        } else {
            try await h.session.apply()
        }
        h.fake.transport.sent.removeAll()
        return (h, recorder)
    }

    /// Every request since the test began is a read or a root lookup, but the switches.
    private func onlySwitchesBeyondReads(_ fake: FakeDevice) -> Bool {
        fake.transport.sent.allSatisfy { report in
            switch fake.feature(of: report) {
            case 0x0000: true
            case 0x1814: report.function == 0 || report.function == 1
            default: false
            }
        }
    }

    @Test func aClickSendsOneSwitchWithTheZeroBasedComputer() async throws {
        let (h, r) = try await session(#"{"buttons": {"back": {"switchComputer": 2}}}"#)
        defer { h.close() }
        await h.press(Self.back)
        await h.release()
        let sent = h.fake.requests(feature: 0x1814, function: 1)
        #expect(sent.count == 1 && sent.first?.params.first == 1)
        #expect(h.fake.currentHost == 1)
        // Nothing stored: the change-host command is the one write, and no 0x8100 or reporting
        // write goes with it.
        #expect(h.fake.hostWrites == sent)
        #expect(onlySwitchesBeyondReads(h.fake))
        #expect(r.performed.isEmpty)  // the session's, not SystemActions'
    }

    @Test func aHoldSwitchesToo() async throws {
        let (h, r) = try await session(#"""
            {"holdMs": 500, "buttons": {"forward": {"click": "navigateForward", "hold": {"switchComputer": 2}}}}
            """#)
        defer { h.close() }
        await h.press(Self.forward)
        r.deadlines.fire()
        await h.settle()
        await h.release()
        #expect(h.fake.requests(feature: 0x1814, function: 1).map { $0.params.first } == [1])
        #expect(r.performed.isEmpty)
    }

    @Test func manyAsksWhileOneIsQueuedSendOnce() async throws {
        // A thumb wheel's several steps, or a menu request with a press, all before the send.
        let (h, _) = try await session(SessionHarness.nothingJSON)
        defer { h.close() }
        for _ in 0..<3 { h.session.switchComputer(2) }
        await h.settle()
        #expect(h.fake.requests(feature: 0x1814, function: 1).count == 1)
        #expect(!h.session.switchingComputer)
    }

    @Test func theComputerItIsOnIsNothingToDo() async throws {
        for configure in [false, true] {  // the live read and the hosts already known
            let (h, _) = try await session(#"{"buttons": {"back": {"switchComputer": 1}}}"#, configure: configure)
            defer { h.close() }
            await h.press(Self.back)
            await h.release()
            #expect(h.fake.requests(feature: 0x1814, function: 1).isEmpty, "configure: \(configure)")
            #expect(h.fake.currentHost == 0)
        }
    }

    @Test func aComputerNotPairedOrPastTheMousesChannelsIsNotSent() async throws {
        let (h, _) = try await session(SessionHarness.nothingJSON, configure: true)
        defer { h.close() }
        h.session.switchComputer(3)  // the third slot has no computer paired
        await h.settle()
        h.fake.hosts = ["Studio", "MacBook Air"]
        h.session.switchComputer(3)  // a mouse with two channels
        await h.settle()
        #expect(h.fake.requests(feature: 0x1814, function: 1).isEmpty && h.fake.currentHost == 0)
    }

    @Test func heldButtonsAreLetGoBeforeTheSwitch() async throws {
        let (h, r) = try await session(#"{"buttons": {"forward": "middleClick", "back": {"switchComputer": 2}}}"#)
        defer { h.close() }
        await h.press(Self.forward)
        #expect(r.middle == [true])
        await h.press(Self.forward, Self.back)
        // The middle button's release would go to the other computer: it is let go here.
        #expect(r.middle == [true, false])
        #expect(h.session.presses.isEmpty)
        #expect(h.fake.requests(feature: 0x1814, function: 1).count == 1)
        await h.release()
        #expect(r.middle == [true, false])
    }

    @Test func aSwitchNotSentGivesBackWhatLettingGoTook() async throws {
        // The gesture button held with nothing to steer frees the pointer; the switch lets go of
        // it, and with nothing sent no reconnect re-applies its raw movement, so the session does.
        let (h, r) = try await session(#"""
            {"buttons": {"gesture": "mute", "back": {"switchComputer": 3}},
             "apps": {"com.example.x": {"buttons": {"gesture": {"click": "none", "up": "volumeUp"}}}}}
            """#, configure: true)
        defer { h.close() }
        await h.press(0xC3)
        #expect(h.session.pointerFree == [0xC3] && h.fake.control(0xC3)?.rawXY == false)
        await h.press(0xC3, Self.back)  // the third slot has no computer paired
        await h.settle()
        await h.session.diversion.drain()
        #expect(h.fake.requests(feature: 0x1814, function: 1).isEmpty)
        #expect(h.session.pointerFree.isEmpty && h.fake.control(0xC3)?.rawXY == true)
        await h.release()
        #expect(r.acted.isEmpty, "the gesture button was let go, so its release clicks nothing")
    }

    @Test func aMouseWithoutEasySwitchIsSentNothingAndItIsSaidOncePerSession() async throws {
        let log = CapturedLog()
        try await Log.$testOutput.withValue(.lines { log.append($0) }) {
            let config = try SessionHarness.config(#"{"buttons": {"back": {"switchComputer": 2}}}"#)
            let h = try await SessionHarness(.synthetic, config: config)
            defer { h.close() }
            try await h.session.apply()
            let replacement = h.replacement(config: config)
            defer { replacement.close() }
            h.fake.transport.sent.removeAll()
            for session in [h.session, h.session, replacement, replacement] {
                h.device.onEvent = { [weak session] in session?.handle($0) }
                h.fake.emit(0x1B04, params: [0, Self.back.lowByte])
                h.fake.emit(0x1B04, params: [0, 0])
                await session.deviceActions.drain()
            }
            // Reads, and the diversion that letting go of the held button took, given back.
            #expect(h.fake.transport.sent.allSatisfy { [0x0000, 0x1B04].contains(h.fake.feature(of: $0)) })
            #expect(h.fake.hostWrites.isEmpty)
        }
        let lines = log.lines.filter { $0.message.contains("switchComputer needs Easy-Switch") }
        #expect(lines.count == 2 && lines.allSatisfy { $0.level == "info" })
    }

    // MARK: The menu's and Settings' request

    @Test func theRequestActsOnceAndAimsAtOneMouse() async throws {
        let h = try DaemonHarness(SessionHarness.nothingJSON)
        defer { h.close() }
        let three = FakeDevice.mxMaster3S, four = FakeDevice.mxMaster4
        for fake in [three, four] { fake.hosts = ["A", "B", "C"] }
        let s3 = try await h.adopt(three), s4 = try await h.adopt(four)
        let key = try #require(s3.deviceKey)
        #expect(key != s4.deviceKey)
        h.daemon.handle(Control(switchComputer: .init(token: 1, computer: 2, device: key.uppercased())))
        await s3.deviceActions.drain()
        await s4.deviceActions.drain()
        #expect(three.requests(feature: 0x1814, function: 1).map { $0.params.first } == [1])
        #expect(four.requests(feature: 0x1814, function: 1).isEmpty)
        // control.json is read again on every change: the same token is the same request.
        three.currentHost = 0
        h.daemon.handle(Control(paused: false, switchComputer: .init(token: 1, computer: 2, device: key)))
        await s3.deviceActions.drain()
        #expect(three.requests(feature: 0x1814, function: 1).count == 1)
        h.daemon.handle(Control(switchComputer: .init(token: 2, computer: 3, device: s4.deviceKey)))
        await s4.deviceActions.drain()
        #expect(four.requests(feature: 0x1814, function: 1).map { $0.params.first } == [2])
        #expect(three.requests(feature: 0x1814, function: 1).count == 1)
    }

    @Test func aRequestForAComputerOutsideOneToThreeIsIgnored() async throws {
        let (h, _) = try await session(SessionHarness.nothingJSON)
        defer { h.close() }
        h.session.switchComputer(0)
        h.session.switchComputer(4)
        await h.settle()
        #expect(h.fake.transport.sent.isEmpty)
    }
}

private extension UInt16 {
    var lowByte: UInt8 { UInt8(self & 0xFF) }
}
