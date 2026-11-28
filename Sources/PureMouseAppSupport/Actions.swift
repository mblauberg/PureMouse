import Foundation
import PureMouseKit

/// What a button (or a gesture direction) is bound to, as the config JSON says.
public enum ButtonAction: Equatable, Sendable {
    /// No key: the button works as the mouse does without PureMouse; on a mouse or in an app, the
    /// wider scope's binding applies.
    case standard
    /// The key `"default"` (`Config.Binding.nativeValue`) on a mouse or in an app: the button works
    /// as the mouse does without PureMouse there, whatever the wider scope binds. At the top
    /// level it is the same as `.standard`, and is never written.
    case mouseDefault
    case named(String)
    case keys(String)
    /// The shell command `{"run": …}` runs, as written: Run Script's Shell.
    case run(String)
    /// What `{"open": …}` opens, as written: an app's bundle ID, a path or a web address.
    case open(String)
    /// The name of the Shortcut `{"runShortcut": …}` runs, as written.
    case runShortcut(String)
    /// The text `{"text": …}` types, as written.
    case insertText(String)
    /// The source `{"applescript": …}` runs, as written: Run Script's AppleScript.
    case appleScript(String)
    /// The titles `{"menu": […]}` chooses, top-level menu first, as written: Menu Item.
    case menuItem([String])
    /// `{"sequence": […], "label": …}`: the steps in order, as written, and the name its row shows
    /// in place of "Sequence: 3 steps" (nil for none): Sequence.
    case sequence([SequenceStep], label: String?)
    case haptic(String)
    /// `{"switchComputer": N}`: the Easy-Switch computer, 1–3 (`Action.computerRange`).
    case switchComputer(Int)
    case gesture
    /// Hold and Scroll (`scroll` in a table): a named value (`spaces`, `sideways` …) or `custom` for
    /// `{"up": …, "down": …}`. The Hold row shows it (`bindHoldAndScroll` writes it).
    case holdAndScroll(String)

    public init(json: Any?) {
        switch json {
        case nil: self = .standard
        case let name as String: self = name == Config.Binding.nativeValue ? .mouseDefault : .named(name)
        case let object as [String: Any]:
            // A table first, as Kit reads it (`Config.Binding.decode`).
            if Gesture.isTable(object) {
                self = .gesture
            } else if let spec = object["keys"] as? String {
                self = .keys(spec)
            } else if let command = object["run"] as? String {
                self = .run(command)
            } else if let spec = object["open"] as? String {
                self = .open(spec)
            } else if let name = object["runShortcut"] as? String {
                self = .runShortcut(name)
            } else if let text = object["text"] as? String {
                self = .insertText(text)
            } else if let source = object["applescript"] as? String {
                self = .appleScript(source)
            } else if let path = object["menu"] as? [String] {
                self = .menuItem(path)
            } else if let steps = object["sequence"] as? [Any] {
                self = .sequence(steps.map(SequenceStep.init(json:)), label: object["label"] as? String)
            } else if let waveform = object["haptic"] as? String {
                self = .haptic(waveform)
            } else if let computer = object["switchComputer"] as? Int {
                self = .switchComputer(computer)
            } else if object["precisePointer"] != nil {
                // A speed of its own is config-only: the row shows the action.
                self = .named("precisePointer")
            } else {
                self = .named("?")
            }
        default: self = .named("?")
        }
    }

    /// Whether the action lasts while the button is held, so it owns the button on its Click row
    /// (`Action.isWhileHeld`): Precise Pointer.
    public var isWhileHeld: Bool {
        if case .named(let name) = self { return Action.named[name]?.isWhileHeld ?? false }
        return false
    }

