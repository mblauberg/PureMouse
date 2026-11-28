import Foundation
import HIDPP
import HIDPPTesting
import PureMouseKit
import Testing
@testable import puremouse

/// Replays a `puremouse record` trace (`InputTrace`) into a session and writes down what the
/// session did, one line each, for a golden to compare (`TraceReplayTests`). The fake is built
/// from the trace's own dump, every control native, and the clock jumps from one event to the next:
/// a hold or double-click deadline fires at its time between them, and nothing waits for real.
@MainActor
final class TraceReplay {
    /// A deadline the session armed, fired when the clock passes it.
    private final class Pending {
        let at: ContinuousClock.Instant
        let order: Int
        let fire: @MainActor () -> Void
        var live = true

        init(at: ContinuousClock.Instant, order: Int, fire: @escaping @MainActor () -> Void) {
            self.at = at
            self.order = order
            self.fire = fire
        }
    }

    private let clock = HandClock()
    private let start: ContinuousClock.Instant
    private let frames = ManualFrames()
    private var pending: [Pending] = []
    private var armed = 0
    private var scrolled = (dx: 0, dy: 0)
    private(set) var lines: [String] = []

    private init() { start = clock.now }

    /// What the session did with `trace`'s events under `config`: lines such as
    /// `+0.300 perform spaceLeft`, `+1.600 button 0x0053 down` or `+2.000 scroll 0 -40`.
    static func run(_ trace: String, config: Config) async throws -> [String] {
        let parsed = InputTrace.parse(trace)
        let first = try #require(parsed.events.first, "a trace with no events")
        let section = try #require(InputTrace.section(of: parsed.dump, productID: first.productID),
                                   "no dump for the first event's interface")
        let index = first.report.deviceIndex
        let direct = index == directDeviceIndex || index == 0
        let fake = FakeDevice.probe(direct ? section : slot(index, of: section))
        if !direct { fake.onReceiver(slot: index) }
        fake.resetReporting()

        let replay = TraceReplay()
        let h = try await SessionHarness(fake, config: config, environment: replay.environment)
        defer { h.close() }
        try await h.session.apply()
        // One mouse a trace: the first event's interface and slot.
        for event in parsed.events where event.productID == first.productID && (direct || event.report.deviceIndex == index) {
            let at = replay.start + .seconds(event.seconds)
            await replay.fire(upTo: at, h)
            replay.clock.now = at
            fake.transport.deliver(event.report)
            await replay.settled(h)
        }
        await replay.fire(upTo: nil, h)
        return replay.lines
    }

    private var environment: SessionEnvironment {
        var environment = SessionEnvironment(canPostEvents: true, configureRetryDelay: .milliseconds(1))
        let clock = clock
        environment.now = { clock.now }
        environment.deadline = { [unowned self] delay, fire in
            let deadline = Pending(at: clock.now + delay, order: armed, fire: fire)
            armed += 1
            pending.append(deadline)
            return Deadline { deadline.live = false }
        }
        environment.performSystem = { [unowned self] action in
            if action != .none { note("perform \(action.name)") }
        }
        environment.heldButtons = { [unowned self] in
            HeldButtons(post: { self.note(String(format: "button 0x%04x ", $0) + ($1 ? "down" : "up")); return true },
                        postMiddle: { self.note("middle " + ($0 ? "down" : "up")); return true },
                        postLeft: { self.note("left " + ($0 ? "down" : "up")); return true })
        }
        environment.frameClock = { [unowned self] in frames }
        environment.postScroll = { [unowned self] in
            scrolled.dx += $0
            scrolled.dy += $1
        }
        environment.naturalScrolling = { true }
        environment.frontmostApp = { nil }
        environment.appUnderPointer = { nil }
        environment.doubleClickSeconds = { 0.4 }
        environment.heldModifier = { nil }  // a trace records the mouse, not the keyboard
        return environment
    }

    /// Fires, in order, the deadlines due by `limit` (all of them when nil), the clock at each.
    private func fire(upTo limit: ContinuousClock.Instant?, _ h: SessionHarness) async {
        while true {
            pending.removeAll { !$0.live }
            guard let next = pending.min(by: { ($0.at, $0.order) < ($1.at, $1.order) }),
                  limit.map({ next.at <= $0 }) ?? true else { return }
            next.live = false
            clock.now = max(clock.now, next.at)
            next.fire()
            await settled(h)
        }
    }

    /// Lets the session finish what an event or deadline started, glides included, and notes the
    /// distance scrolled meanwhile as one line.
    private func settled(_ h: SessionHarness) async {
        await h.settle()
        frames.runToRest()
        if scrolled != (0, 0) {
            note("scroll \(scrolled.dx) \(scrolled.dy)")
            scrolled = (0, 0)
        }
    }

    private func note(_ text: String) {
        let elapsed = (clock.now - start).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        lines.append(String(format: "+%.3f ", seconds) + text)
    }

    /// A receiver's dump narrowed to one slot: its heading and that slot's `-- index` block.
    private static func slot(_ index: UInt8, of section: String) -> String {
        var lines: [String] = []
        var inSlot = false
        for line in section.components(separatedBy: .newlines) {
            if line.hasPrefix("== ") {
                lines.append(line)
            } else if line.hasPrefix("-- index ") {
                inSlot = line.hasPrefix("-- index \(index):")
                if inSlot { lines.append(line) }
            } else if inSlot {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }
}
