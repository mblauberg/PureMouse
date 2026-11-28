import HIDPP
import HIDPPTesting
import PureMouseKit
import Testing
@testable import puremouse

@Suite(.quietLog) @MainActor
struct SessionApplyTests {
    @Test func m750DoesNotRepeatMissingWheelAndClutchLookups() async throws {
        let h = try await SessionHarness(.m750, config: SessionHarness.config(#"{"smoothScroll":{},"buttons":{"middle":"toggleScrollMode"}}"#))
        defer { h.close() }
        try await h.session.apply()
        for id: UInt16 in [0x2121, 0x2150, 0x2110, 0x2111] {
            #expect(h.device.knownPresence(of: id) == false)
        }
        h.fake.transport.sent.removeAll()
        try await h.session.apply()
        #expect(h.fake.transport.sent.allSatisfy { $0.featureIndex != 0 })
        h.fake.transport.sent.removeAll()
        h.fake.emit(0x1B04, params: [0, 0x52])
        await h.session.deviceActions.drain()
        #expect(h.fake.transport.sent.isEmpty)
        // The notched wheel is diverted, so quitting hands it back.
        #expect(h.fake.lowResWheelDiverted)
        #expect(h.session.restoreSteps == 1 + h.session.divertedControls.count)
    }

    @Test func restoreStepsCountWheelsOfUnknownPresence() async throws {
        let h = try await SessionHarness(.m750, config: SessionHarness.config(#"{"smoothScroll":{}}"#))
        defer { h.close() }
        // Nothing looked up yet: `restore` may resolve and write any of the three wheels.
        #expect([0x2121, 0x2130, 0x2150].allSatisfy { h.device.knownPresence(of: $0) == nil })
        #expect(h.session.restoreSteps == 3 + h.session.divertedControls.count)
        try await h.session.apply()
        // Only the notched wheel is there, and diverted.
        #expect(h.session.restoreSteps == 1 + h.session.divertedControls.count)
    }

    @Test func enhancedTimeoutReachesConfigureRetry() async throws {
        let fake = FakeDevice.mxMaster3S
        fake.features[0x0E] = 0x2111
        fake.failures[.init(0x2111, 1)] = .timeout
        let h = try await SessionHarness(fake, instantTimeouts: true)
        defer { h.close() }
        let log = CapturedLog()
        try await Log.$testOutput.withValue(.lines { log.append($0) }) {
            h.session.configure()
            try await eventually { !h.session.status.online }
        }
        #expect(log.lines.filter { $0.message.contains("configure attempt") }.count == 3)
        #expect(fake.requests(feature: 0x2111, function: 1).count == 3)
    }

    @Test func exampleAppliesAndRestoresWheelsBeforeControls() async throws {
        var config = try SessionHarness.example()
        // Off the fixture's 200-8000 step 50 grid, so the write proves the snap.
        config.dpi = 1630
        let h = try await SessionHarness(config: config)
        defer { h.close() }
        try await h.session.apply()
        #expect(Set(h.fake.controls.filter(\.diverted).map(\.cid)) == config.boundControls)
        #expect(h.fake.control(0xC3)?.rawXY == true)
        #expect(h.fake.mainWheelDiverted && h.fake.mainWheelHighResolution)
        #expect(h.fake.thumbWheelDiverted)
        #expect(h.fake.dpi == 1650)
        h.fake.transport.sent.removeAll()
        await h.session.restore()
        #expect(h.fake.controls.allSatisfy { !$0.diverted && !$0.rawXY })
        #expect(!h.fake.mainWheelDiverted && !h.fake.mainWheelHighResolution)
        #expect(!h.fake.thumbWheelDiverted)
        let restoring: Set<FakeDevice.Call> = [.init(0x2121, 2), .init(0x2150, 2), .init(0x1B04, 3)]
        let writes = h.fake.transport.sent.filter { restoring.contains(.init(h.fake.feature(of: $0) ?? 0xFFFF, $0.function)) }
        #expect(writes.prefix(2).compactMap { h.fake.feature(of: $0) } == [0x2121, 0x2150])
        #expect(writes.dropFirst(2).allSatisfy { h.fake.feature(of: $0) == 0x1B04 })
    }

    // MARK: Restore sends a step again when it timed out

    /// The wheels diverted and nothing else, so a restore is a few steps long.
    private static let wheelsOnly = #"{"smoothScroll": {}, "thumbWheel": {}, "buttons": {"back": "none", "forward": "none", "gesture": "none"}}"#

    /// A mouse that dozed through the first request (the wheel's mode write) still ends native:
    /// the step is sent again, and nothing is logged as failed. Counted, not timed.
    @Test func restoreSendsAgainAWheelWriteTheMouseMissed() async throws {
        let log = CapturedLog()
        try await Log.$testOutput.withValue(.lines { log.append($0) }) {
            let h = try await SessionHarness(config: SessionHarness.config(Self.wheelsOnly), instantTimeouts: true)
            defer { h.close() }
            try await h.session.apply()
            #expect(h.fake.mainWheelDiverted)
            h.fake.transport.sent.removeAll()
            h.fake.dropNextRequest(to: .init(0x2121, 2))
            await h.session.restore()
            #expect(h.fake.droppedRequests == [.init(0x2121, 2)])
            #expect(!h.fake.mainWheelDiverted && !h.fake.mainWheelHighResolution)
            #expect(h.fake.requests(feature: 0x2121, function: 2).count == 2)
            #expect(!h.fake.thumbWheelDiverted)
        }
        #expect(!log.lines.contains { $0.message.contains("failed") })
        #expect(log.lines.contains { $0.message.contains("restored native behaviour") })
    }

    /// A mouse that never answers gets its first step twice and every later step once (it is taken
    /// as gone), wheels first, and a failure is logged once per step: `restoreSteps + 1` requests,
    /// each waiting `restoreTimeout`, well inside `Daemon.shutdownDeadline` (counted, not timed, so
    /// a slow machine cannot fail the test).
    @Test func restoreOfASilentMouseTriesTheFirstStepTwiceThenEachOnce() async throws {
        let log = CapturedLog()
        var steps = 0
        try await Log.$testOutput.withValue(.lines { log.append($0) }) {
            let h = try await SessionHarness(config: SessionHarness.config(Self.wheelsOnly), instantTimeouts: true)
            defer { h.close() }
            try await h.session.apply()
            steps = h.session.restoreSteps
            #expect(steps >= 2)
            h.fake.transport.timing = .never
            h.fake.transport.sent.removeAll()
            await h.session.restore()
            #expect(h.fake.transport.sent.count == steps + Session.restoreAttempts - 1)
            #expect(h.fake.transport.sent.compactMap { h.fake.feature(of: $0) }.first == 0x2121)  // wheels first
            #expect(Daemon.shutdownDeadline(restoreSteps: steps)
                        > Session.restoreTimeout * (steps + Session.restoreAttempts - 1))
        }
        #expect(log.lines.filter { $0.message.contains("failed") }.count == steps)
    }

    /// Only a timeout is sent again: a mouse that answers with an error has answered.
    @Test func restoreDoesNotRetryAnAnsweredError() async throws {
        let h = try await SessionHarness(config: SessionHarness.config(Self.wheelsOnly))
        defer { h.close() }
        try await h.session.apply()
        h.fake.failures[.init(0x2121, 2)] = .error(2)
        h.fake.transport.sent.removeAll()
        await h.session.restore()
        #expect(h.fake.requests(feature: 0x2121, function: 2).count == 1)
        #expect(!h.fake.thumbWheelDiverted)  // the next step still ran
    }

    @Test func permissionDenialLeavesWheelsNativeAndLogsReason() async throws {
        let log = CapturedLog()
        try await Log.$testOutput.withValue(.lines { log.append($0) }) {
            let h = try await SessionHarness(config: SessionHarness.example(),
                                             environment: .init(canPostEvents: false))
            defer { h.close() }
            try await h.session.apply()
            #expect(!h.fake.mainWheelDiverted && !h.fake.thumbWheelDiverted)
        }
        #expect(log.lines.contains { $0.message.contains("no Accessibility permission; leaving the wheels native") })
    }

    /// `puremouse probe` output read back by `FakeDevice.probe` rebuilds every fixture, which is
    /// the contract the fixtures rely on.
    @Test(arguments: ["3S", "Master 3", "Master 2S", "Anywhere 3S", "Master 4", "Ergo", "G305", "Superstrike", "M750"])
    func probeDumpRoundTripsFixtureState(_ name: String) async {
        let fake: FakeDevice = switch name {
        case "3S": .mxMaster3S
        case "Master 3": .mxMaster3
        case "Master 2S": .mxMaster2S
        case "Anywhere 3S": .mxAnywhere3S
        case "Master 4": .mxMaster4
        case "Ergo": .mxErgo
        case "G305": .g305
        case "Superstrike": .superstrike
        default: .m750
        }
        let device = fake.endpoint(softwareIDs: 0x2...0x7)
        defer { device.close() }
        var lines: [String] = []
        await Probe.dump(device) { lines.append($0) }
        let parsed = FakeDevice.probe(lines.joined(separator: "\n"))
        #expect(parsed.name == fake.name)
        #expect(parsed.kind == fake.kind)
        #expect(parsed.features == fake.features)
        #expect(parsed.controls == fake.controls)
        #expect(parsed.responses == fake.responses)
        if name == "3S" {
            #expect((try? await DeviceIdentity.transportIDs(device)) == [.bluetoothLE: 0xB034])
        }
        #expect(fake.transport.sent.allSatisfy { (0x2...0x7).contains($0.softwareID) })
    }
}