    /// The label on a button's pop-up.
    public var label: String {
        switch self {
        case .standard, .mouseDefault: "Mouse Default"
        case .named(let name): ActionCatalog.label(for: name)
        case .keys(let spec): Shortcut.display(spec) ?? spec
        case .run(let command): command.isEmpty ? Self.runScript : command
        case .open(let spec): Self.openLabel(spec)
        case .runShortcut(let name): name.isEmpty ? "Run Shortcut" : "Run Shortcut: \(name)"
        case .insertText(let text): Self.insertTextLabel(text)
        case .appleScript(let source): Self.firstLineLabel(source, of: Self.runScript)
        case .menuItem(let path): Self.menuItemLabel(path)
        case .sequence(let steps, let label): Self.sequenceLabel(steps, label: label)
        case .haptic(let name): "Haptic: \(ActionCatalog.hapticLabel(for: name))"
        case .switchComputer(let computer): Self.switchComputerLabel(computer)
        case .gesture: "Hold and Move"
        case .holdAndScroll(let name): "Hold and Scroll: \(Self.holdAndScrollLabel(name))"
        }
    }

    /// "Switch to Computer 2" (docs/ui-language.md): the number the mouse's channel lights show.
    public static func switchComputerLabel(_ computer: Int) -> String { "Switch to Computer \(computer)" }

    /// Hold and Scroll's values in words (docs/ui-language.md).
    static func holdAndScrollLabel(_ name: String) -> String {
        switch name {
        case "volume": "Volume"
        case "zoom": "Zoom"
        case "tabs": "Tabs"
        case "spaces": "Spaces"
        case "sideways": "Scroll Sideways"
        case "slow": "Scroll Slowly"
        default: "Custom"
        }
    }

    /// The Hold row's value for a table's `scroll`: its name, `custom` for up and down, nil for none.
    public static func holdAndScroll(json: Any?) -> ButtonAction? {
        switch json {
        case let name as String where Config.HoldScroll.named[name] != nil: .holdAndScroll(name)
        case nil, is NSNull: nil
        default: .holdAndScroll("custom")
        }
    }

    /// "Open: Notes": an app by the last part of its bundle ID, a file or folder by its name, a web
    /// address by its host, and another app's link (obsidian://…) by its scheme, which names that app.
    /// A value Kit rejects is shown as written.
    static func openLabel(_ spec: String) -> String {
        guard let target = OpenTarget(spec) else { return spec.isEmpty ? "Open" : "Open: \(spec)" }
        return "Open: " + openName(target)
    }

    private static func openName(_ target: OpenTarget) -> String {
        switch target {
        case .app(let bundleID):
            return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        case .path(let path):
            guard path != "~", path != "/" else { return path }
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            return name.isEmpty ? path : name
        case .address(let address):
            guard let url = URL(string: address), let scheme = url.scheme?.lowercased() else { return address }
            guard scheme == "http" || scheme == "https" else { return scheme }
            let host = url.host() ?? ""
            return host.isEmpty ? address : host
        }
    }

    /// Run Script's name (docs/ui-language.md): an AppleScript's row starts with it, and a shell
    /// command with nothing in it reads it alone.
    static let runScript = "Run Script"

    /// How many characters of its first line an Insert Text or AppleScript row shows, and of its
    /// item's title a Menu Item row.
    static let insertTextLabelLimit = 24

    /// "Insert Text: Kind regards," for a row (`firstLineLabel`).
    static func insertTextLabel(_ text: String) -> String { firstLineLabel(text, of: "Insert Text") }

    /// "<name>: <first line>" for a row: the first line with something on it, trimmed, cut to
    /// `insertTextLabelLimit` characters with an ellipsis, and the same ellipsis when more follows.
    /// `name` alone when no line has anything on it.
    static func firstLineLabel(_ text: String, of name: String) -> String {
        let lines = text.split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return name }
        let cut = first.count > insertTextLabelLimit
        let shown = cut ? String(first.prefix(insertTextLabelLimit - 1)) : first
        return "\(name): " + shown + (cut || lines.count > 1 ? "…" : "")
    }

    /// Menu Item's name (docs/ui-language.md).
    static let menuItem = "Menu Item"

    /// "Menu Item: Bold" for a row: the item's title, the path's last, trimmed and cut to
    /// `insertTextLabelLimit` characters with an ellipsis (the tooltip shows the whole path).
    /// `menuItem` alone when there is no title to show.
    static func menuItemLabel(_ path: [String]) -> String {
        let title = (path.last ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return menuItem }
        let shown = title.count > insertTextLabelLimit ? String(title.prefix(insertTextLabelLimit - 1)) + "…" : title
        return "\(menuItem): \(shown)"
    }

    /// Sequence's name (docs/ui-language.md).
    static let sequence = "Sequence"

    /// "Sequence: 3 steps" for a row, or its label, trimmed, when it has one.
    static func sequenceLabel(_ steps: [SequenceStep], label: String?) -> String {
        if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { return label }
        return "\(sequence): \(steps.count) step\(steps.count == 1 ? "" : "s")"
    }

    /// The label as VoiceOver says it: a shortcut in words ("Shift Command 4"), not glyphs.
    public var spokenLabel: String {
        if case .keys(let spec) = self { return Shortcut.spoken(spec) }
        return label
    }
}

