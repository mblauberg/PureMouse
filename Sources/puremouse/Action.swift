import CoreGraphics
import Foundation
import PureMouseKit

extension Action {
    /// Whether performing it posts synthetic events (clicks, keys, scrolls, swipes), which needs
    /// Accessibility. Device actions, `run` (a shell command), `open`, `runShortcut` and `none` do not;
    /// `insertText` types, so it does.
    var postsEvents: Bool {
        switch self {
        case .none, .toggleScrollMode, .cycleDPI, .haptic, .run, .open, .runShortcut, .precisePointer, .switchComputer: false
        default: true
        }
    }
}

extension Config.Binding {
    /// Whether a press of a control bound this way can do something now. Without permission to
    /// post events, a posted action cannot, so its control stays native instead of going dead.
    /// A gesture needs one direction that can act: otherwise its raw motion would only freeze the
    /// pointer.
    func isPerformable(canPostEvents: Bool) -> Bool {
        if canPostEvents { return true }
        switch self {
        case .action(let action):
            return !action.postsEvents
        case .gesture(let gesture):
            // Hold and Scroll's sideways and slow scrolling post scroll events; its pairs count as
            // their actions.
            let actions = [gesture.click, gesture.doubleClick, gesture.hold, gesture.up, gesture.down, gesture.left,
                           gesture.right] + (gesture.scroll?.actions ?? [])
            return actions.contains {
                if case .none = $0 { false } else { !$0.postsEvents }
            }
        }
    }
}

/// One thing `insertText` does: type some text, or press one key.
enum TypingStep: Equatable, Sendable {
    case text(String)
    case key(UInt16)
}

/// Performs actions that only touch the system (no device state).
@MainActor
enum SystemActions {
    static func perform(_ action: Action) {
        if let key = AuxKey.key(for: action) {
            AuxKey.press(key)
            return
        }
        switch action {
        case .none, .toggleScrollMode, .cycleDPI, .haptic, .precisePointer, .dragLock, .switchComputer:
            break  // the device session's, and the held buttons' (`Session.perform`)
        case .missionControl:
            dock("com.apple.expose.awake", fallback: Keystroke(key: 126, modifiers: .maskControl))
        case .appExpose:
            dock("com.apple.expose.front.awake", fallback: Keystroke(key: 125, modifiers: .maskControl))
        case .showDesktop:
            dock("com.apple.showdesktop.awake", fallback: Keystroke(key: 103, modifiers: []))
        case .launchpad:
            dock("com.apple.launchpad.toggle", fallback: nil)
        case .spaceLeft:
            (SymbolicHotKey.keystroke(SymbolicHotKey.spaceLeft) ?? Keystroke(key: 123, modifiers: .maskControl)).post()
        case .spaceRight:
            (SymbolicHotKey.keystroke(SymbolicHotKey.spaceRight) ?? Keystroke(key: 124, modifiers: .maskControl)).post()
        case .navigateBack:
            NavigationSwipe.post(back: true)
        case .navigateForward:
            NavigationSwipe.post(back: false)
        case .volumeUp, .volumeDown, .mute, .playPause, .nextTrack, .previousTrack, .brightnessUp, .brightnessDown:
            break  // posted by `AuxKey.key(for:)` above
        case .middleClick:
            NativeButton.postMiddleClick()
        case .nextTab:
            Keystroke(key: 48, modifiers: .maskControl).post()
        case .previousTab:
            Keystroke(key: 48, modifiers: [.maskControl, .maskShift]).post()
        case .zoomIn:
            Keystroke(key: 24, modifiers: .maskCommand).post()  // cmd+=
        case .zoomOut:
            Keystroke(key: 27, modifiers: .maskCommand).post()  // cmd+-
        case .keys(let keystroke):
            keystroke.post()
        case .run(let command):
            run(command)
        case .open(let target):
            open(target)
        case .runShortcut(let name):
            runShortcut(name)
        case .insertText(let text):
            insertText(text)
        }
    }

    /// Types `text` where the person is typing: keyboard events carrying its characters, in chunks
    /// (`typingSteps`), with Return and Tab as their keys. Every event has its modifier flags
    /// cleared, so a key still held from the press that ran this does not turn the text into
    /// shortcuts. Runs at once, with no waits; a failure to create events is logged once.
    private static func insertText(_ text: String) {
        let source = CGEventSource(stateID: .hidSystemState)
        for step in typingSteps(for: text) {
            var posted = true
            for down in [true, false] {
                let code: CGKeyCode
                if case .key(let key) = step { code = key } else { code = 0 }
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else {
                    posted = false
                    break
                }
                if case .text(let chunk) = step {
                    var units = Array(chunk.utf16)
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
                }
                event.flags = []
                event.post(tap: .cghidEventTap)
            }
            if !posted {
                Log.error("insertText: could not create keyboard events")
                return
            }
        }
    }

    /// The most UTF-16 units one typed event carries.
    nonisolated static let typingChunkUnits = 20
    /// The virtual key codes `\n` (Return) and `\t` (Tab) are typed with.
    nonisolated static let returnKey: UInt16 = 36
    nonisolated static let tabKey: UInt16 = 48

