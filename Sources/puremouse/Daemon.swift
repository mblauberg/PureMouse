import Foundation
import PureMouseKit
import HIDPP
import IOKit.hid
import IOKit.pwr_mgt

/// Finds HID++ mice on receivers and Bluetooth, keeps one `Session` per mouse, and re-applies
/// configuration after reconnects, system wake and config reloads (SIGHUP). On SIGTERM or
/// SIGINT it hands the mice back in their native state before exiting.
@MainActor
final class Daemon {
    private let monitor = HIDMonitor()
    private var config: Config
    private let configURL: URL
    /// Why the last load failed, while the previous (or an empty) config stays in effect.
    private var configError: String?
    /// The config file's bytes at the last load attempt, so a watched change that leaves them as
    /// they were does not reload.
    private var configBytes: Data?
    private let startedAt = Date.now
    /// What this process may do; macOS caches it for the life of the process.
    let permissions: Permissions
    /// Asking a child process for new grants (`pollPermissions`), while it runs.
    private var permissionPoll: Task<Void, Never>?
    /// When the poll stops asking; each re-arm pushes it back (`pollPermissions`).
    private var permissionPollEnd = ContinuousClock.now
    static let permissionPollLength: Duration = .seconds(600)
    /// Opening HID devices failed, usually for want of Input Monitoring.
    private var hidOpenFailed = false
    /// Names of the running Logi Options+ processes (`LogiOptions.running`, or a test's), looked up
    /// again at the moments in `recheckLogiOptions`, never on a timer.
    private let logiOptionsProbe: () -> [String]
    private var logiOptionsRunning = false
    private var channel: StatusChannel?
    private var watcher: ConfigWatcher?
    /// Numbers interfaces in attach order, for device IDs that stay stable while the daemon runs.
    private var interfaceNumbers: [ObjectIdentifier: Int] = [:]
    private var nextInterfaceNumber = 1
    /// Every endpoint we listen on, keyed by interface and device index.
    private var endpoints: [Key: HIDPPDevice] = [:]
    private(set) var sessions: [Key: Session] = [:]
    /// What sessions are made with: live permissions, or a test's.
    private let environment: SessionEnvironment
    /// Receiver setup, cancelled when the receiver goes away.
    private var interfaceTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// Endpoints whose device did not answer, being tried again: at most one retry each, however
    /// it was started (see `adoptRetrying`).
    private var retries: [Key: Task<Void, Never>] = [:]
    /// Endpoints being identified, by object: a replaced endpoint's identification must not hold
    /// up its replacement's.
    private var adopting: Set<ObjectIdentifier> = []
    /// Endpoints found not to be a configurable mouse (e.g. a keyboard on the same receiver),
    /// skipped until the config changes, a different device connects in the slot, or PureMouse
    /// restarts.
    private var ignored: Set<Key> = []
    /// The wireless product ID last announced in each receiver slot.
    private var slotProducts: [Key: UInt16] = [:]
    /// Slots announced a different device while not `accepting`: their endpoint is replaced once
    /// the restores have finished (`adoptStragglers`).
    private var replacementsDue: Set<Key> = []
    /// Receivers whose connection notifications are on, being turned on, and being retried
    /// (`retryNotifications`).
    private var notifying: Set<ObjectIdentifier> = []
    private var enablingNotifications: Set<ObjectIdentifier> = []
    private var notificationRetries: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var power: PowerObserver?
    private var signalSources: [DispatchSourceSignal] = []
    private var shuttingDown = false
    /// Paused from the menu bar app (`Control.paused`): every mouse is native and none is adopted.
    private var pauseGate = PauseGate()
    private var paused: Bool { pauseGate.paused }
    /// Restoring the mice for a pause; resuming and quitting wait for it.
    private var pausing: Task<Void, Never>?
    /// The longest restore (in `Session.restoreSteps`) of each pause whose restores have not
    /// finished, by generation, so quitting meanwhile still allows time for them.
    private var pauseRestoreSteps: [Int: Int] = [:]
    /// The current or last select-by-pressing request, as reported.
    private var capture: Status.Capture?
    /// The device key a listening capture is aimed at (`Control.Capture.device`); nil for every mouse.
    private var captureDevice: String?
    private var captureTimeout: Task<Void, Never>?
    /// The last capture token acted on, so re-reading `control.json` does not restart it.
    private var lastCaptureToken: Int?
    private var lastDPIToken: Int?
    private var lastReapplyToken: Int?
    private var lastSwitchToken: Int?
    static let captureDuration: Duration = .seconds(10)
    /// Whether new sessions may be created.
    private var accepting: Bool { !shuttingDown && pauseGate.allowsAdoption }
    /// Set once the mice are restored, just before exit: the final status says not running.
    private var exiting = false
    private var universalControl: UniversalControlWatcher?
    /// The pointer is on another Mac (Universal Control), as last announced.
    private var pointerAway = false
    /// Whether the mice are handed back to macOS for Universal Control; see `Session.setAway`.
    private var handingOff: Bool {
        Handoff.handingOff(pointerAway: pointerAway, enabled: config.universalControl.handOff)
    }

    struct Key: Hashable {
        let interface: ObjectIdentifier
        let index: UInt8
        init(_ device: HIDPPDevice) {
            interface = ObjectIdentifier(device.interface)
            index = device.index
        }
    }

    /// `stopped`: not adopting now (paused or quitting) or the endpoint was replaced, so do not retry.
    enum Adoption { case adopted, noAnswer, notAMouse, stopped }