/// One step of a Sequence: an action, or a wait in milliseconds (`{"wait": 200}`), as written.
public enum SequenceStep: Equatable, Sendable {
    case action(ButtonAction)
    case wait(Int)

    public init(json: Any?) {
        if let object = json as? [String: Any], let ms = object["wait"] as? Int {
            self = .wait(ms)
        } else {
            self = .action(ButtonAction(json: json))
        }
    }

    /// The config JSON for the step, as `bind` writes it in the list.
    public var json: Any {
        switch self {
        case .action(let action): action.json
        case .wait(let ms): ["wait": ms]
        }
    }

    /// "Wait 0.2 s", or the action's label.
    public var label: String {
        switch self {
        case .action(let action): action.label
        case .wait(let ms): Self.waitLabel(ms)
        }
    }

    /// "Wait 0.2 s": seconds, as a person reads a short pause (docs/ui-language.md).
    public static func waitLabel(_ ms: Int) -> String { "Wait \(seconds(ms)) s" }

    /// `ms` in seconds without trailing zeros: 0, 0.05, 0.2, 1, 1.5.
    public static func seconds(_ ms: Int) -> String {
        let whole = ms / 1000, rest = ms % 1000
        guard rest != 0 else { return "\(whole)" }
        var fraction = String(rest + 1000).dropFirst()  // three digits, leading zeros kept
        while fraction.hasSuffix("0") { fraction = fraction.dropLast() }
        return "\(whole).\(fraction)"
    }
}

/// A button's trigger table (ADR 24): `click`, `doubleClick`, and one hold form, `hold` or Hold and
/// Move's four directions. Settings reads and lays tables as Kit decodes them
/// (`Config.Binding.Gesture`).
public enum Gesture {
    /// Every key of a table, in the order its rows show.
    public static let triggers = Config.Binding.Gesture.triggers
    /// Hold and Move's directions: a hold form, as are `hold` and `scroll`.
    public static let directions = Config.Binding.Gesture.directions
    /// The keys of the three hold forms, `hold`, Hold and Scroll's `scroll` and the directions: a
    /// table has one of them, so setting one removes the others.
    public static let holdForms = Config.Binding.Gesture.holdForms

    /// Hold and Move's standard directions, seeded when it is chosen (#146).
    public static let standardDirections: [String: String] = [
        "up": "missionControl", "down": "appExpose", "left": "spaceLeft", "right": "spaceRight",
    ]

    /// Whether Kit reads `object` as a table: it names a trigger.
    public static func isTable(_ object: [String: Any]) -> Bool {
        object.keys.contains { triggers.contains($0) }
    }

    /// `top` over a wider table `base`, trigger by trigger, as Kit decodes a scope's table over a
    /// wider one: a `null` leaves `base`'s, and a hold form replaces the others (`hold`, `scroll`
    /// and the directions each clear the other two).
    public static func merge(_ top: [String: Any], over base: [String: Any]) -> [String: Any] {
        var out = base
        for form in holdFormGroups where form.contains(where: { top[$0] != nil }) {
            for key in holdForms where !form.contains(key) { out[key] = nil }
        }
        for (key, value) in top where !(value is NSNull && out[key] != nil) { out[key] = value }
        return out
    }

    /// The hold forms, each as the keys that spell it.
    static let holdFormGroups: [[String]] = [["hold"], ["scroll"], directions]

