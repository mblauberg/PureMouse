import Foundation

/// A HID++ endpoint: one receiver slot, the receiver itself (index 0xFF on a receiver), or a
/// Bluetooth device (index 0xFF). Requests are serialised; one is in flight at a time.
@MainActor
public final class HIDPPDevice {
    public nonisolated let interface: any HIDPPTransport
    public nonisolated let index: UInt8
    /// Unsolicited reports: HID++ 2.0 events and HID++ 1.0 notifications (`Report.isEvent`).
    public var onEvent: ((Report) -> Void)?

    /// Software IDs mark replies as ours (0 is reserved for events). They rotate per request so
    /// that a reply arriving after its request timed out cannot satisfy a later request, and
    /// programs sharing a device (the daemon and `puremouse probe`) use disjoint ranges.
    public nonisolated let softwareIDs: ClosedRange<UInt8>
    public static let defaultSoftwareIDs: ClosedRange<UInt8> = 0x8...0xF
    /// How long a request waits for its reply unless `timeout` says otherwise.
    public static let defaultTimeout: Duration = .milliseconds(1500)
    public var timeout: Duration = HIDPPDevice.defaultTimeout
    /// How a request waits out its timeout. A test replaces it to end a request the fake transport
    /// will never answer at once; the cancel that ends a request any other way still stops it.
    public var sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    /// A shorter or longer wait lent for a while, which wins over `timeout` until it is returned
    /// or another is lent. Each lend has its own number, so work that was superseded returns
    /// nothing of its successor's.
    private var lent: (lease: Int, timeout: Duration)?
    private var nextLease = 0

    /// How long a request sent now waits: a lent timeout if there is one, else `timeout`.
    public var effectiveTimeout: Duration { lent?.timeout ?? timeout }

    /// Requests wait `timeout` for their reply, `duration` instead from now until the lease is
    /// returned (`returnTimeout`) or a later lend replaces it.
    public func lendTimeout(_ duration: Duration) -> Int {
        nextLease += 1
        lent = (nextLease, duration)
        return nextLease
    }

    /// Ends a lend, unless a later one has replaced it: a retired task returning late must not
    /// end what its replacement or a restore lent.
    public func returnTimeout(_ lease: Int) {
        if lent?.lease == lease { lent = nil }
    }

    private var featureIndices: [UInt16: UInt8] = [0x0000: 0]
    /// `featureIndices` the other way round, for routing every report the device sends
    /// (`feature(at:)`) without a scan.
    private var featureIDs: [UInt8: UInt16] = [0: 0x0000]
    private var absentFeatures: Set<UInt16> = []
    private var pending: Pending?
    private var nextSoftwareID: UInt8
    private var closed = false
    private var busy = false
    /// Requests queued behind the one in flight, oldest first. Each has an identity so that a
    /// caller that gives up leaves the queue at once (`acquire`).
    private var waiters: [Waiter] = []
    private var nextToken = 0
    /// Requests waiting behind the one in flight, so tests can tell a request has queued.
    public var queuedRequests: Int { waiters.count }

    private struct Waiter {
        let id: Int
        /// True: the endpoint is handed to the caller. False: it left the queue unserved.
        let continuation: CheckedContinuation<Bool, Never>
    }

    private struct Pending {
        let token: Int
        let request: Report
        let continuation: CheckedContinuation<[UInt8], Error>
        /// Fails the request with `.timeout`; cancelled once the request ends any other way.
        var deadline: Task<Void, Never>?
    }

    public init(interface: any HIDPPTransport, index: UInt8, softwareIDs: ClosedRange<UInt8> = defaultSoftwareIDs) {
        precondition(softwareIDs.lowerBound > 0 && softwareIDs.upperBound <= 0xF)
        self.interface = interface
        self.index = index
        self.softwareIDs = softwareIDs
        nextSoftwareID = softwareIDs.lowerBound
        interface.subscribe(index) { [weak self] in self?.handle($0) }
    }

    /// Stops receiving reports. The request in flight and any queued behind it fail with `.closed`.
    public func close() {
        closed = true
        interface.unsubscribe(index)
        failPending(HIDPPError.closed)
        let queued = waiters
        waiters = []
        queued.forEach { $0.continuation.resume(returning: true) }  // each wakes, sees `closed` and throws
    }