    /// A nil result continues identification; a legacy answer is final, silence is retried.
    static func adoption(for ping: HIDPPDevice.Ping) -> Adoption? {
        switch ping {
        case .hidpp10: .notAMouse
        case .noAnswer: .noAnswer
        case .hidpp20(let major, _): major >= 2 ? nil : .notAMouse
        }
    }

    init(configURL: URL, environment: SessionEnvironment = .live, permissions: Permissions = .current,
         logiOptions: @escaping () -> [String] = LogiOptions.running) {
        self.configURL = configURL
        self.environment = environment
        self.permissions = permissions
        logiOptionsProbe = logiOptions
        config = .defaults
        if !loadConfig() {
            // Stay up with nothing configured rather than crash-loop under launchd; fixing the
            // file reloads it.
            Log.error("running unconfigured until the config loads")
        }
    }

    /// Loads the config file, keeping the current config if that fails. Returns whether it loaded.
    @discardableResult
    private func loadConfig() -> Bool {
        do {
            let data = try readConfig()
            config = try Config.loadLogged(from: data)
            configError = nil
            return true
        } catch {
            configError = ConfigCheck.message(for: error)
            Log.error("cannot load \(configURL.path): \(configError ?? "")")
            return false
        }
    }

    /// The file's bytes, or the default set's when there is no file: a new install has none, and
    /// that is the defaults, not an error. A file that exists but cannot be read still fails.
    private func readConfig() throws -> Data {
        do {
            let data = try Data(contentsOf: configURL)
            configBytes = data
            return data
        } catch {
            configBytes = nil
            if !FileManager.default.fileExists(atPath: configURL.path) {
                return Data(Config.defaultSetJSON.utf8)
            }
            throw error
        }
    }

    func start() {
        requestPermissions()
        recheckLogiOptions()
        StatusChannel.clearControl()
        channel = StatusChannel { [unowned self] in self.status(running: !self.exiting) }
        channel?.writeNow()
        channel?.onControl { [weak self] in self?.controlChanged() }
        // Before any mouse is adopted, so a session starts handed back if the pointer is away.
        universalControl = UniversalControlWatcher { [weak self] in self?.pointerMoved($0) }
        universalControl?.start()
        monitor.onAttach = { [weak self] interface in self?.attached(interface) }
        monitor.onDetach = { [weak self] interface in self?.detached(interface) }
        let status = monitor.start()
        if status != kIOReturnSuccess {
            hidOpenFailed = true
            requestPermissions()
            Log.error("opening HID devices failed: 0x\(String(UInt32(bitPattern: status), radix: 16)) (Input Monitoring permission?)")
        }
        pollPermissions()
        power = PowerObserver { [weak self] in
            Log.info("system woke")
            self?.reconfigureAll()
        }
        watcher = ConfigWatcher(url: configURL) { [weak self] in self?.configFileChanged() }
        watcher?.start()
        onSignal(SIGHUP) { $0.reload() }
        onSignal(SIGTERM) { $0.shutdown() }
        onSignal(SIGINT) { $0.shutdown() }
    }

    // MARK: Status

    func status(running: Bool) -> Status {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        return Status(
            pid: getpid(), startedAt: startedAt, version: version, running: running, paused: paused,
            permissions: .init(accessibility: permissions.contains(.accessibility),
                               inputMonitoring: permissions.contains(.inputMonitoring)),
            logiOptionsRunning: logiOptionsRunning,
            config: .init(path: configURL.path, error: configError),
            devices: running ? sessions.values.map(\.status).sorted { $0.id < $1.id } : [],
            capture: capture, away: running && handingOff,
            waitingForInputMonitoring: running ? waitingForInputMonitoring : [])
    }

    private func statusChanged() {
        channel?.setNeedsWrite()
    }

    // MARK: Control

    /// The menu bar app changed `control.json`. A missing file means no requests.
    private func controlChanged() {
        guard !shuttingDown else { return }
        // Someone is at the Mac, perhaps granting a permission in System Settings, or quitting
        // Logi Options+ (Settings opening rings this doorbell too).
        pollPermissions()
        recheckLogiOptions()
        let control: Control
        if FileManager.default.fileExists(atPath: Companion.controlURL.path) {
            guard let read = Companion.read(Control.self, from: Companion.controlURL) else {
                Log.error("ignoring unreadable \(Companion.controlURL.path)")
                return
            }
            control = read
        } else {
            control = Control()
        }
        handle(control)
    }

    /// Acts on the menu bar app's requests: the ones whose token is new, and a pause that differs.
    func handle(_ control: Control) {
        if control.paused != paused { control.paused ? pause() : resume() }
        if let request = control.capture {
            if request.token != lastCaptureToken { startCapture(request.token, device: request.device) }
        } else {
            endCapture(.cancelled)
        }
        if let token = control.useConfiguredDPI, token != lastDPIToken {
            lastDPIToken = token
            sessions.values.filter { Self.targets(control.device, $0) }.forEach { $0.useConfiguredDPI() }
        }
        if let token = control.reapply, token != lastReapplyToken {
            lastReapplyToken = token
            sessions.values.forEach { $0.reapply() }  // `device` aims the DPI request only
        }
        if let request = control.switchComputer, request.token != lastSwitchToken {
            lastSwitchToken = request.token
            Log.debug("switch to computer \(request.computer) asked")
            sessions.values.filter { Self.targets(request.device, $0) }.forEach { $0.switchComputer(request.computer) }
        }
    }