    public static func label(_ trigger: String) -> String {
        switch trigger {
        case "scroll": "Hold and Scroll"
        case "scroll.up": HoldScrollChoice.directionTitle("up")
        case "scroll.down": HoldScrollChoice.directionTitle("down")
        case "click": "Click"
        case "doubleClick": "Double-click"
        case "hold": "Hold"
        case "up": "Move up"
        case "down": "Move down"
        case "left": "Move left"
        default: "Move right"
        }
    }
}

/// The named actions, grouped as the action picker shows them.
public enum ActionCatalog {
    public struct Group: Sendable {
        public let title: String?
        public let names: [String]
    }

    public static let groups: [Group] = [
        Group(title: "Desktop", names: ["missionControl", "appExpose", "showDesktop", "launchpad"]),
        Group(title: "Spaces and Navigation", names: ["spaceLeft", "spaceRight", "navigateBack", "navigateForward"]),
        Group(title: "Mouse", names: ["middleClick", "precisePointer", "dragLock", "toggleScrollMode", "cycleDPI"]),
        Group(title: "Media", names: ["playPause", "nextTrack", "previousTrack", "volumeUp", "volumeDown", "mute"]),
        Group(title: "Display", names: ["brightnessUp", "brightnessDown"]),
        Group(title: "Tabs and Zoom", names: ["nextTab", "previousTab", "zoomIn", "zoomOut"]),
    ]

    public static func label(for name: String) -> String {
        switch name {
        case "none": "Do Nothing"
        case "missionControl": "Mission Control"
        case "appExpose": "App Exposé"
        case "showDesktop": "Show Desktop"
        case "launchpad": launchpadLabel
        case "spaceLeft": "Move Left a Space"
        case "spaceRight": "Move Right a Space"
        case "navigateBack": "Back"
        case "navigateForward": "Forward"
        case "toggleScrollMode": "Switch Wheel Mode"
        case "cycleDPI": "Cycle Pointer Speed"
        case "volumeUp": "Volume Up"
        case "volumeDown": "Volume Down"
        case "mute": "Mute"
        case "playPause": "Play/Pause"
        case "nextTrack": "Next Track"
        case "previousTrack": "Previous Track"
        case "middleClick": "Middle Click"
        case "precisePointer": "Precise Pointer"
        case "dragLock": "Drag Lock"
        case "brightnessUp": "Brightness Up"
        case "brightnessDown": "Brightness Down"
        case "nextTab": "Next Tab"
        case "previousTab": "Previous Tab"
        case "zoomIn": "Zoom In"
        case "zoomOut": "Zoom Out"
        default: name
        }
    }

    /// The SF Symbol (available on macOS 14) beside a named action in the picker.
    public static func symbol(for name: String) -> String? {
        switch name {
        case "none": "nosign"
        case "missionControl": "rectangle.3.group"
        case "appExpose": "rectangle.stack"
        case "showDesktop": "menubar.dock.rectangle"
        case "launchpad": "square.grid.3x3"
        case "spaceLeft": "arrow.left.square"
        case "spaceRight": "arrow.right.square"
        case "navigateBack": "chevron.backward"
        case "navigateForward": "chevron.forward"
        case "toggleScrollMode": "arrow.triangle.2.circlepath"
        case "cycleDPI": "cursorarrow.motionlines"
        case "volumeUp": "speaker.wave.3"
        case "volumeDown": "speaker.wave.1"
        case "mute": "speaker.slash"
        case "playPause": "playpause"
        case "nextTrack": "forward"
        case "previousTrack": "backward"
        case "middleClick": "cursorarrow.click"
        case "precisePointer": "scope"
        case "dragLock": "hand.raised"
        case "brightnessUp": "sun.max"
        case "brightnessDown": "sun.min"
        case "nextTab": "arrow.right.to.line"
        case "previousTab": "arrow.left.to.line"
        case "zoomIn": "plus.magnifyingglass"
        case "zoomOut": "minus.magnifyingglass"
        default: nil
        }
    }

    /// The line under an action in the picker, for those whose name alone does not say what they do.
    public static func caption(for name: String) -> String? {
        switch name {
        case "precisePointer": "Slows the pointer while you hold the button."
        case "dragLock": "Click to start dragging, click again to let go."
        default: nil
        }
    }

