import Foundation
import HIDPP
import HIDPPTesting
import PureMouseKit
import Testing
@testable import puremouse

@MainActor
struct SessionHarness {
    let fake: FakeDevice
    let device: HIDPPDevice
    let session: Session

    /// `identify` reads the fake's identity as adoption does (`Identification.read`) and gives the
    /// session the config resolved for it (`Config.forDevice`). `instantTimeouts` ends a request
    /// the fake will never answer as soon as it is sent, for tests that count what a silent mouse
    /// costs; leave it off when the request must stay pending (a lent timeout, a stalled reply).
    init(_ fake: FakeDevice = .mxMaster3S, config: Config = SessionHarness.nothing,
         inheriting inherited: Session.Inherited = .init(),
         environment: SessionEnvironment = .init(canPostEvents: true, configureRetryDelay: .milliseconds(1)),
         identify: Bool = false, instantTimeouts: Bool = false) async throws {
        self.fake = fake
        device = fake.endpoint()
        device.timeout = .milliseconds(100)
        if instantTimeouts { fake.transport.failsSilenceAtOnce(on: device) }
        let controls = try await ReprogControls.controls(device)
        let identity = identify
            ? await Identification.read(device, kind: DeviceName.Kind(rawValue: fake.kind),
                                        productID: UInt16(exactly: fake.transport.productID)) : Identification()
        session = Session(device: device, name: fake.name, identity: identity, id: "fake", controls: controls,
                          config: config.forDevice(identity.deviceKey), inheriting: inherited, environment: environment)
    }

    /// A session taking over from `session` on the same endpoint, as a reload makes one: by
    /// default with what `session` hands down now.
    func replacement(config: Config = SessionHarness.nothing, inheriting inherited: Session.Inherited? = nil,
                     environment: SessionEnvironment = .init(canPostEvents: true)) -> Session {
        Session(device: device, name: fake.name, identity: session.identity, id: "replacement",
                controls: Array(session.controls.values), config: config.forDevice(session.deviceKey),
                inheriting: inherited ?? session.inheritance, environment: environment)
    }

    /// Nothing configured: smooth scrolling off and no button bound, as a user who turned off
    /// everything the default set turns on. Sessions that test what a mouse is left alone with
    /// start from this, not from `Config.defaults`.
    static let nothing: Config = {
        do { return try config(nothingJSON) } catch { preconditionFailure("\(error)") }
    }()

    static let nothingJSON = #"{"smoothScroll": {"enabled": false}, "buttons": {"back": "default", "forward": "default", "gesture": "default"}}"#

    static func config(_ json: String) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    /// A fully set-up config (the author's own setup when the sessions were first tested): a DPI,
    /// both wheels, smooth scrolling tuned, a gesture, back, forward and top buttons. The shipped
    /// example is neutral and the default set is not this, so session tests that want every kind of
    /// setting present use this copy.
    static func example() throws -> Config { try config(exampleJSON) }