    /// Whether a request aimed at `device` (a device key; nil for every mouse) covers `session`.
    /// Mice of one model share a key, so both are covered; a mouse without a key only by nil.
    /// `Control` lowercases the key, as device keys are.
    static func targets(_ device: String?, _ session: Session) -> Bool {
        device.map { $0 == session.deviceKey } ?? true
    }

    /// Select by pressing: for up to `captureDuration`, every control of every mouse (or of the
    /// mice with key `device`) reports its press here instead of acting.
    private func startCapture(_ token: Int, device: String?) {
        endCapture(.cancelled)
        Log.info("listening for a button press")
        lastCaptureToken = token
        captureDevice = device
        capture = Status.Capture(token: token, state: .listening, cid: nil, deviceID: nil)
        sessions.values.filter { Self.targets(device, $0) }.forEach(beginCapture)
        captureTimeout = Task {
            try? await Task.sleep(for: Self.captureDuration)
            guard !Task.isCancelled, capture?.token == token else { return }
            endCapture(.timedOut)
        }
        statusChanged()
    }

    private func beginCapture(_ session: Session) {
        session.onCapture = { [weak self, unowned session] cid in
            self?.endCapture(.pressed, cid: cid, deviceID: session.id, model: session.deviceKey)
        }
        session.beginCapture()
    }

    /// Ends a capture that is listening, reporting `state`, and restores normal diversion.
    private func endCapture(_ state: Status.Capture.State, cid: UInt16? = nil, deviceID: String? = nil,
                            model: String? = nil) {
        guard var current = capture, current.state == .listening else { return }
        captureTimeout?.cancel()
        captureTimeout = nil
        current.state = state
        current.cid = cid
        current.deviceID = deviceID
        current.model = model
        capture = current
        captureDevice = nil
        sessions.values.forEach { $0.endCapture() }
        statusChanged()
    }

    // MARK: Universal Control

    /// The pointer moved to another Mac or came back.
    private func pointerMoved(_ state: UniversalControlState) {
        guard !shuttingDown else { return }
        let wasHandingOff = handingOff
        pointerAway = state.pointerAway
        Log.debug("Universal Control input state 0x\(String(state.raw, radix: 16))")
        handOffChanged(from: wasHandingOff)
    }

    /// Hands every mouse back, or takes them again, when `handingOff` has changed.
    private func handOffChanged(from wasHandingOff: Bool) {
        let away = handingOff
        guard away != wasHandingOff else { return }
        if away {
            Log.info("pointer moved to another Mac: handing the mouse back")
            // A press made over there must not land here as a selection.
            endCapture(.cancelled)
        } else {
            Log.info("pointer is back: taking the mouse again")
        }
        sessions.values.forEach { $0.setAway(away) }
        statusChanged()
    }

    /// Returns every mouse to native behaviour and stops adopting until `resume`.
    private func pause() {
        Log.info("paused")
        endCapture(.cancelled)
        let generation = pauseGate.pause()
        cancelRetries()
        cancelNotificationRetries()
        let all = Array(sessions.values)
        sessions = [:]
        for session in all { watch(session.device) }
        pauseRestoreSteps[generation] = all.map(\.restoreSteps).max() ?? 0
        pausing = Task { [previous = pausing] in
            await previous?.value
            await withTaskGroup(of: Void.self) { group in
                for session in all { group.addTask { await session.restore() } }
            }
            pauseRestoreSteps[generation] = nil
            if pauseGate.restored(generation), !shuttingDown {
                // A resume during these restores could not retry notifications (not yet accepting).
                retryMissingNotifications()
                await adoptStragglers()
            }
        }
        statusChanged()
    }

    private func resume() {
        Log.info("resumed")
        let adoptNow = pauseGate.resume()
        statusChanged()
        retryMissingNotifications()
        if adoptNow { Task { await adoptStragglers() } }
    }

