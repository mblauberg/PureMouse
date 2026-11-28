import Foundation

/// Something a button or gesture direction does. In config JSON an action is either a name
/// (`"missionControl"`) or an object with keys, run, open, runShortcut, text, applescript, menu,
/// sequence, haptic, precisePointer or switchComputer.
/// Data only: the daemon performs actions (`SystemActions`).
public enum Action: Equatable, Decodable, Sendable {
    case none
    case missionControl
    case appExpose
    case showDesktop
    case launchpad
    case spaceLeft
    case spaceRight
    case navigateBack
    case navigateForward
    /// Flip the scroll wheel between ratchet and free-spin. Handled by the device session.
    case toggleScrollMode
    /// Step to the next of `Config.dpiPresets`. Handled by the device session.
    case cycleDPI
    case volumeUp
    case volumeDown
    case mute
    case playPause
    case nextTrack
    case previousTrack
    case middleClick
    case brightnessUp
    case brightnessDown
    /// Ctrl+Tab and Ctrl+Shift+Tab, which most tabbed apps take as next and previous tab.
    case nextTab
    case previousTab
    /// Cmd+= and Cmd+-, the zoom shortcuts most apps share.
    case zoomIn
    case zoomOut
    /// Play an effect on a supporting mouse, without changing its haptic configuration.
    case haptic(HapticWaveform)
    case keys(Keystroke)
    /// A shell command, run with `/bin/sh -c` (`{"run": …}`; Run Script's Shell).
    case run(String)
    /// Opens an app, a file or folder, or a web address, as Finder would (`OpenTarget`).
    case open(OpenTarget)
    /// Runs one of the person's Shortcuts by its name, as the Shortcuts app shows it.
    case runShortcut(String)
    /// Types this text where the person is typing, line breaks included (`{"text": …}`; at most
    /// `Action.textLimit` characters, never empty).
    case insertText(String)
    /// Runs this AppleScript source (`{"applescript": …}`; Run Script's AppleScript; at most
    /// `Action.scriptLimit` characters, never blank).
    case appleScript(String)
    /// Chooses an item in the frontmost app's menu bar, by its titles from the top-level menu down
    /// (`{"menu": ["Format", "Font", "Bold"]}`; Menu Item; `MenuPath`). Kept as written.
    case menuItem([String])
    /// Slows the pointer while its button is held: the live DPI drops to `dpi` (snapped to the
    /// mouse's steps), or to half the speed in effect when nil, and returns when the button is let
    /// go. Handled by the device session; only a click or a hold can be one (`isWhileHeld`).
    case precisePointer(dpi: Int?)
    /// Presses the left button and keeps it down until the next Drag Lock, so the pointer drags.
    case dragLock
    /// Moves the mouse to Easy-Switch computer N (1-based, as the mouse's channel lights are
    /// numbered; `computerRange`). Handled by the device session, once per press; nothing is stored
    /// on the mouse, and the person comes back with its Easy-Switch button.
    case switchComputer(Int)
    /// Performs its steps in order, one-shot actions and waits, on one press
    /// (`{"sequence": [action, {"wait": 200}, …]}`; Sequence; `ActionSequence`). Run by the device
    /// session, one run per control at a time.
    case sequence(ActionSequence)

    /// The Easy-Switch computers an action can name: Logitech mice have at most three.
    public static let computerRange = 1...3

    /// The most characters (Swift `Character`s) an Insert Text action may hold.
    public static let textLimit = 1000

    /// The most characters (Swift `Character`s) an AppleScript action may hold: a few dozen lines,
    /// the size of a script worth keeping in a config. A longer one belongs in a file, run from Shell
    /// (`osascript ~/Scripts/script.applescript`).
    public static let scriptLimit = 4096

    /// Every action that has a name, by its config name.
    public static let named: [String: Action] = [
        "none": .none, "missionControl": .missionControl, "appExpose": .appExpose,
        "showDesktop": .showDesktop, "launchpad": .launchpad, "spaceLeft": .spaceLeft,
        "spaceRight": .spaceRight, "navigateBack": .navigateBack, "navigateForward": .navigateForward,
        "toggleScrollMode": .toggleScrollMode, "cycleDPI": .cycleDPI,
        "volumeUp": .volumeUp, "volumeDown": .volumeDown, "mute": .mute,
        "playPause": .playPause, "nextTrack": .nextTrack, "previousTrack": .previousTrack,
        "middleClick": .middleClick,
        "brightnessUp": .brightnessUp, "brightnessDown": .brightnessDown,
        "nextTab": .nextTab, "previousTab": .previousTab, "zoomIn": .zoomIn, "zoomOut": .zoomOut,
        "precisePointer": .precisePointer(dpi: nil), "dragLock": .dragLock,
    ]