    /// What typing `text` takes, in order. Return (`\n`, `\r` and `\r\n`, each one Return) and Tab are
    /// keys; the rest is text in chunks of at most `typingChunkUnits` UTF-16 units. A chunk breaks
    /// only between characters (grapheme clusters), so a surrogate pair, an emoji sequence or a
    /// letter and its combining marks are never split; one character longer than the limit is a
    /// chunk of its own.
    nonisolated static func typingSteps(for text: String) -> [TypingStep] {
        var steps: [TypingStep] = []
        var chunk = ""
        var units = 0
        func flush() {
            if !chunk.isEmpty { steps.append(.text(chunk)) }
            chunk = ""
            units = 0
        }
        for character in text {
            if character == "\n" || character == "\r" || character == "\r\n" {
                flush()
                steps.append(.key(returnKey))
            } else if character == "\t" {
                flush()
                steps.append(.key(tabKey))
            } else {
                let count = character.utf16.count
                if units + count > typingChunkUnits { flush() }
                chunk.append(character)
                units += count
            }
        }
        flush()
        return steps
    }

    // The Dock's private notification entry point triggers Mission Control and friends exactly
    // as the trackpad does, independent of the user's keyboard shortcuts.
    private typealias CoreDockSendNotification = @convention(c) (CFString, Int32) -> Int32
    private static let coreDockSend: CoreDockSendNotification? = {
        // It lives in ApplicationServices, which PureMouse does not otherwise link.
        let framework = "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices"
        guard let handle = dlopen(framework, RTLD_LAZY),
              let symbol = dlsym(handle, "CoreDockSendNotification") else {
            Log.error("CoreDockSendNotification unavailable; using keyboard shortcuts")
            return nil
        }
        return unsafeBitCast(symbol, to: CoreDockSendNotification.self)
    }()

    private static func dock(_ notification: String, fallback: Keystroke?) {
        if let coreDockSend {
            _ = coreDockSend(notification as CFString, 0)
        } else {
            fallback?.post()
        }
    }

    /// Starts a configured `run` command and returns at once. Its output is discarded (`shell`);
    /// a failure is logged once, when it ends.
    private static func run(_ command: String) {
        let process = shell(command)
        process.terminationHandler = { process in
            if let message = exitMessage(command, status: process.terminationStatus,
                                         reason: process.terminationReason) {
                Log.error(message)
            }
        }
        do {
            try process.run()
        } catch {
            Log.error("run \"\(shown(command))\": \(error)")
        }
    }

    /// Opens `target` with `/usr/bin/open`, as Finder would, and returns at once. A failure (no app
    /// with that bundle ID, no such file) is logged once, when `open` ends; its output is discarded.
    private static func open(_ target: OpenTarget) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = openArguments(for: target)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let spec = target.spec
        process.terminationHandler = { process in
            if let message = exitMessage(spec, status: process.terminationStatus,
                                         reason: process.terminationReason, verb: "open") {
                Log.error(message)
            }
        }
        do {
            try process.run()
        } catch {
            Log.error("open \"\(shown(spec))\": \(error)")
        }
    }

    /// Runs the Shortcut named `name` with `/usr/bin/shortcuts` and returns at once. A failure (no
    /// Shortcut by that name, or one that stopped with an error) is logged once, when it ends.
    private static func runShortcut(_ name: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = shortcutArguments(for: name)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            if let message = exitMessage(name, status: process.terminationStatus,
                                         reason: process.terminationReason, verb: "runShortcut") {
                Log.error(message)
            }
        }
        do {
            try process.run()
        } catch {
            Log.error("runShortcut \"\(shown(name))\": \(error)")
        }
    }

    /// `shortcuts run`'s arguments: the name is one argument, after `--` when it could be read as
    /// an option.
    nonisolated static func shortcutArguments(for name: String) -> [String] {
        name.hasPrefix("-") ? ["run", "--", name] : ["run", name]
    }

    /// `open`'s arguments for `target`. Each is one argument, never a shell word, and none can be
    /// read as an option: a path starts with `/` once `~` is expanded, an address with its scheme,
    /// and a bundle ID follows `-b`.
    nonisolated static func openArguments(for target: OpenTarget) -> [String] {
        switch target {
        case .address(let address): [address]
        case .path(let path): [(path as NSString).expandingTildeInPath]
        case .app(let bundleID): ["-b", bundleID]
        }
    }

    /// `/bin/sh -c command` with stdout and stderr on /dev/null: a command's output must not reach
    /// the daemon's log, which only the daemon's own writes are counted and rotated by.
    nonisolated static func shell(_ command: String) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

    /// The log line for a command (or, with `verb` "open" or "runShortcut", what that action was
    /// given) that ended badly, or nil when it exited 0.
    nonisolated static func exitMessage(_ command: String, status: Int32,
                                        reason: Process.TerminationReason, verb: String = "run") -> String? {
        switch reason {
        case .exit where status == 0: nil
        case .exit: "\(verb) \"\(shown(command))\" exited \(status)"
        case .uncaughtSignal: "\(verb) \"\(shown(command))\" ended by signal \(status)"
        @unknown default: "\(verb) \"\(shown(command))\" ended (\(status))"
        }
    }

    /// A command as the log shows it: one line, at most 80 characters.
    nonisolated static func shown(_ command: String) -> String {
        let line = command.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count <= 80 ? line : line.prefix(79) + "…"
    }
}
