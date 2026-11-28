import Foundation
import PureMouseKit
import HIDPP

/// Which controls and wheels report to PureMouse: capture, diversion, Universal Control hand-off.
extension Session {
    // MARK: Select by pressing

    /// Diverts every pressable control not already bound, so the next press of any control
    /// reaches `onCapture` instead of macOS or an action.
    func beginCapture() {
        guard !finished, capturing == nil else { return }
        let extras = Set(pressable.map(\.cid)).subtracting(bound.keys)
        capturing = extras
        releasing.subtract(extras)
        // A gesture held as capture starts must not act when it is let go.
        held.forgetGesture()
        enqueueDiversion { session in
            try await session.scanStaleDiversions()
            for cid in extras where session.capturing != nil && !session.away {
                try await session.setDiverted(cid, true)
            }
        }
    }

    /// Hands the controls diverted for capture back to macOS.
    func endCapture() {
        guard let extras = capturing else { return }
        capturing = nil
        releasing.formUnion(extras)
        enqueueDiversion { try await $0.releaseAll() }
    }

    /// Releases every control in `releasing`, each independently: one that fails stays there
    /// for the next apply (or `restore`) to retry. Throws the last failure.
    private func releaseAll() async throws {
        try await Independently.each(releasing.sorted(), stopsOn: { self.stops($0) }) { cid in
            do {
                try await setDiverted(cid, false)
                releasing.remove(cid)
            } catch {
                Log.debug("\(name): releasing \(ControlNames.describe(cid)) failed: \(error)")
                throw error
            }
        }
    }

    // MARK: Diversion

    /// A diversion write on this session's behalf; refused once the session is finished.
    private func setDiverted(_ cid: UInt16, _ divert: Bool, rawXY: Bool = false) async throws {
        try ensureOpen()
        guard !persistentControls.contains(cid) else { return }
        try await ReprogControls.setDiverted(device, cid: cid, divert: divert, rawXY: rawXY)
    }

    /// Turns the raw pointer motion of a diverted control off while it is pressed and not a gesture
    /// (`free`), and on again when it is let go. The motion makes a gesture button hold the pointer
    /// still, which only a gesture should do. Queued on the diversion chain, after any change asked
    /// for before it; a failed write is made right by the next apply.
    func setPointerFree(_ cid: UInt16, _ free: Bool) {
        if free { pointerFree.insert(cid) } else { pointerFree.remove(cid) }
        enqueueDiversion { session in
            // Handed back while away, or no longer wanted: the apply that follows sets the control.
            guard !session.away, session.bound[cid] == true else { return }
            try await session.setDiverted(cid, true, rawXY: !free)
        }
    }

    /// Fresh adoption only, on the diversion chain. A control the device answers with an error
    /// is skipped; a timeout or transport failure leaves the scan pending, and controls already
    /// discovered still count toward restore even when a later read fails.
    private func scanStaleDiversions() async throws {
        guard needsDiversionScan else { return }
        for cid in controls.keys.sorted() where isDivertable(cid) && bound[cid] == nil {
            try ensureOpen()
            let reporting: ReprogControls.Reporting
            do {
                reporting = try await ReprogControls.reporting(device, cid: cid)
            } catch where Self.isDeviceAnswer(error) {
                Log.debug("\(name): reading \(ControlNames.describe(cid))'s reporting failed: \(error); skipped")
                continue
            }
            try ensureOpen()
            if reporting.persistent {
                if persistentControls.insert(cid).inserted {
                    Log.info("\(name): \(ControlNames.describe(cid)) is persistently diverted; leaving it unchanged (Logi Options+ may own it)")
                }
                releasing.remove(cid)
            } else if reporting.diverted {
                releasing.insert(cid)
            }
        }
        needsDiversionScan = false
    }