    /// Lasts while its button is held rather than happening once, so it can be a click (which then
    /// owns the button: the binding's other triggers do nothing) or a hold, and nothing else.
    public var isWhileHeld: Bool {
        if case .precisePointer = self { true } else { false }
    }

    /// The config name, for messages: `named`'s key, or the object form's.
    public var name: String {
        switch self {
        case .precisePointer: "precisePointer"
        case .keys: "keys"
        case .run: "run"
        case .open: "open"
        case .runShortcut: "runShortcut"
        case .insertText: "text"
        case .appleScript: "applescript"
        case .menuItem: "menu"
        case .haptic: "haptic"
        case .switchComputer: "switchComputer"
        case .sequence: "sequence"
        default: Self.named.first { $0.value == self }?.key ?? "\(self)"
        }
    }

    /// Handled by the device session rather than `SystemActions`.
    public var actsOnDevice: Bool {
        switch self {
        case .toggleScrollMode, .cycleDPI, .haptic, .precisePointer, .switchComputer, .sequence: true
        default: false
        }
    }

    public init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            guard let action = Self.named[name] else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                    debugDescription: "unknown action “\(name)”"))
            }
            self = action
            return
        }
        let c = try decoder.container(keyedBy: AnyKey.self)
        if let spec = try c.decodeIfPresent(String.self, forKey: AnyKey("keys")) {
            guard let keystroke = Keystroke(spec) else {
                throw DecodingError.dataCorruptedError(forKey: AnyKey("keys"), in: c,
                                                       debugDescription: "can't parse keystroke '\(spec)'")
            }
            self = .keys(keystroke)
        } else if let command = try c.decodeIfPresent(String.self, forKey: AnyKey("run")) {
            self = .run(command)
        } else if let spec = try c.decodeIfPresent(String.self, forKey: AnyKey("open")) {
            guard let target = OpenTarget(spec) else {
                throw DecodingError.dataCorruptedError(forKey: AnyKey("open"), in: c,
                    debugDescription: "expected a bundle ID (com.apple.Notes), a path (~/Documents) or a web address (https://…)")
            }
            self = .open(target)
        } else if let name = try c.decodeIfPresent(String.self, forKey: AnyKey("runShortcut")) {
            // Kept as written: Shortcuts matches the name exactly.
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: AnyKey("runShortcut"), in: c,
                    debugDescription: "expected a Shortcut's name, as the Shortcuts app shows it")
            }
            self = .runShortcut(name)
        } else if let text = try c.decodeIfPresent(String.self, forKey: AnyKey("text")) {
            // Kept as written: spaces and line breaks are typed too.
            guard !text.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: AnyKey("text"), in: c,
                    debugDescription: "expected the text to type, at least one character")
            }
            guard text.count <= Self.textLimit else {
                throw DecodingError.dataCorruptedError(forKey: AnyKey("text"), in: c,
                    debugDescription: "expected at most \(Self.textLimit) characters to type, got \(text.count)")
            }
            self = .insertText(text)
        } else if let source = try c.decodeIfPresent(String.self, forKey: AnyKey("applescript")) {
            // Kept as written; only a script with nothing in it is refused.
            guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: AnyKey("applescript"), in: c,
                    debugDescription: "expected an AppleScript to run")
            }
            guard source.count <= Self.scriptLimit else {
                throw DecodingError.dataCorruptedError(forKey: AnyKey("applescript"), in: c,
                    debugDescription: "expected an AppleScript of at most \(Self.scriptLimit) characters, got \(source.count)")
            }
            self = .appleScript(source)
        } else if let path = try Self.menuPath(in: c) {
            // Kept as written: the daemon matches titles loosely (`MenuSearch`).
            if let problem = MenuPath.problem(in: path) {
                throw DecodingError.dataCorruptedError(forKey: AnyKey("menu"), in: c, debugDescription: problem.message)
            }
            self = .menuItem(path)
        } else if let sequence = try ActionSequence(in: c) {
            self = .sequence(sequence)
        } else if let waveform = try c.decodeIfPresent(HapticWaveform.self, forKey: AnyKey("haptic")) {
            self = .haptic(waveform)
        } else if let dpi = try c.decodeIfPresent(Int.self, forKey: AnyKey("precisePointer"), in: Config.dpiRange) {
            self = .precisePointer(dpi: dpi)
        } else if let computer = try Self.computer(in: c) {
            self = .switchComputer(computer)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                debugDescription: "expected an action name, {\"keys\": ...}, {\"run\": ...}, {\"open\": ...}, {\"runShortcut\": ...}, {\"text\": ...}, {\"applescript\": ...}, {\"menu\": [...]}, {\"sequence\": [...]}, {\"haptic\": ...}, {\"precisePointer\": ...} or {\"switchComputer\": 1–3}"))
        }
    }

    /// `menu`'s titles. One string is named here, since Settings shows the path as one line
    /// (`Format > Font > Bold`) and the config could be written that way by hand.
    private static func menuPath(in c: KeyedDecodingContainer<AnyKey>) throws -> [String]? {
        let key = AnyKey("menu")
        if (try? c.decode(String.self, forKey: key)) != nil {
            throw DecodingError.dataCorruptedError(forKey: key, in: c,
                debugDescription: "expected a list of titles, such as [\"Format\", \"Font\", \"Bold\"]")
        }
        return try c.decodeIfPresent([String].self, forKey: key)
    }

    /// `switchComputer`'s number, within `computerRange`. A fraction is named here: Foundation's
    /// own error for a fraction read as an integer loses the field on some platforms.
    private static func computer(in c: KeyedDecodingContainer<AnyKey>) throws -> Int? {
        let key = AnyKey("switchComputer")
        if let number = try? c.decode(Double.self, forKey: key), number != number.rounded() {
            throw DecodingError.dataCorruptedError(forKey: key, in: c,
                debugDescription: "expected a computer, 1–3, not \(number)")
        }
        return try c.decodeIfPresent(Int.self, forKey: key, in: computerRange)
    }
}