    static let exampleJSON = #"""
{
  "dpi": 1650,
  "scrollWheel": { "inverted": true, "mode": "freespin", "smartShiftThreshold": 255 },
  "thumbWheel": { "inverted": true },
  "smoothScroll": { "speed": 0.7, "horizontalSpeed": 1.0, "acceleration": 1.0, "smoothingMs": 350 },
  "buttons": {
    "gesture": {
      "click": "missionControl",
      "up": "missionControl",
      "down": "appExpose",
      "left": "spaceLeft",
      "right": "spaceRight"
    },
    "back": "navigateBack",
    "forward": "navigateForward",
    "top": "showDesktop",
    "middle": "toggleScrollMode"
  },
  "gesture": { "distanceMm": 4, "repeatIntervalMs": 400 },
  "universalControl": { "handOff": true }
}
"""#

    /// Presses `cids` together on the mouse (none at all is the release of everything) and lets the
    /// session finish what it does about it.
    func press(_ cids: UInt16...) async {
        var params: [UInt8] = []
        for cid in cids { params += [UInt8(cid >> 8), UInt8(cid & 0xFF)] }
        fake.emit(0x1B04, params: params.isEmpty ? [0, 0] : params)
        await settle()
    }

    func release() async { await press() }

    /// Waits for the diversion and the device actions the session has queued.
    func settle() async {
        await session.diversion.drain()
        await session.deviceActions.drain()
    }

    func close() {
        session.close()
        device.close()
    }
}

/// A latch: a point a test holds a wait at until it lets go: a `wait()` suspends until `release()`, and returns
/// at once after it. For ordering work with a handshake instead of a duration.
@MainActor
final class Latch {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        isOpen = true
        let released = waiters
        waiters = []
        for waiter in released { waiter.resume() }
    }
}

/// A time a test moves by hand (`SessionEnvironment.now`), to step over the offline gap and the like.
final class HandClock: @unchecked Sendable {
    var now = ContinuousClock.now
}

/// A frame clock a test turns by hand, so a glide's frames are counted rather than waited for.
@MainActor
final class ManualFrames: FrameClock {
    private(set) var running = false

    override func start() -> Bool {
        running = true
        return true
    }

    override func stop() { running = false }

    /// Runs frames of `seconds` each until the engine stops the clock; returns how many it took.
    @discardableResult
    func runToRest(frame seconds: Double = 1.0 / 60, limit: Int = 600) -> Int {
        var frames = 0
        while running, frames < limit {
            onFrame?(seconds)
            frames += 1
        }
        return frames
    }
}

/// The scrolls a session's engine posts, in place of the system, with the clock that drives it.
@MainActor
final class ScrollRecorder {
    let frames = ManualFrames()
    private(set) var posts: [(dx: Int, dy: Int)] = []
    var dy: Int { posts.reduce(0) { $0 + $1.dy } }
    var dx: Int { posts.reduce(0) { $0 + $1.dx } }

    /// The system's natural-scrolling setting as the engine reads it; fixed here so the flip
    /// assertions do not depend on the machine running the tests.
    var naturalScrolling = true

    var environment: SessionEnvironment {
        var environment = SessionEnvironment(canPostEvents: true, configureRetryDelay: .milliseconds(1),
                                             frameClock: { self.frames }, postScroll: { self.posts.append(($0, $1)) },
                                             naturalScrolling: { self.naturalScrolling })
        // No key held, whatever the machine running the tests has down.
        environment.heldModifier = { nil }
        return environment
    }

    /// Records a posted scroll, for an environment built around another recorder's.
    func record(_ dx: Int, _ dy: Int) { posts.append((dx, dy)) }

    /// The pixels one notch up moves with natural scrolling on, as the engine flips it: down.
    static var upwardNotch: Int { -Int(ScrollEngine.pixelsPerNotch) }
}

/// A daemon on a config file of its own, adopting fakes as it adopts mice.
@MainActor
final class DaemonHarness {
    let url: URL
    let daemon: Daemon
    private var endpoints: [HIDPPDevice] = []
    /// Ends a request a fake never answers as soon as it is sent (`SessionHarness`).
    private let instantTimeouts: Bool

    init(_ json: String, permissions: Permissions = .all,
         logiOptions: @escaping () -> [String] = { [] },
         adoptionSleep: ((Duration) async throws -> Void)? = nil, instantTimeouts: Bool = false) throws {
        self.instantTimeouts = instantTimeouts
        url = FileManager.default.temporaryDirectory.appending(path: "puremouse-\(UUID().uuidString).json")
        try Data(json.utf8).write(to: url)
        var environment = SessionEnvironment(canPostEvents: true, configureRetryDelay: .milliseconds(1))
        if let adoptionSleep { environment.adoptionSleep = adoptionSleep }
        daemon = Daemon(configURL: url, environment: environment, permissions: permissions,
                        logiOptions: logiOptions)
    }

    /// Adopts `fake` and waits for its first configure to end.
    func adopt(_ fake: FakeDevice) async throws -> Session {
        #expect(await tryAdopting(fake) == .adopted)
        return try await settled(fake)
    }

    /// One adoption attempt on `fake`, whatever its outcome.
    func tryAdopting(_ fake: FakeDevice) async -> Daemon.Adoption {
        let endpoint = daemon.listen(fake.transport, index: fake.index)
        endpoint.timeout = .milliseconds(100)
        if instantTimeouts { fake.transport.failsSilenceAtOnce(on: endpoint) }
        endpoints.append(endpoint)
        return await daemon.adopt(endpoint)
    }

    /// The session for `fake` once it has finished configuring.
    func settled(_ fake: FakeDevice) async throws -> Session {
        var session: Session?
        try await eventually {
            session = daemon.sessions.values.first { $0.device.interface === fake.transport }
            return session.map { !$0.isConfiguring } ?? false
        }
        return try #require(session)
    }

    /// Rewrites the config file and reloads, as a save does.
    func reload(_ json: String? = nil) throws {
        if let json { try Data(json.utf8).write(to: url) }
        daemon.reload()
    }

    func close() {
        daemon.sessions.values.forEach { $0.close() }
        endpoints.forEach { $0.close() }
        try? FileManager.default.removeItem(at: url)
    }
}

extension FakeDevice {
    /// The M750 with its 0x2130 wheel removed: a mouse with no wheel feature PureMouse takes over.
    static var m750WithoutWheelFeature: FakeDevice {
        let fake = FakeDevice.m750
        fake.features = fake.features.filter { $0.value != 0x2130 }
        return fake
    }

    /// No real mouse: a model ID, buttons, adjustable DPI, a high-resolution wheel and a battery,
    /// but no SmartShift, thumb wheel or haptics; for showing a mouse is configured with only
    /// what it reports.
    static var synthetic: FakeDevice {
        let fake = FakeDevice(name: "Synthetic mouse",
                              features: [1: 0x0001, 2: 0x0003, 3: 0x0005, 4: 0x1B04, 5: 0x2201, 6: 0x2121, 7: 0x1004])
        fake.transport.productID = 0xC0DE
        fake.controls = [0x0050, 0x0051].map { FakeDevice.Control(cid: $0, flags: 0, additionalFlags: 0) }
            + [0x0052, 0x0053, 0x0056].map { FakeDevice.Control(cid: $0, additionalFlags: 0) }
        var info = [UInt8](repeating: 0, count: 16)
        info[1...4] = [0x12, 0x34, 0x56, 0x78]
        info[6] = 4  // wireless
        info[7...8] = [0x40, 0xAA]
        fake.responses[.init(0x0003, 0)] = info
        return fake
    }
}

/// Captures run on whichever task logs; the lock also permits simultaneous test captures.
final class CapturedLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Log.Line] = []
    var lines: [Log.Line] { lock.withLock { storage } }
    func append(_ line: Log.Line) { lock.withLock { storage.append(line) } }
}

/// Drops the lines a suite's tests log instead of writing them to the runner's stderr. A test that
/// reads its lines sets its own `.lines` output inside, which wins for that task tree.
struct QuietLog: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?,
                      performing function: @Sendable () async throws -> Void) async throws {
        guard testCase != nil else { return try await function() }
        try await Log.$testOutput.withValue(.lines { _ in }) { try await function() }
    }
}

extension Trait where Self == QuietLog {
    static var quietLog: Self { Self() }
}
