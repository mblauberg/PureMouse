import Foundation
import PureMouseKit

/// Config settings with meaning beyond one key.
extension ConfigTree {
    /// Smooth scrolling is on unless `smoothScroll.enabled` is false: the default set has it on.
    public var smoothScrollEnabled: Bool {
        get { bool(["smoothScroll", "enabled"]) != false }
        set {
            // Off keeps the tuning, so turning it back on restores the same feel. On removes the
            // key, since on is the default.
            set(newValue ? nil : false, at: ["smoothScroll", "enabled"])
        }
    }

    /// Handing the mouse back while the pointer is on another Mac; on unless `universalControl.handOff`
    /// is false. On removes the key, since it is the default.
    public var universalControlHandOff: Bool {
        get { bool(["universalControl", "handOff"]) != false }
        set { set(newValue ? nil : false, at: ["universalControl", "handOff"]) }
    }

    public var dpiPresets: [Int] {
        get { (self[["dpiPresets"]] as? [Any])?.compactMap { ($0 as? NSNumber)?.intValue } ?? [] }
        set { set(newValue.isEmpty ? nil : newValue, at: ["dpiPresets"]) }
    }

    public var feel: Feel {
        Feel.matching(acceleration: double(["smoothScroll", "acceleration"]),
                      smoothingMs: double(["smoothScroll", "smoothingMs"]))
    }

    /// The Feel segment selected: none while the values match no preset.
    public var feelSelection: Feel? { feel == .custom ? nil : feel }

    /// Restore Defaults on Mouse › Buttons: every button, its directions, and the gesture distance
    /// and repeat, back to the default set (`layered()`). App settings stay.
    public mutating func restoreButtonDefaults() {
        set(nil, at: ["buttons"])
        set(nil, at: ["gesture"])
    }

    /// Restore Defaults on Mouse › Scrolling, Advanced… included: smooth scrolling and its tuning,
    /// the main wheel, and the thumb wheel's keys that Scrolling shows. Any other key under
    /// `thumbWheel`, and app settings, stay.
    public mutating func restoreScrollingDefaults() {
        set(nil, at: ["smoothScroll"])
        set(nil, at: ["scrollWheel"])
        set(nil, at: ["modifiers"])
        for key in ["inverted", "reversed"] + ThumbWheelChoice.keys { set(nil, at: ["thumbWheel", key]) }
    }

    public mutating func apply(_ feel: Feel) {
        guard let values = feel.values else { return }
        set(values.acceleration, at: ["smoothScroll", "acceleration"])
        set(values.smoothingMs, at: ["smoothScroll", "smoothingMs"])
    }

    /// The keys in `buttons` that spell a control: the daemon accepts a name or a hex ID for the same
    /// control ("back", "0x0053", "53"), so a hand-written file may hold several. In sorted order,
    /// as the decoder reads them. Just `button` for a name that is no control (the decoder skips it).
    /// `scope` is where `buttons` lives: the top level, an app or a device.
    func buttonAliases(_ button: String, in scope: ConfigScope = .global) -> [String] {
        guard let cid = NamedButton.cid(forKey: button),
              let buttons = self[entryPrefix(for: scope) + ["buttons"]] as? [String: Any] else { return [button] }
        let aliases = buttons.keys.sorted().filter { NamedButton.cid(forKey: $0) == cid }
        return aliases.isEmpty ? [button] : aliases
    }

    /// The key in `buttons` that holds a control's binding. When several spell the control, the one
    /// the decoder keeps: the last in sorted order whose value is not null (`Config.decodeButtons`),
    /// so a hand-written hex key is read and edited in place rather than shadowed by a second key.
    /// Without one, `button` itself.
    func buttonKey(_ button: String, in scope: ConfigScope = .global) -> String {
        let buttons = self[entryPrefix(for: scope) + ["buttons"]] as? [String: Any]
        let aliases = buttonAliases(button, in: scope)
        return aliases.last { !(buttons?[$0] is NSNull) } ?? aliases.last ?? button
    }

    /// Gives a control back to the wider scope, or to the mouse at the top level: removes every key
    /// that spells it, since one left behind would apply in its place.
    private mutating func removeButton(_ button: String, in scope: ConfigScope) {
        for key in buttonAliases(button, in: scope) { set(nil, at: ["buttons", key], in: scope) }
    }

    /// The binding `scope` itself sets for a button (`.standard` when it sets none), not what
    /// applies there: for that, `resolved(["buttons", button], in:)`.
    /// `"default"` at the top level reads as `.standard` there: both are Mouse Default.
    public func binding(_ button: String, in scope: ConfigScope = .global) -> ButtonAction {
        let action = ButtonAction(json: self[entryPrefix(for: scope) + ["buttons", buttonKey(button, in: scope)]])
        return action == .mouseDefault && scope == .global ? .standard : action
    }