/// What an `open` action opens, read from its one string the way a person writes it: `://` means a
/// web address, a leading `/` or `~` a file or folder, and anything else an app's bundle ID.
public enum OpenTarget: Equatable, Sendable {
    /// Any URL with a scheme and `://`, such as `https://example.com`; opened in its default app.
    case address(String)
    /// A file or folder; `~` stands for the home folder.
    case path(String)
    /// An app, by bundle ID (`com.apple.Notes`), wherever it is installed.
    case app(String)

    /// Nil for an empty spec, or one that is none of the three (a bundle ID is letters, digits,
    /// hyphens and underscores in at least two parts joined by dots, so "Notes" is rejected rather
    /// than failing on every press).
    public init?(_ spec: String) {
        let spec = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        if spec.contains("://") {
            guard let scheme = spec.split(separator: ":", maxSplits: 1).first, !scheme.isEmpty,
                  scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }),
                  spec.count > scheme.count + 3 else { return nil }
            self = .address(spec)
        } else if spec.hasPrefix("/") || spec.hasPrefix("~") {
            self = .path(spec)
        } else {
            let parts = spec.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count >= 2, parts.allSatisfy({ part in
                !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) }
            }) else { return nil }
            self = .app(spec)
        }
    }

    /// The string as the config writes it.
    public var spec: String {
        switch self {
        case .address(let spec), .path(let spec), .app(let spec): spec
        }
    }
}

/// A Menu Item action's path: the top-level menu's title, then each submenu's, then the item's,
/// as the menu bar shows them (`["Format", "Font", "Bold"]`). Settings edits it as one line with
/// `>` between the titles, as Apple writes a menu path (`Format > Font > Bold`). Data only: the
/// daemon finds and presses the item (`MenuSearch`).
public enum MenuPath {
    /// How many titles a path holds: a menu and an item in it at least (a menu alone is nothing to
    /// choose), and at most a menu, three submenus and the item.
    public static let depthRange = 2...5
    /// How many characters (Swift `Character`s, without the spaces around it) one title holds: a
    /// window's name in the Window menu is about the longest a menu shows.
    public static let titleRange = 1...200
    /// What goes between two titles in the one-line form.
    public static let separator = " > "