    /// Queues `body` to run after every diversion change asked for before it and before any
    /// asked for after. Diversion state is read when the body runs, so a later change (say
    /// capture ending mid-apply) is made by its own body afterwards rather than raced.
    @discardableResult
    private func enqueueDiversion(_ body: @escaping (Session) async throws -> Void) -> Task<Void, Error> {
        diversion.enqueue {
            try await body(self)
        } onFailure: { [weak self] error in
            guard let self, !self.finished else { return }
            // Usually asleep: the next apply diverts or releases them.
            Log.debug("\(self.name): diversion change failed: \(error)")
        }
    }

    /// Diverts the controls the session wants (`Handoff.wantedControls`) and releases the rest:
    /// those owed a release, and while away the bound and capturing ones too, each independently.
    private func applyDiversion() async throws {
        try await scanStaleDiversions()
        let wanted = Handoff.wantedControls(bound: Set(bound.keys), capturing: capturing, away: away)
        let unwanted = Set(bound.keys).union(capturing ?? []).subtracting(wanted)
        // Each control stands alone; a failed one keeps counting in `divertedControls` (it is
        // owed a release, bound or capturing), so the next apply and `restore` try it again.
        let changes = unwanted.sorted().map { ($0, false) } + wanted.sorted().map { ($0, true) }
        try await Independently.each([nil] + changes.map(Optional.some), stopsOn: { self.stops($0) }) { change in
            guard let (cid, divert) = change else { return try await releaseAll() }
            // A control held now keeps its pointer free: its release (`setPointerFree`) turns the
            // motion back on, so an apply that was waiting when it was pressed must not.
            try await setDiverted(cid, divert, rawXY: divert && bound[cid] == true && !pointerFree.contains(cid))
        }
    }

    // MARK: Universal Control

    /// Hands the wheels and diverted controls back to macOS while the pointer is on another Mac
    /// (`away`), so Universal Control forwards them, and takes them again when it returns. DPI,
    /// SmartShift and the rest stay applied. A change that fails (say the mouse is asleep) is
    /// made by the next apply, which reads `away`.
    func setAway(_ away: Bool) {
        guard !finished, away != self.away else { return }
        self.away = away
        // Nothing half-done is left behind: no glide, no held gesture.
        scroll?.stop()
        dropHeld()
        enqueueDiversion { session in
            try await session.applyInputs(wheels: session.scroll != nil || session.wheelsMayBeDiverted)
        }
    }

    /// Sets the wheels (wheels first, as in `restore`) and then the controls, each step on its
    /// own: a control that fails to release must not keep the wheels from being handed back.
    func applyInputs(wheels: Bool) async throws {
        try await Independently.each(wheels ? [true, false] : [false], stopsOn: { self.stops($0) }) { isWheels in
            if isWheels { try await applyWheels() } else { try await applyDiversion() }
        }
    }

    // MARK: Wheels

    /// With smooth scrolling, both wheels report to PureMouse at full resolution and direction is
    /// handled in software; thumb-wheel actions take the thumb wheel alone. Otherwise they report
    /// as ordinary HID scrolling (Logi Options+ leaves them diverted, which would leave them dead
    /// without it), inverted in hardware.
    private func applyWheels() async throws {
        try ensureOpen()
        // Taking the wheels over without permission to post scroll events would silence them.
        let accessibility = environment.canPostEvents
        let takeOver = Handoff.wheelsDiverted(scrolling: scroll != nil, accessibility: accessibility, away: away)
        // The main wheel comes too for smooth scrolling and for Hold and Scroll.
        let mainWheel = takeOver && (smoothAnywhere || holdScrolls)
        // Set before diverting, so `restore` hands them back even if a write below fails.
        if takeOver { wheelsMayBeDiverted = true }
        // Each wheel stands alone: a main wheel that times out must not leave the thumb wheel diverted.
        try await Independently.each(Wheel.allCases, stopsOn: { self.stops($0) }) {
            try await applyWheel($0, takeOver: takeOver, mainWheel: mainWheel)
        }
        // Reached only when both were set, so a wheel that failed still counts as maybe diverted.
        let hasNoWheels = Wheel.allCases.allSatisfy { device.knownPresence(of: $0.feature) == false }
        if !takeOver || hasNoWheels { wheelsMayBeDiverted = false }
        if scroll != nil && !accessibility && !hasNoWheels {
            Log.error("\(name): no Accessibility permission; leaving the wheels native")
        }
        if smoothAnywhere, scrollsSmoothly == false, !notchedRefused { notice(.smoothScrollUnsupported, Self.smoothScrollUnsupported) }
    }