    /// The haptic group's title: only the MX Master 4 has the motor.
    public static let hapticGroup = "Haptic Feedback (MX Master 4)"

    /// Kit's waveform names, in its order.
    public static var hapticNames: [String] { HapticWaveform.allCases.map(\.rawValue) }

    /// A waveform's config name in words: "happyAlert" reads "Happy Alert".
    public static func hapticLabel(for name: String) -> String {
        if name == "startEndBreathingSignal" { return "Breathing Start and End" }
        var words = ""
        for character in name {
            if character.isUppercase, !words.isEmpty { words.append(" ") }
            words.append(words.isEmpty ? Character(character.uppercased()) : character)
        }
        return words
    }

    /// Launchpad became "Apps" in macOS 26.
    static var launchpadLabel: String {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? "Apps" : "Launchpad"
    }
}

/// The named buttons the Buttons pane lists, with their control IDs. The order is the rows' order
/// (and the Apps sheet's): the side buttons first, then the wheel and the top of the mouse, then the
/// thumb's (`DeviceCard` draws them where they are).
public enum NamedButton: String, CaseIterable, Sendable {
    case back, forward, middle, top, dpiButton, gesture, thumbPanel

    public var label: String {
        switch self {
        case .gesture: "Gesture button"
        case .back: "Back"
        case .forward: "Forward"
        case .top: "Top button"
        case .dpiButton: "DPI button"
        case .middle: "Wheel click"
        case .thumbPanel: "Thumb panel"
        }
    }

    public var cid: UInt16 {
        switch self {
        case .middle: 0x0052
        case .back: 0x0053
        case .forward: 0x0056
        case .gesture: 0x00C3
        case .top: 0x00C4
        case .dpiButton: 0x00FD
        case .thumbPanel: 0x01A0
        }
    }

    /// Listed when no mouse has reported its controls. The thumb panel (MX Master 4) and the DPI
    /// button (Signature M750, MX Vertical) are on a few mice only, so each shows when a mouse has
    /// it or the config binds it.
    var listedByDefault: Bool { self != .thumbPanel && self != .dpiButton }

    static func config(cid: UInt16) -> String {
        allCases.first { $0.cid == cid }?.rawValue ?? hex(cid)
    }

    static func hex(_ cid: UInt16) -> String { String(format: "0x%04x", cid) }

    /// The control ID a config key names: a button name or a hex ID.
    public static func cid(forKey key: String) -> UInt16? {
        if let named = NamedButton(rawValue: key) { return named.cid }
        let hex = key.lowercased().hasPrefix("0x") ? String(key.dropFirst(2)) : key
        return UInt16(hex, radix: 16)
    }
}

/// Which controls the Buttons and Apps panes list.
public enum ButtonRows {
    /// The named buttons: the connected mice's (`nil`: none has reported, so those listed by
    /// default), plus any the config binds.
    public static func named(deviceCIDs: Set<UInt16>?, configKeys: [String]) -> [NamedButton] {
        let bound = Set(configKeys.compactMap(NamedButton.cid(forKey:)))
        return NamedButton.allCases.filter { button in
            bound.contains(button.cid) || deviceCIDs.map { $0.contains(button.cid) } ?? button.listedByDefault
        }
    }


    /// The controls that are not a named button: those the connected mice report that Kit has a
    /// name for ("DPI button"), plus any the config binds, whether or not a mouse has them. A
    /// control with no name is no row until the config binds it: it is not a button anyone can
    /// find by its ID. A hex key for a named control ("0x0053") shows under its name instead.
    public static func others(deviceCIDs: [UInt16], configKeys: [String]) -> [String] {
        var seen = Set(NamedButton.allCases.map(\.cid))
        var keys: [String] = []
        for cid in deviceCIDs where ControlNames.name(cid) != nil && seen.insert(cid).inserted { keys.append(NamedButton.hex(cid)) }
        for key in configKeys.sorted() {
            guard let cid = NamedButton.cid(forKey: key), seen.insert(cid).inserted else { continue }
            keys.append(key)
        }
        return keys.sorted()
    }
}