    private func onSignal(_ number: Int32, _ handler: @escaping (Daemon) -> Void) {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { if let self { handler(self) } } }
        source.resume()
        signalSources.append(source)
    }

    /// Asks for what is needed now and missing, when something may have changed that: at start, when
    /// a Bluetooth mouse attaches, and when opening HID devices failed.
    private func requestPermissions() {
        let missing = missingPermissions
        if !missing.isEmpty { Permissions.request(missing) }
    }

    /// The permissions PureMouse needs for its config and mice now but lacks.
    var missingPermissions: Permissions {
        Permissions.needed(postsEvents: Self.postsEvents(config), bluetooth: !bluetoothMice.isEmpty,
                           hidOpenFailed: hidOpenFailed).subtracting(permissions)
    }

    /// Bluetooth devices that may be mice, adopted or not: the reason Input Monitoring is needed.
    /// Without that permission a device's replies never arrive, so it cannot be told from a
    /// keyboard by asking; its name has to do.
    private var bluetoothMice: [(key: Key, device: HIDPPDevice)] {
        endpoints.filter { key, device in
            !device.interface.isReceiver && !ignored.contains(key) && Self.mayBeMouse(product: device.interface.product, usages: device.interface.usagePairs)
        }.map { ($0.key, $0.value) }
    }

    /// The Bluetooth mice seen but not adopted for want of Input Monitoring, for the status.
    var waitingForInputMonitoring: [Status.WaitingDevice] {
        guard !permissions.contains(.inputMonitoring) else { return [] }
        return bluetoothMice.filter { sessions[$0.key] == nil }.map {
            Status.WaitingDevice(id: deviceID($0.key), name: $0.device.interface.product)
        }.sorted { $0.id < $1.id }
    }

    /// Whether a Bluetooth HID++ device might be a mouse: a keyboard is not worth asking Input
    /// Monitoring for. The usages its descriptor declares decide first (a Generic Desktop Mouse or
    /// Pointer is a mouse; a Keyboard or Keypad without one is not). Only a device that declares
    /// neither, or nothing, is judged by its name, which is a guess: a name with no keyboard word
    /// passes.
    static func mayBeMouse(product: String, usages: [HIDUsagePair] = []) -> Bool {
        if usages.contains(where: \.isPointing) { return true }
        if usages.contains(where: \.isTyping) { return false }
        let name = product.lowercased()
        return !["keyboard", "keys", "keypad"].contains { name.contains($0) }
    }

    /// Whether some mouse may need to post events (Accessibility): any scope of the top level or
    /// of a device entry binds a control, scrolls smoothly, gives the thumb wheel actions or sets a
    /// modifier key.
    static func postsEvents(_ config: Config) -> Bool {
        config.everyScope.contains {
            !$0.bindings.isEmpty || $0.smoothScroll?.enabled == true || $0.thumbWheel.mode != .scroll
                || $0.modifiers.takesOverWheel
        }
    }

    /// Looks for Logi Options+ again and writes the status if the answer changed, so the notice
    /// appears or clears in place. Called at start, wake, reload, a control change (the menu or
    /// Settings opening, or Logi Options+ being quit from either) and each permission check: one
    /// process-table scan at moments the daemon is awake anyway, never a timer or a poll.
    func recheckLogiOptions() {
        let names = logiOptionsProbe()
        let running = !names.isEmpty
        guard running != logiOptionsRunning else { return }
        logiOptionsRunning = running
        if running {
            Log.error("Logi Options+ is running (\(names.joined(separator: ", "))) and will fight PureMouse over the mouse; "
                      + "quit it, or remove its login item and uninstall it")
        } else {
            Log.info("Logi Options+ is no longer running")
        }
        statusChanged()
    }

    /// A fresh child process (`puremouse permissions`) sees new grants that this one cannot. While
    /// a permission needed now is missing, ask one from time to time; when it is granted, quit
    /// cleanly and let launchd start PureMouse again with it. Asking stops after
    /// `permissionPollLength`, so a declined permission does not cost a process a minute forever;
    /// wake, reload, a menu request and a new Bluetooth mouse start it again. Only under launchd
    /// (parent pid 1): an instance run from a terminal would not come back.
    private func pollPermissions() {
        guard !shuttingDown, !missingPermissions.isEmpty, getppid() == 1,
              let executable = Bundle.main.executableURL else { return }
        permissionPollEnd = ContinuousClock.now + Self.permissionPollLength
        guard permissionPoll == nil else { return }  // already asking: it now asks for longer
        permissionPoll = Task {
            defer { permissionPoll = nil }
            var delay = 2
            while !shuttingDown, ContinuousClock.now < permissionPollEnd {
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 60)
                recheckLogiOptions()
                let missing = missingPermissions
                guard !missing.isEmpty else { return }  // no longer needed, say after a reload
                if !(await Self.permissions(checkedBy: executable)).intersection(missing).isEmpty {
                    Log.info("permission granted; restarting to apply it")
                    shutdown()
                    return
                }
            }
        }
    }

    private static func permissions(checkedBy executable: URL) async -> Permissions {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = ["permissions"]
            process.standardOutput = FileHandle.nullDevice
            process.terminationHandler = { continuation.resume(returning: Permissions(rawValue: $0.terminationStatus)) }
            do { try process.run() } catch { continuation.resume(returning: []) }
        }
    }

    // MARK: Interfaces

    private func attached(_ interface: HIDInterface) {
        Log.info("found \(interface.product) (\(interface.transport))")
        let id = ObjectIdentifier(interface)
        interfaceNumbers[id] = nextInterfaceNumber
        nextInterfaceNumber += 1
        if interface.isReceiver {
            interfaceTasks[id] = Task {
                // Before the slots are scanned, so a mouse connecting meanwhile is announced.
                if await !enableNotifications(interface), !Task.isCancelled { retryNotifications(interface) }
                for slot in UInt8(1)...6 {
                    guard !Task.isCancelled else { return }
                    await adoptRetrying(listen(interface, index: slot))
                }
            }
        } else {
            let device = listen(interface, index: directDeviceIndex)
            Task { await adoptRetrying(device) }
            // A Bluetooth mouse needs Input Monitoring: ask now, and let the menu say it is waiting.
            requestPermissions()
            pollPermissions()
            statusChanged()
        }
    }

    private func detached(_ interface: HIDInterface) {
        Log.info("lost \(interface.product)")
        let id = ObjectIdentifier(interface)
        interfaceTasks.removeValue(forKey: id)?.cancel()
        notificationRetries.removeValue(forKey: id)?.cancel()
        notifying.remove(id)
        cancelRetries { $0.interface == id }
        for (key, session) in sessions where key.interface == id {
            session.close()
            sessions[key] = nil
        }
        for (key, endpoint) in endpoints where key.interface == id {
            endpoint.close()
            endpoints[key] = nil
        }
        ignored = ignored.filter { $0.interface != id }
        slotProducts = slotProducts.filter { $0.key.interface != id }
        replacementsDue = replacementsDue.filter { $0.interface != id }
        interfaceNumbers[id] = nil
        statusChanged()
    }

    /// Turns on a receiver's connection notifications, without which a mouse asleep at attach is
    /// never adopted. Returns whether they are on; false too while another attempt is under way.
    private func enableNotifications(_ interface: HIDInterface) async -> Bool {
        let id = ObjectIdentifier(interface)
        guard !notifying.contains(id) else { return true }
        guard enablingNotifications.insert(id).inserted else { return false }
        defer { enablingNotifications.remove(id) }
        let receiver = HIDPPDevice(interface: interface, index: directDeviceIndex)
        defer { receiver.close() }
        do {
            try await Receiver.enableNotifications(receiver)
        } catch {
            Log.error("\(interface.product): enabling connection notifications failed: \(error)")
            return false
        }
        // Not for a receiver unplugged meanwhile.
        if monitor.interfaces.contains(where: { $0 === interface }) { notifying.insert(id) }
        return true
    }

    /// Tries a receiver's notifications again on `Backoff.adoption` unless they are on or already
    /// being retried; after that, wake and resume start it again. Only for an attached receiver
    /// while adopting; detach, pause and shutdown cancel it.
    private func retryNotifications(_ interface: HIDInterface) {
        let id = ObjectIdentifier(interface)
        guard interfaceNumbers[id] != nil, accepting, !notifying.contains(id), notificationRetries[id] == nil
        else { return }
        notificationRetries[id] = Task {
            defer { if !Task.isCancelled { notificationRetries[id] = nil } }
            await Backoff.adoption.retry {
                guard !Task.isCancelled, accepting else { return false }
                return await !enableNotifications(interface)
            }
        }
    }

    private func cancelNotificationRetries() {
        notificationRetries.values.forEach { $0.cancel() }
        notificationRetries = [:]
    }

    private func retryMissingNotifications() {
        for interface in monitor.interfaces where interface.isReceiver { retryNotifications(interface) }
    }

    /// Starts listening on a device index. Until a session adopts it, a receiver slot only
    /// watches for its device connecting.
    func listen(_ interface: any HIDPPTransport, index: UInt8) -> HIDPPDevice {
        let device = HIDPPDevice(interface: interface, index: index)
        endpoints[Key(device)] = device
        watch(device)
        return device
    }

    /// Routes an endpoint's events to the daemon, as when no session owns it.
    private func watch(_ device: HIDPPDevice) {
        device.onEvent = { [weak self, weak device] report in
            guard let self, let device,
                  Receiver.isConnectionNotification(report, onReceiver: device.interface.isReceiver) else { return }
            self.slotAnnounced(device, report)
        }
    }

    /// A connection notification for a slot with no session. A different device in the slot
    /// (say a mouse paired where a keyboard was) is identified afresh on a new endpoint even if
    /// the slot was ignored; the first notification after attach re-checks an ignored device once.
    /// While quitting or paused (not `accepting`) a different device only has its product recorded:
    /// a pause's restores may still be using the endpoint, so it is replaced after they finish.
    private func slotAnnounced(_ device: HIDPPDevice, _ report: Report) {
        let key = Key(device)
        var device = device
        if let product = Receiver.productID(report), slotProducts[key] != product {
            ignored.remove(key)
            if productAnnounced(product, key) {
                guard accepting else {
                    replacementsDue.insert(key)
                    return
                }
                device = replaceEndpoint(device)
            }
        }
        guard Receiver.isLinkEstablished(report) else { return }
        Task { [device] in await adoptRetrying(device) }
    }

    /// A connection notification for a slot with a session (`Session.onConnection`). A different
    /// device there retires the session, as if its mouse had gone, and is adopted afresh on a new
    /// endpoint. A mouse adopted before the slot's product was known, and keyed by its product,
    /// gets its key when it next links up, with a session on that key's settings in place of this
    /// one. While quitting or paused (not `accepting`) it only records the product: the session
    /// may already be in a restore's snapshot, so nothing replaces or configures it. Returns
    /// whether it dealt with the announcement, so the session does nothing more with it.
    private func sessionSlotAnnounced(_ session: Session, _ report: Report) -> Bool {
        let key = Key(session.device)
        guard sessions[key] === session, let product = Receiver.productID(report) else { return false }
        let isNewDevice = productAnnounced(product, key)
        guard accepting else { return true }
        guard isNewDevice else {
            let identity = session.identity.keyed(byProduct: product)
            guard identity != session.identity, Receiver.isLinkEstablished(report) else { return false }
            Log.info("\(session.name): model=\(identity.deviceKey ?? "unknown") from its slot's pid=\(String(format: "0x%04x", product))")
            replace(session, at: key, identity: identity, keepingLiveDPI: Self.keepsLiveDPI(
                config.forDevice(session.deviceKey), config.forDevice(identity.deviceKey)))
            return true
        }
        Log.info("\(session.name): a different device (pid=\(String(format: "0x%04x", product))) is in its slot")
        let device = replaceEndpoint(session.device)
        if Receiver.isLinkEstablished(report) { Task { await adoptRetrying(device) } }
        return true
    }

    /// Reads again the identity of a session whose 0x0003 read got no answer, once after a
    /// configure that succeeded (`Session.resolveIdentity`). An answer, an error among them, ends
    /// it and replaces the session with one on the settings for the key it gives, as a slot
    /// announcement does; no answer leaves it for the next configure or reload. No timer, no loop.
    private func resolveIdentity(of session: Session) async {
        let key = Key(session.device)
        var identity = await Identification.read(session.device, kind: session.kind, productID: productID(of: session.device))
        guard !identity.unresolved, !session.finished, accepting, sessions[key] === session else { return }
        // The slot may have announced its product while we were asking.
        identity = current(identity, on: session.device)
        Log.info("\(session.name): model=\(identity.deviceKey ?? "unknown") read after the first attempt failed")
        replace(session, at: key, identity: identity, keepingLiveDPI: Self.keepsLiveDPI(
            config.forDevice(session.deviceKey), config.forDevice(identity.deviceKey)))
    }

    /// `identity` completed with the product its slot has announced since it was read, so an
    /// answer that arrived before the announcement is not left without its key.
    private func current(_ identity: Identification, on device: HIDPPDevice) -> Identification {
        productID(of: device).map { identity.keyed(byProduct: $0) } ?? identity
    }

    /// The product ID `Identification` keys by when the mouse has no model ID: the slot's for a
    /// receiver, else the interface's.
    private func productID(of device: HIDPPDevice) -> UInt16? {
        device.interface.isReceiver ? slotProducts[Key(device)] : UInt16(exactly: device.interface.productID)
    }

    /// Records the wireless product ID announced in a slot; true when it names a different device
    /// from the one known there.
    private func productAnnounced(_ product: UInt16, _ key: Key) -> Bool {
        Self.isNewDevice(known: slotProducts.updateValue(product, forKey: key), announced: product)
    }

    /// Only a change between two known products is a new device: the first announcement after
    /// attach names whatever was already there.
    static func isNewDevice(known: UInt16?, announced: UInt16) -> Bool {
        known.map { $0 != announced } ?? false
    }

    /// Closes a receiver slot's endpoint, with its session and retry, and listens there afresh:
    /// nothing learned about the old device (feature indices, DPI list, diversion, that it was
    /// no mouse) carries over.
    private func replaceEndpoint(_ device: HIDPPDevice) -> HIDPPDevice {
        let key = Key(device)
        ignored.remove(key)
        cancelRetries { $0 == key }
        sessions.removeValue(forKey: key)?.close()
        device.close()  // before `listen`, whose subscription it would otherwise remove
        statusChanged()
        return listen(device.interface, index: device.index)
    }

    /// Adopts an endpoint. A device that does not answer, perhaps still waking, pairing or busy
    /// with another request, is tried again on its backoff. A receiver slot is then left, so idle
    /// cost stays zero: it announces its device when it connects. A Bluetooth mouse has no
    /// connection notifications, so it keeps being tried once a minute (`Backoff.bluetooth`).
    /// Resume, wake and reload try every endpoint again. Attach, those and connection
    /// notifications share the endpoint's one retry; pause, detach and shutdown cancel it.
    func adoptRetrying(_ device: HIDPPDevice) async {
        let key = Key(device)
        guard await adopt(device) == .noAnswer, retries[key] == nil,
              endpoints[key] === device, accepting else { return }
        // Without Input Monitoring a Bluetooth mouse's replies never arrive, so trying again would
        // only spin; a grant restarts PureMouse (`pollPermissions`).
        guard device.interface.isReceiver || permissions.contains(.inputMonitoring) else { return }
        retries[key] = Task {
            // A cancelled retry was already removed, perhaps replaced by a newer one.
            defer { if !Task.isCancelled { retries[key] = nil } }
            let backoff = device.interface.isReceiver ? Backoff.adoption : Backoff.bluetooth
            await backoff.retry(sleep: environment.adoptionSleep) {
                guard endpoints[key] === device, accepting else { return false }
                return await adopt(device) == .noAnswer
            }
        }
    }

    private func cancelRetries(where matches: (Key) -> Bool = { _ in true }) {
        for (key, retry) in retries where matches(key) {
            retry.cancel()
            retries[key] = nil
        }
    }

    /// Creates a session if the endpoint is an awake HID++ 2.0 device `gates` lets in.
    func adopt(_ device: HIDPPDevice) async -> Adoption {
        let key = Key(device)
        guard sessions[key] == nil else { return .adopted }
        guard !ignored.contains(key) else { return .notAMouse }
        guard accepting else { return .stopped }
        let id = ObjectIdentifier(device)
        guard endpoints[key] === device, adopting.insert(id).inserted else { return .noAnswer }
        defer { adopting.remove(id) }
        let result = await identify(device)
        // A slot's endpoint replaced meanwhile (a different device paired there) is not this one's
        // to judge: the answer was about the old device.
        guard endpoints[key] === device else { return .stopped }
        if result == .notAMouse { ignored.insert(key) }
        return result
    }

    private func identify(_ device: HIDPPDevice) async -> Adoption {
        let key = Key(device)
        if let result = Self.adoption(for: await device.ping()) { return result }
        // The type is read first, so a keyboard is asked nothing more once the gate refuses it. A
        // device that answers without a type is judged by its features; one that does not
        // answer is retried, not judged.
        let kind: DeviceName.Kind?
        let controls: [ReprogControls.Control]
        do {
            do {
                kind = try await DeviceName.kind(device)
            } catch where Session.isDeviceAnswer(error) {
                kind = nil
            }
            let hasControls = try await device.hasFeature(ReprogControls.id)
            var hasDPI = try await device.hasFeature(AdjustableDPI.id)
            if !hasDPI { hasDPI = try await device.hasFeature(ExtendedDPI.id) }
            guard Self.gates(kind: kind, hasControls: hasControls, hasDPI: hasDPI) else { return .notAMouse }
            controls = hasControls ? try await ReprogControls.controls(device) : []
        } catch {
            return .noAnswer
        }
        let pid = productID(of: device)
        let name = (try? await DeviceName.get(device)).flatMap { $0.isEmpty ? nil : $0 } ?? "device \(device.index)"
        var identity = await Identification.read(device, kind: kind, productID: pid)
        let pidLabel = pid.map { String(format: "0x%04x", $0) } ?? "unknown"
        // The device may have gone, or the daemon paused or begun quitting, while we were asking.
        guard accepting else { return .stopped }
        guard endpoints[key] === device, sessions[key] == nil else { return .noAnswer }
        identity = current(identity, on: device)
        Log.info("adopting \(name) pid=\(pidLabel) model=\(identity.deviceKey ?? "unknown") on \(device.interface.product) index \(device.index)")
        let session = Session(device: device, name: name, identity: identity, id: deviceID(key), controls: controls,
                              config: config.forDevice(identity.deviceKey),
                              inheriting: Session.Inherited(fresh: true, away: handingOff), environment: environment)
        add(session, key)
        return .adopted
    }

    /// Whether a device is a mouse PureMouse configures, whatever the config binds. A mouse or
    /// trackball is; so is any device with adjustable DPI (0x2201 or 0x2202). Without a type
    /// (the read failed or named none) a control list (0x1B04) is enough. Keyboards, numpads,
    /// presenters, remotes and receivers report 0x1B04 too, and are left alone for it.
    static func gates(kind: DeviceName.Kind?, hasControls: Bool, hasDPI: Bool) -> Bool {
        if hasDPI { return true }
        switch kind {
        case .mouse, .trackball: return true
        case nil: return hasControls
        default: return false
        }
    }

    private func deviceID(_ key: Key) -> String {
        "\(interfaceNumbers[key.interface] ?? 0)-\(key.index)"
    }

    private func add(_ session: Session, _ key: Key) {
        sessions[key] = session
        session.onChange = { [weak self] in self?.statusChanged() }
        session.resolveIdentity = { [weak self] in await self?.resolveIdentity(of: $0) }
        if session.device.interface.isReceiver {
            session.onConnection = { [weak self, unowned session] in self?.sessionSlotAnnounced(session, $0) ?? false }
        }
        if capture?.state == .listening, Self.targets(captureDevice, session) { beginCapture(session) }
        session.configure()
        statusChanged()
    }

    // MARK: Reconfiguration

    private func reconfigureAll() {
        // The settings are reapplied at once; the retries cover a mouse still waking
        // (`SessionEnvironment.live`). Only what looks for new endpoints waits for the Bluetooth
        // stack to settle.
        sessions.values.forEach { $0.configureAfterWake() }
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard !shuttingDown else { return }
            retryMissingNotifications()
            pollPermissions()
            recheckLogiOptions()
            await adoptStragglers()
        }
    }

    /// Retries endpoints that answered nothing earlier, such as a mouse asleep at attach time,
    /// after replacing those whose slot announced a different device while not `accepting`.
    private func adoptStragglers() async {
        if accepting {
            for key in replacementsDue {
                if let endpoint = endpoints[key] { _ = replaceEndpoint(endpoint) }
            }
            replacementsDue = []
        }
        for (key, endpoint) in endpoints where sessions[key] == nil {
            await adoptRetrying(endpoint)
        }
    }

    /// The watched config file may have changed: reload if its bytes did.
    private func configFileChanged() {
        guard (try? Data(contentsOf: configURL)) != configBytes else { return }
        Log.info("config file changed")
        reload()
    }

    func reload() {
        guard !shuttingDown else { return }
        defer { statusChanged() }
        recheckLogiOptions()
        let previous = config
        let wasHandingOff = handingOff
        guard loadConfig() else {
            Log.error("reload failed; keeping previous config")
            return
        }
        Log.info("config reloaded")
        endCapture(.cancelled)
        ignored = []
        for (key, old) in sessions {
            replace(old, at: key, identity: old.identity, keepingLiveDPI: Self.keepsLiveDPI(
                previous.forDevice(old.deviceKey), config.forDevice(old.deviceKey)))
        }
        if handingOff != wasHandingOff {
            // The replacements already start in the new state; this only logs it.
            handOffChanged(from: wasHandingOff)
        }
        pollPermissions()
        Task { await adoptStragglers() }
    }

    /// Closes `old` and adds a session in its place with `identity` and the settings for its key,
    /// inheriting `old`'s state (`Session.inheritance`); the DPI `cycleDPI` picked only when
    /// `keepingLiveDPI`.
    private func replace(_ old: Session, at key: Key, identity: Identification, keepingLiveDPI: Bool) {
        old.close()
        var inherited = old.inheritance
        // A changed `dpi` or `dpiPresets` is a new request, so a mouse that refused DPI is tried again.
        if !keepingLiveDPI {
            inherited.state.liveDPI = nil
            inherited.state.dpiRefused = false
        }
        inherited.away = handingOff
        inherited.diversionAfter = old.diversionEnd
        add(Session(device: old.device, name: old.name, identity: identity, id: old.id,
                    controls: Array(old.controls.values), config: config.forDevice(identity.deviceKey),
                    inheriting: inherited, environment: environment), key)
    }

    /// A DPI picked by `cycleDPI` lasts until the mouse's configured DPI or presets change: from
    /// `before` to `after`, each resolved for its device key (`Config.forDevice`).
    static func keepsLiveDPI(_ before: Config, _ after: Config) -> Bool {
        before.dpi == after.dpi && before.dpiPresets == after.dpiPresets
    }

    /// Restores every mouse to native behaviour, then exits. Gives up after `shutdownDeadline` so
    /// a sleeping mouse cannot hold up logout; it resets itself on its next reconnect anyway.
    private func shutdown() {
        guard let (restoring, deadline) = quit() else { return }
        Task {
            await restoring.value
            exitReporting()
        }
        Task {
            try? await Task.sleep(for: deadline)
            Log.error("restore timed out")
            exitReporting()
        }
    }

    /// `shutdown` short of exiting, so tests can run it: stops adopting and restores every mouse,
    /// alongside the pauses still restoring. Returns that restore and how long quitting waits for
    /// it; nil when already quitting.
    func quit() -> (restoring: Task<Void, Never>, deadline: Duration)? {
        guard !shuttingDown else { return nil }
        shuttingDown = true
        Log.info("quitting")
        universalControl?.stop()
        cancelRetries()
        cancelNotificationRetries()
        let all = Array(sessions.values)
        let deadline = Self.shutdownDeadline(restoreSteps: Self.restoreSteps(
            quitting: all.map(\.restoreSteps), pausing: Array(pauseRestoreSteps.values)))
        let restoring = Task { [pausing] in
            await withTaskGroup(of: Void.self) { group in
                for session in all { group.addTask { await session.restore() } }
                if let pausing { group.addTask { await pausing.value } }
            }
        }
        return (restoring, deadline)
    }

    /// The restore steps quitting must allow for: the mice restore side by side, alongside the
    /// pauses still restoring, which run one after another (`pausing` chains them).
    static func restoreSteps(quitting: [Int], pausing: [Int]) -> Int {
        max(quitting.max() ?? 0, pausing.reduce(0, +))
    }

    /// How long quitting waits for the mice to be handed back: time for every attempt of every step
    /// of the longest restore to time out (mice restore side by side), within 2 to 5 seconds.
    static func shutdownDeadline(restoreSteps: Int) -> Duration {
        min(max(Session.restoreTimeout * (restoreSteps * Session.restoreAttempts) + .seconds(1), .seconds(2)), .seconds(5))
    }

    /// The final status, `running: false`, is the last thing written.
    private func exitReporting() -> Never {
        exiting = true
        channel?.writeNow()
        exit(0)
    }
}