    /// Said once per session when smooth scrolling is configured and the mouse has none of the
    /// features the main wheel is taken over through (`Wheel.mainWheels`).
    static let smoothScrollUnsupported = "smooth scrolling needs HID++ 0x2121 or 0x2130, which this mouse lacks; its wheel scrolls natively"

    /// The wheels PureMouse takes over, each through one feature. A mouse has one main wheel:
    /// the high-resolution one (0x2121) whenever it has it, else the notched one (0x2130).
    enum Wheel: CaseIterable {
        case main, notched, thumb

        var feature: UInt16 {
            switch self {
            case .main: HiResWheel.id
            case .notched: LowResWheel.id
            case .thumb: ThumbWheel.id
            }
        }

        static let mainWheels: [Wheel] = allCases.filter { $0 != .thumb }
    }

    /// Whether the main wheel is the notched one: 0x2130 present and no 0x2121 to take precedence.
    func hasNotchedMainWheel() async throws -> Bool {
        if try await device.hasFeature(HiResWheel.id) { return false }
        return try await device.hasFeature(Wheel.notched.feature)
    }

    /// The main wheel reports to PureMouse only for smooth scrolling and Hold and Scroll
    /// (`mainWheel`); the thumb wheel whenever the wheels are taken over (those, or thumb-wheel
    /// actions).
    private func applyWheel(_ wheel: Wheel, takeOver: Bool, mainWheel smooth: Bool) async throws {
        switch wheel {
        case .main:
            guard try await device.hasFeature(wheel.feature) else { return }
            var inverted = false
            if smooth {
                wheelMultiplier = try await HiResWheel.multiplier(device)
            } else if let configured = config.scrollWheel?.inverted {
                inverted = configured
            } else {
                inverted = try await HiResWheel.mode(device).inverted  // not configured: keep
            }
            try ensureOpen()
            try await HiResWheel.setMode(device, .init(diverted: smooth, highResolution: smooth, inverted: inverted))
        case .notched:
            // The notched wheel has no mode but reporting, and no direction in hardware.
            guard try await hasNotchedMainWheel() else { return }
            try ensureOpen()
            if smooth {
                guard !notchedRefused else { return }
                try await LowResWheel.setDiverted(device, true)
                try ensureOpen()
                // A mouse that does not report diverted afterwards still scrolls natively: it is
                // left alone, and smooth scrolling is not offered for it.
                guard try await LowResWheel.diverted(device) else {
                    notchedRefused = true
                    Log.error("\(name): the notched wheel does not report to PureMouse after asking; it scrolls natively")
                    changed()
                    return
                }
            } else if try await LowResWheel.diverted(device) {
                // Left so by a previous process: owed a hand-back until the mouse confirms it,
                // however the write below ends.
                wheelsMayBeDiverted = true
                try ensureOpen()
                try await LowResWheel.setDiverted(device, false)
                try ensureOpen()
                guard try await !LowResWheel.diverted(device) else {
                    Log.error("\(name): the notched wheel still reports to PureMouse after handing it back")
                    throw HIDPPError.malformedResponse
                }
            }
        case .thumb:
            guard try await device.hasFeature(wheel.feature) else { return }
            var inverted = false
            if takeOver {
                thumbInfo = try await ThumbWheel.info(device)
            } else if let configured = config.thumbWheel?.inverted {
                inverted = configured
            } else {
                inverted = try await ThumbWheel.reporting(device).inverted
            }
            try ensureOpen()
            try await ThumbWheel.setReporting(device, .init(diverted: takeOver, inverted: inverted))
        }
    }
}
