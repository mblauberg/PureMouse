#if DEBUG
import AppKit
import PureMouseAppSupport

/// Development only, so screenshots can be taken without clicking: `PUREMOUSE_DEV_PANE=<pane>`
/// opens Settings on a tab (`general`, `mouse`, `apps`, `about`) or a Mouse segment (`buttons`,
/// `scrolling`, `pointer`), and `PUREMOUSE_DEV_APPEARANCE=light|dark` overrides the system
/// appearance. On Mouse › Buttons or an app's Buttons page, `PUREMOUSE_DEV_PICKER=<button>` opens a
/// button's action picker (`<button>.<trigger>`, such as `forward.hold`, a child row's, with the row
/// expanded), `PUREMOUSE_DEV_EXPAND=<button>` shows a button's Double-click and Hold rows and
/// `PUREMOUSE_DEV_SHORTCUT=<button>` its shortcut sheet (`PUREMOUSE_DEV_OPEN=<button>` its Open
/// sheet and `PUREMOUSE_DEV_RUN_SHORTCUT=<button>` its Run Shortcut sheet,
/// `PUREMOUSE_DEV_MENU_ITEM=<button>` its Menu Item sheet, `PUREMOUSE_DEV_SEQUENCE=<button>` its
/// Sequence sheet with four steps,
/// `PUREMOUSE_DEV_INSERT_TEXT=<button>` its Insert Text sheet, `PUREMOUSE_DEV_RUN_SCRIPT=<button>` its
/// Run Script sheet on AppleScript, or on Shell with `PUREMOUSE_DEV_RUN_SCRIPT_SHELL=1`, on Mouse ›
/// Buttons only). On the Apps pane,
/// `PUREMOUSE_DEV_APP=<bundle id>` opens (or adds) that app's page, `PUREMOUSE_DEV_APP_SEGMENT=
/// buttons|scrolling` shows one of its segments, and `PUREMOUSE_DEV_SHORTCUT=<button>` opens that
/// button's shortcut editor sheet over it. `PUREMOUSE_DEV_SHORTCUT_TEXT=1` shows that sheet's
/// "Enter as Text…" text field, for a capture (`ShortcutSheet`).
/// `PUREMOUSE_DEV_SHEET=<name>` opens a sheet: `presets` (Mouse › Pointer) through a `ShowRequest`,
/// `presets-editing` the same with its first row focused (nothing is written), or a sheet on the
/// pane shown (`DevSheet`).
/// `PUREMOUSE_DEV_MOUSE=<device key>` edits that mouse's settings, as the Mouse pop-up would
/// (`SettingsWindowController.init`); `PUREMOUSE_DEV_OTHERS=1` opens Buttons' "Other controls".
/// On Buttons' device card, `PUREMOUSE_DEV_HOVER=<part>` (`middle`, `top`, `forward`, `back`, `thumbWheel`,
/// `thumbRest`) shows that part hovered, `PUREMOUSE_DEV_BUTTON=<button>` selects a button as a click
/// would and `PUREMOUSE_DEV_FOUND=<button>` marks the row Find by Pressing found. On Scrolling,
/// `PUREMOUSE_DEV_ARRIVAL=mainWheel|thumbWheel` arrives as the card sends one there, and
/// `PUREMOUSE_DEV_ARRIVAL_HOLD=1` keeps its outline from fading.
/// `PUREMOUSE_DEV_THEN_APP=<bundle id>` asks for that app's page after `PUREMOUSE_DEV_THEN_DELAY`
/// seconds (default 1), as the status menu's "Settings for <app>…" does with a page already open.
/// `PUREMOUSE_DEV_KEY=esc|cmd-[` sends that key to the window after `PUREMOUSE_DEV_KEY_DELAY`
/// seconds (default 1.5), as the keyboard would.
/// `PUREMOUSE_DEV_CAPTURE=<file.png>` saves the windows to that file and quits (`DevCapture`).
/// `PUREMOUSE_DEV_AX_DUMP=1` prints every control's accessibility role, label and size for each
/// tab and segment, or for what the hooks above open, and quits (`DevAXDump`).
@MainActor
public enum DevHooks {
    /// Whether the shortcut sheet opens with its text field shown (`PUREMOUSE_DEV_SHORTCUT_TEXT=1`).
    static var shortcutTextRequested: Bool {
        ProcessInfo.processInfo.environment["PUREMOUSE_DEV_SHORTCUT_TEXT"] == "1"
    }