/// Calls `onWake` after the system wakes from sleep.
@MainActor
final class PowerObserver {
    private let onWake: () -> Void
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    fileprivate var rootPort: io_connect_t = 0

    init(onWake: @escaping () -> Void) {
        self.onWake = onWake
        let context = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(context, &port, { ctx, _, message, argument in
            MainActor.assumeIsolated {
                let observer = Unmanaged<PowerObserver>.fromOpaque(ctx!).takeUnretainedValue()
                observer.received(message, argument)
            }
        }, &notifier)
        if let port { IONotificationPortSetDispatchQueue(port, .main) }
    }

    private func received(_ message: natural_t, _ argument: UnsafeMutableRawPointer?) {
        // iokit_common_msg() values; the C macros are not imported into Swift.
        let canSystemSleep: natural_t = 0xE000_0270, systemWillSleep: natural_t = 0xE000_0280
        let systemHasPoweredOn: natural_t = 0xE000_0300
        switch message {
        case canSystemSleep, systemWillSleep:
            // Sleep must be acknowledged or the system waits for a timeout.
            IOAllowPowerChange(rootPort, Int(bitPattern: argument))
        case systemHasPoweredOn:
            onWake()
        default:
            break
        }
    }
}

/// When to try an endpoint again after it did not answer: after each delay in turn, then never.
struct Backoff {
    var delays: [Duration]