    /// What is wrong with a path. Positions count from 1, the top-level menu.
    public enum Problem: Equatable, Sendable {
        /// Fewer titles than `depthRange` allows: the count.
        case tooFew(Int)
        /// More titles than `depthRange` allows: the count.
        case tooMany(Int)
        /// A title with nothing in it but spaces: its position.
        case blank(Int)
        /// A title longer than `titleRange` allows: its position and length.
        case tooLong(Int, length: Int)

        /// The config error's words, after the field (`buttons.back.menu: …`).
        public var message: String {
            switch self {
            case .tooFew(let count):
                "expected a menu's title and then its item's, such as [\"Edit\", \"Copy\"], got \(count) title\(count == 1 ? "" : "s")"
            case .tooMany(let count):
                "expected at most \(MenuPath.depthRange.upperBound) titles, got \(count)"
            case .blank(let position):
                "expected a title at position \(position), got a blank one"
            case .tooLong(let position, let length):
                "expected titles of at most \(MenuPath.titleRange.upperBound) characters, got \(length) at position \(position)"
            }
        }
    }

    /// The first thing wrong with `path`, or nil when it can be saved: the count first, then each
    /// title in order.
    public static func problem(in path: [String]) -> Problem? {
        if path.count < depthRange.lowerBound { return .tooFew(path.count) }
        if path.count > depthRange.upperBound { return .tooMany(path.count) }
        for (index, title) in path.enumerated() {
            let length = trimmed(title).count
            if length < titleRange.lowerBound { return .blank(index + 1) }
            if length > titleRange.upperBound { return .tooLong(index + 1, length: length) }
        }
        return nil
    }

    /// `path` as one line, titles as written: `Format > Font > Bold`.
    public static func text(_ path: [String]) -> String { path.joined(separator: separator) }

    /// The titles in one line of text: split at each `>`, each trimmed. An arrow (`->`, as App
    /// Shortcuts in System Settings takes a path) works as well as `>`. Text with nothing in it is
    /// no titles; a blank between two separators is a blank title, for `problem(in:)` to name.
    public static func parse(_ text: String) -> [String] {
        guard !trimmed(text).isEmpty else { return [] }
        let parts = text.split(separator: ">", omittingEmptySubsequences: false).map { trimmed(String($0)) }
        return parts.enumerated().map { index, part in
            index < parts.count - 1 && part.hasSuffix("-") ? trimmed(String(part.dropLast())) : part
        }
    }

    static func trimmed(_ title: String) -> String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// A Sequence action's steps (#162): one-shot actions and waits, performed in order on one press,
/// with an optional name for Settings to show (`{"sequence": [...], "label": "Copy to Notes"}`).
/// A step is any one-shot action but another sequence, `none`, and a while-held action (Precise
/// Pointer); Switch to Computer only as the last, since the mouse is gone after it. Data only: the
/// device session runs it (`Session.startSequence`).
public struct ActionSequence: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case action(Action)
        /// A pause before the next step, in milliseconds (`waitRange`).
        case wait(Int)
    }

    public var steps: [Step]
    /// What Settings shows for it in place of "Sequence: 3 steps"; nil when unset. Kept as written.
    public var label: String?

    /// How many steps a sequence holds: enough for copy, switch app, paste and the waits between.
    /// More belongs in a Shortcut (Run Shortcut).
    public static let stepRange = 1...8
    /// How long one wait lasts, in milliseconds.
    public static let waitRange = 0...2000
    /// How long a run lasts at most, waits and steps together: the rest is left undone after it.
    public static let runLimit: Duration = .seconds(10)
    /// The most characters (Swift `Character`s) a label holds.
    public static let labelLimit = 60

    public init(steps: [Step], label: String? = nil) {
        self.steps = steps
        self.label = label
    }

    /// The sequence `c` holds under `sequence`, or nil when it names none. The count, then where
    /// Switch to Computer is, then the label are checked; a step checks itself (`Step`).
    init?(in c: KeyedDecodingContainer<AnyKey>) throws {
        let key = AnyKey("sequence")
        guard c.contains(key) else { return nil }
        guard (try? c.nestedUnkeyedContainer(forKey: key)) != nil else {
            throw DecodingError.dataCorruptedError(forKey: key, in: c,
                debugDescription: "expected a list of steps, such as [{\"keys\": \"cmd+c\"}, {\"wait\": 200}, {\"keys\": \"cmd+v\"}]")
        }
        let steps = try c.decode([Step].self, forKey: key)
        guard Self.stepRange.contains(steps.count) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: c,
                debugDescription: "expected \(Self.stepRange.lowerBound)–\(Self.stepRange.upperBound) steps, got \(steps.count)")
        }
        for (index, step) in steps.enumerated().dropLast() {
            guard case .action(.switchComputer) = step else { continue }
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath + [key, IndexKey(index)],
                debugDescription: "switchComputer can only be the last step: the mouse is on the other computer after it"))
        }
        let labelKey = AnyKey("label")
        let label = try c.decodeIfPresent(String.self, forKey: labelKey)
        if let label {
            guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: labelKey, in: c,
                    debugDescription: "expected a name to show, or no label")
            }
            guard label.count <= Self.labelLimit else {
                throw DecodingError.dataCorruptedError(forKey: labelKey, in: c,
                    debugDescription: "expected a label of at most \(Self.labelLimit) characters, got \(label.count)")
            }
        }
        self.init(steps: steps, label: label)
    }

    /// A list position in an error's field (`sequence[2]`).
    private struct IndexKey: CodingKey {
        let intValue: Int?
        var stringValue: String { "Index \(intValue ?? 0)" }
        init(_ index: Int) { intValue = index }
        init?(stringValue: String) { nil }
        init?(intValue: Int) { self.intValue = intValue }
    }
}