    /// The sheet to open on `pane`, only when `PUREMOUSE_DEV_PANE` names it: Mouse builds more
    /// than the segment shown, so a check without the pane opened Scrolling's sheet over Buttons.
    static func sheet(on pane: String) -> DevSheet? {
        let environment = ProcessInfo.processInfo.environment
        guard environment["PUREMOUSE_DEV_PANE"] == pane else { return nil }
        return environment["PUREMOUSE_DEV_SHEET"].flatMap(DevSheet.init(rawValue:))
    }

    /// `PUREMOUSE_DEV_SHEET=presets-editing`: the Presets sheet focuses its first row as it appears.
    static var focusesFirstPreset: Bool {
        ProcessInfo.processInfo.environment["PUREMOUSE_DEV_SHEET"] == "presets-editing"
    }

    /// Sends a key to the key window through the application, so its key equivalents run as for a keypress.
    private static func send(key name: String) {
        let (characters, code, flags): (String, UInt16, NSEvent.ModifierFlags) =
            name == "esc" ? ("\u{1B}", 53, []) : ("[", 33, .command)
        guard let window = NSApp.orderedWindows.first(where: { $0.isVisible && $0.sheetParent == nil }) else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false,
                                               keyCode: code) else { continue }
            NSApp.sendEvent(event)
        }
    }

    public static func run(show: @escaping (ShowRequest) -> Void) {
        let environment = ProcessInfo.processInfo.environment
        // The menu bar app's `DevHooks` reads the same variable the same way.
        switch environment["PUREMOUSE_DEV_APPEARANCE"] {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        if let pane = environment["PUREMOUSE_DEV_PANE"].flatMap(SettingsPane.init(rawValue:)) {
            show(ShowRequest(pane: pane))
            // A launch from a terminal is not allowed to take focus cooperatively.
            NSApp.activate(ignoringOtherApps: true)
        }
        switch environment["PUREMOUSE_DEV_SHEET"] {
        case "presets", "presets-editing": show(ShowRequest(sheet: .presets))
        default: break
        }
        if let id = environment["PUREMOUSE_DEV_THEN_APP"] {
            let delay = environment["PUREMOUSE_DEV_THEN_DELAY"].flatMap(Double.init) ?? 1
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { show(ShowRequest(app: id)) }
        }
        if let name = environment["PUREMOUSE_DEV_KEY"] {
            let delay = environment["PUREMOUSE_DEV_KEY_DELAY"].flatMap(Double.init) ?? 1.5
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { send(key: name) }
        }
        DevCapture.schedule(environment)
        if let target = environment["PUREMOUSE_DEV_FILMSTRIP_TO"] {
            DevCapture.filmstrip(environment) {
                if let pane = SettingsPane(rawValue: target) {
                    show(ShowRequest(pane: pane))
                } else if target == "back" {
                    send(key: "esc")
                } else if target.hasPrefix("app:") {
                    show(ShowRequest(app: String(target.dropFirst(4))))
                }
            }
        }
        DevAXDump.schedule(environment, show: show)
    }
}

/// A sheet `PUREMOUSE_DEV_SHEET` opens: one case per sheet; a pane checks `DevHooks.sheet(on:)` as
/// it appears.
enum DevSheet: String {
    /// The pane's Advanced… sheet (General, Mouse › Buttons, Mouse › Scrolling).
    case advanced
    /// About This Mouse, for the first mouse in General › Status.
    case aboutMouse
}
#endif
