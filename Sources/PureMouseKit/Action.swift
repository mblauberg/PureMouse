import Foundation

/// Something a button or gesture direction does. In config JSON an action is either a name
/// (`"missionControl"`) or an object with keys, run, open, runShortcut, text, applescript, haptic,
/// precisePointer or switchComputer.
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
        case .haptic: "haptic"
        case .switchComputer: "switchComputer"
        default: Self.named.first { $0.value == self }?.key ?? "\(self)"
        }
    }

    /// Handled by the device session rather than `SystemActions`.
    public var actsOnDevice: Bool {
        switch self {
        case .toggleScrollMode, .cycleDPI, .haptic, .precisePointer, .switchComputer: true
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
        } else if let waveform = try c.decodeIfPresent(HapticWaveform.self, forKey: AnyKey("haptic")) {
            self = .haptic(waveform)
        } else if let dpi = try c.decodeIfPresent(Int.self, forKey: AnyKey("precisePointer"), in: Config.dpiRange) {
            self = .precisePointer(dpi: dpi)
        } else if let computer = try Self.computer(in: c) {
            self = .switchComputer(computer)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                debugDescription: "expected an action name, {\"keys\": ...}, {\"run\": ...}, {\"open\": ...}, {\"runShortcut\": ...}, {\"text\": ...}, {\"applescript\": ...}, {\"haptic\": ...}, {\"precisePointer\": ...} or {\"switchComputer\": 1–3}"))
        }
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