extension ActionSequence.Step: Decodable {
    /// `{"wait": ms}`, or an action a step can be.
    public init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: AnyKey.self) {
            let wait = AnyKey("wait")
            if c.contains(wait) {
                // A fraction is named here, as for switchComputer: Foundation's own error loses the field.
                if let number = try? c.decode(Double.self, forKey: wait), number != number.rounded() {
                    throw DecodingError.dataCorruptedError(forKey: wait, in: c,
                        debugDescription: "expected a wait in whole milliseconds, not \(number)")
                }
                let ms = try c.decode(Int.self, forKey: wait)
                let range = ActionSequence.waitRange
                guard range.contains(ms) else {
                    throw DecodingError.dataCorruptedError(forKey: wait, in: c,
                        debugDescription: "expected a wait of \(range.lowerBound)–\(range.upperBound) ms, got \(ms)")
                }
                self = .wait(ms)
                return
            }
            if c.contains(AnyKey("sequence")) {
                throw DecodingError.dataCorruptedError(forKey: AnyKey("sequence"), in: c,
                    debugDescription: "a sequence cannot hold another sequence")
            }
        }
        let action = try Action(from: decoder)
        if action == .none {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                debugDescription: "expected an action or a wait, not none"))
        }
        if action.isWhileHeld {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                debugDescription: "\(action.name) works only as a button's click or hold"))
        }
        self = .action(action)
    }
}

/// Solaar's HapticWaveForms table plus Logi Options+ breathing/timer effects.
/// Names are config values; IDs are device protocol data.
public enum HapticWaveform: String, CaseIterable, Decodable, Sendable {
    case sharpStateChange, dampStateChange, sharpCollision, dampCollision, subtleCollision
    case happyAlert, angryAlert, completed, square, wave, firework, mad, knock, jingle, ringing
    case simpleBreathing, boxBreathing, bellyBreathing, timer, startEndBreathingSignal
    case whisperCollision

    public var id: UInt8 {
        switch self {
        case .sharpStateChange: 0x00
        case .dampStateChange: 0x01
        case .sharpCollision: 0x02
        case .dampCollision: 0x03
        case .subtleCollision: 0x04
        case .happyAlert: 0x05
        case .angryAlert: 0x06
        case .completed: 0x07
        case .square: 0x08
        case .wave: 0x09
        case .firework: 0x0A
        case .mad: 0x0B
        case .knock: 0x0C
        case .jingle: 0x0D
        case .ringing: 0x0E
        case .simpleBreathing: 0x0F
        case .boxBreathing: 0x10
        case .bellyBreathing: 0x11
        case .timer: 0x12
        case .startEndBreathingSignal: 0x13
        case .whisperCollision: 0x1B
        }
    }
}