    // MARK: Requests

    /// Sends a HID++ 2.0 request and returns the response parameters.
    public func request(_ reportID: ReportID = .long, featureIndex: UInt8, function: UInt8,
                        params: [UInt8] = []) async throws -> [UInt8] {
        try await send(Report(reportID: reportID, deviceIndex: index, featureIndex: featureIndex,
                              function: function, softwareID: softwareIDs.lowerBound, params: params),
                       rotatingSoftwareID: true)
    }

    /// Sends a HID++ 1.0 register request (`subID` 0x80 set / 0x81 get short register), where
    /// byte 3 is the register address rather than function and software ID.
    public func registerRequest(subID: UInt8, register: UInt8, params: [UInt8] = []) async throws -> [UInt8] {
        try await send(Report(reportID: .short, deviceIndex: index, featureIndex: subID,
                              function: register >> 4, softwareID: register & 0x0F, params: params))
    }

    private func send(_ request: Report, rotatingSoftwareID: Bool = false) async throws -> [UInt8] {
        guard !closed else { throw HIDPPError.closed }
        try await acquire()
        defer { release() }
        // A request queued behind others must not go out once its caller has given up.
        guard !closed else { throw HIDPPError.closed }
        try Task.checkCancellation()
        // Allocated only for requests that really go out, so abandoned ones cannot use up the
        // rotation and bring a timed-out request's ID straight back.
        var request = request
        if rotatingSoftwareID { request.softwareID = takeSoftwareID() }
        nextToken += 1
        let token = nextToken
        // A caller that gives up (say a session closing) fails its request at once rather than
        // holding the endpoint until the timeout, so whatever is queued behind it goes out sooner.
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending = Pending(token: token, request: request, continuation: continuation)
                do {
                    try interface.send(request)
                } catch {
                    failPending(error)
                    return
                }
                guard pending?.token == token else { return }  // answered or failed during send
                pending?.deadline = Task { [weak self, timeout = effectiveTimeout, sleep] in
                    do { try await sleep(timeout) } catch { return }  // cancelled: ended already
                    guard let self, self.pending?.token == token else { return }
                    self.failPending(HIDPPError.timeout)
                }
            }
        } onCancel: {
            // Runs wherever the canceller is, perhaps before the request is pending: hop and look.
            Task { @MainActor [weak self] in
                guard let self, self.pending?.token == token else { return }
                self.failPending(CancellationError())
            }
        }
    }

    /// Calls `function` of HID++ 2.0 feature `feature`, resolving and caching its index.
    public func call(_ feature: UInt16, _ function: UInt8, _ params: [UInt8] = []) async throws -> [UInt8] {
        let featureIndex = try await featureIndex(of: feature)
        return try await request(featureIndex: featureIndex, function: function, params: params)
    }

    public func featureIndex(of feature: UInt16) async throws -> UInt8 {
        if let cached = featureIndices[feature] { return cached }
        if absentFeatures.contains(feature) { throw HIDPPError.featureNotSupported(feature) }
        let response = try await request(featureIndex: 0, function: 0, params: feature.bigEndianBytes)
        guard let featureIndex = response.first else { throw HIDPPError.malformedResponse }
        guard featureIndex != 0 else {
            absentFeatures.insert(feature)
            throw HIDPPError.featureNotSupported(feature)
        }
        featureIndices[feature] = featureIndex
        featureIDs[featureIndex] = feature
        return featureIndex
    }

    /// Knowledge from this endpoint's root replies; nil until looked up. Only a definite
    /// index-zero answer caches absence, never a timeout, malformed reply or transport failure.
    public func knownPresence(of feature: UInt16) -> Bool? {
        if featureIndices[feature] != nil { return true }
        return absentFeatures.contains(feature) ? false : nil
    }

    /// The cached feature ID at `featureIndex`, for routing events. Only features already
    /// resolved through `featureIndex(of:)` are known.
    public func feature(at featureIndex: UInt8) -> UInt16? {
        featureIDs[featureIndex]
    }

    /// Whether the device has `feature`: false if it says not, throws if it does not answer.
    public func hasFeature(_ feature: UInt16) async throws -> Bool {
        do {
            _ = try await featureIndex(of: feature)
            return true
        } catch HIDPPError.featureNotSupported {
            return false
        }
    }

    public enum Ping: Equatable, Sendable {
        case hidpp20(major: UInt8, minor: UInt8)
        case hidpp10
        case noAnswer
    }

    /// Invalid sub-ID is a definite HID++ 1.0 answer. Empty/sleeping slots (0x08/0x09),
    /// malformed replies and transport failures remain retryable by the caller.
    public func ping() async -> Ping {
        do {
            let r = try await request(featureIndex: 0, function: 1, params: [0, 0, 0x5A])
            guard r.count >= 2 else { return .noAnswer }
            return .hidpp20(major: r[0], minor: r[1])
        } catch HIDPPError.protocol10(code: 1) {
            return .hidpp10
        } catch {
            return .noAnswer
        }
    }

    // MARK: Plumbing

    /// Replies received to requests, answers and error answers alike; events are not replies. A
    /// caller compares it before and after to tell a device that answered from one that did not.
    public private(set) var repliesReceived = 0

    private var replyObservers: [Int: () -> Void] = [:]
    private var nextObserver = 0

    /// Calls `body` once, when the next reply arrives (see `repliesReceived`): for a caller that
    /// acts on the first answer of a silent device. The registration is numbered, like a timeout
    /// lease, so each owner removes only its own (`stopObserving`) however the work around it was
    /// superseded.
    public func observeNextReply(_ body: @escaping () -> Void) -> Int {
        nextObserver += 1
        replyObservers[nextObserver] = body
        return nextObserver
    }

    /// Drops a registration that has not fired yet; one already fired or removed is not an error.
    public func stopObserving(_ token: Int) { replyObservers[token] = nil }

    private func replyArrived() {
        let due = Array(replyObservers.values)  // each owner's own; no order between them
        replyObservers.removeAll()
        due.forEach { $0() }
    }

    private func handle(_ report: Report) {
        if let p = pending {
            if p.request.isAnswered(by: report) {
                repliesReceived += 1
                replyArrived()
                pending = nil
                p.deadline?.cancel()
                p.continuation.resume(returning: report.params)
                return
            }
            if let error = report.error(for: p.request) {
                repliesReceived += 1
                replyArrived()
                failPending(error)
                return
            }
        }
        if report.isEvent { onEvent?(report) }
    }

    private func failPending(_ error: Error) {
        guard let p = pending else { return }
        pending = nil
        p.deadline?.cancel()
        p.continuation.resume(throwing: error)
    }

    private func takeSoftwareID() -> UInt8 {
        let id = nextSoftwareID
        nextSoftwareID = id == softwareIDs.upperBound ? softwareIDs.lowerBound : id + 1
        return id
    }

    /// Waits for the endpoint. A caller cancelled while it waits leaves the queue at once and
    /// throws `CancellationError`, rather than staying suspended until the owner's reply or
    /// timeout. The queue entry is removed and resumed exactly once, by whichever of the
    /// hand-over, the cancellation and `close` reaches it first.
    private func acquire() async throws {
        guard busy else { busy = true; return }
        nextToken += 1
        let id = nextToken
        let granted = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                guard !Task.isCancelled else { continuation.resume(returning: false); return }
                waiters.append(Waiter(id: id, continuation: continuation))
            }
        } onCancel: {
            // Runs wherever the canceller is, perhaps before the entry is queued: hop and look.
            // An entry already handed the endpoint is gone from the queue, and its caller
            // checks for cancellation (and releases) itself.
            Task { @MainActor [weak self] in self?.abandon(id) }
        }
        // A grant that raced a cancellation is still ours to release, which `send` does.
        if !granted { throw CancellationError() }
    }

    private func abandon(_ id: Int) {
        guard let position = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: position).continuation.resume(returning: false)
    }

    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().continuation.resume(returning: true) }
    }
}

extension UInt16 {
    var bigEndianBytes: [UInt8] { [UInt8(self >> 8), UInt8(self & 0xFF)] }
    init(bigEndian hi: UInt8, _ lo: UInt8) { self = UInt16(hi) << 8 | UInt16(lo) }
}