    /// A trigger's JSON as its row reads it: `scroll` is Hold and Scroll, the rest actions.
    static func triggerValue(_ json: Any?, _ trigger: String) -> ButtonAction {
        trigger == "scroll" ? ButtonAction.holdAndScroll(json: json) ?? .standard : ButtonAction(json: json)
    }

    public func gestureBinding(_ button: String, _ direction: String, in scope: ConfigScope = .global) -> ButtonAction {
        Self.triggerValue(self[entryPrefix(for: scope) + ["buttons", buttonKey(button, in: scope), direction]], direction)
    }

    /// Binds a button to a bare action, which replaces its whole binding (the Click row writes
    /// through `bindClick`, which keeps the other triggers). `.gesture` is Hold and Move
    /// (`bindHoldAndMove`).
    public mutating func bind(_ button: String, to binding: ButtonAction, in scope: ConfigScope = .global) {
        if binding == .standard || (binding == .mouseDefault && scope == .global) {
            removeButton(button, in: scope)
            // At the top level, Mouse Default over a control the default set binds is a value of
            // its own: with no key the default set's binding applies.
            if scope == .global, Self.defaultBinding(for: button) != nil {
                set(Config.Binding.nativeValue, at: ["buttons", button])
            }
            return
        }
        let button = buttonKey(button, in: scope)
        let path = ["buttons", button]
        switch binding {
        case .standard: break
        // Native on a mouse or in an app while a wider scope binds the button; the top level has
        // no wider scope, so there the key is just removed (above).
        case .mouseDefault: set(Config.Binding.nativeValue, at: path, in: scope)
        case .named(let name): set(name, at: path, in: scope)
        case .keys, .run, .open, .runShortcut, .insertText, .appleScript, .menuItem, .sequence, .haptic, .switchComputer:
            set(binding.json, at: path, in: scope)
        case .gesture: bindHoldAndMove(button, in: scope)
        case .holdAndScroll: break  // a hold form (`bindTrigger`), not a binding of its own
        }
    }

    /// Binds one direction of a gesture button. At the top level a missing direction does nothing
    /// (or, on the gesture button, does what the default set says), so "Do Nothing" removes the key
    /// unless it is the last one, and is written as `"none"` where the default set sets the direction. In a device (or app) a missing
    /// direction takes the top level's, so "Do Nothing" is written as given, and only `.standard`
    /// removes the key, and the whole binding with its last direction (an empty gesture is not one).
    public mutating func bind(_ button: String, direction: String, to binding: ButtonAction, in scope: ConfigScope = .global) {
        let button = buttonKey(button, in: scope)
        let path = ["buttons", button, direction]
        // A bare action has no triggers to give back; to gain one it becomes a table whose click it
        // is, so the object never mixes an action's keys with a table's (Kit rejects that).
        if let bare = self[entryPrefix(for: scope) + ["buttons", button]], !(bare is NSNull), Self.table(bare) == nil {
            guard binding != .standard else { return }
            // Mouse Default has no click to carry over: the table names none, so a tap stays the mouse's.
            let native = (bare as? String) == Config.Binding.nativeValue
            set(native ? [String: Any]() : ["click": bare], at: ["buttons", button], in: scope)
        }
        let own = self[entryPrefix(for: scope) + ["buttons", button]] as? [String: Any]
        // A direction is Hold and Move, the hold form that replaces `hold` and `scroll`.
        if Gesture.directions.contains(direction), binding != .standard {
            for key in ["hold", "scroll"] where own?[key] != nil { set(nil, at: ["buttons", button, key], in: scope) }
        }
        switch binding {
        case .standard:
            let others = own?.keys.filter { $0 != direction } ?? []
            if scope == .global {
                set(others.isEmpty || defaultsSet(direction, of: button) ? "none" : nil, at: path, in: scope)
            } else if own != nil {
                if others.isEmpty { removeButton(button, in: scope) } else { set(nil, at: path, in: scope) }
            }
        case .named("none") where scope == .global:
            set((own?.keys.filter { $0 != direction } ?? []).isEmpty || defaultsSet(direction, of: button) ? "none" : nil,
                at: path, in: scope)
        case .named(let name): set(name, at: path, in: scope)
        case .keys, .run, .open, .runShortcut, .insertText, .appleScript, .menuItem, .sequence, .haptic, .switchComputer:
            set(binding.json, at: path, in: scope)
        case .gesture, .mouseDefault, .holdAndScroll: break
        }
    }

    /// Whether the default set gives `direction` of the gesture on `button` an action, so that
    /// leaving it out would not do nothing.
    private func defaultsSet(_ direction: String, of button: String) -> Bool {
        guard let gesture = Self.defaultBinding(for: button) as? [String: Any],
              let action = gesture[direction] as? String else { return false }
        return action != "none"
    }
}