    /// 15 s in all, then left to a connection notification, attach, resume, wake or reload.
    static let adoption = Backoff(delays: [1, 2, 4, 8].map { .seconds($0) })

    /// The same start, then once a minute for about 16 hours: an attached Bluetooth mouse that is
    /// still waking or pairing announces nothing when it is ready.
    static let bluetooth = Backoff(
        delays: adoption.delays + Array(repeating: .seconds(60), count: 1000))

    /// Sleeps each delay and then calls `attempt`, until `attempt` returns false (nothing more
    /// to try), the delays run out or the task is cancelled.
    func retry(isolation: isolated (any Actor)? = #isolation,
               sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
               _ attempt: () async -> Bool) async {
        for delay in delays {
            do { try await sleep(delay) } catch { return }
            guard !Task.isCancelled, await attempt() else { return }
        }
    }
}

/// Pausing from the menu bar app. No mouse is adopted while paused, nor until the restore a pause
/// began has finished, even if resumed meanwhile: a new session must not configure a mouse that
/// is still being handed back.
struct PauseGate {
    private(set) var paused = false
    private var restoring = false
    private var generation = 0

    var allowsAdoption: Bool { !paused && !restoring }

    /// Returns the pause's generation, for `restored`.
    mutating func pause() -> Int {
        paused = true
        restoring = true
        generation += 1
        return generation
    }

    /// The restore for pause `generation` finished. True when the mice should be adopted now;
    /// false if paused again since (that pause's restore decides).
    mutating func restored(_ generation: Int) -> Bool {
        guard generation == self.generation else { return false }
        restoring = false
        return !paused
    }

    /// True when the mice should be adopted now; false while a restore is still running (its
    /// `restored` adopts them).
    mutating func resume() -> Bool {
        paused = false
        return !restoring
    }
}
