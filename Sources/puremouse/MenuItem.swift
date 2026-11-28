import ApplicationServices
import Foundation
import PureMouseKit

/// Where a Menu Item's path led in a menu bar (`MenuSearch.find`). Positions count from 0, the
/// top-level menu.
enum MenuMatch<Item> {
    case found(Item)
    /// Nothing at this position of the path has its title.
    case missing(Int)
    /// The item at this position is there but dimmed, so it cannot be chosen.
    case disabled(Int)
}

/// The rules for finding a Menu Item's path in a menu bar, apart from how the menu bar is read
/// (`MenuItemPress` reads it through Accessibility), so they are tested without an app.
enum MenuSearch {
    /// A title as it is compared: without the spaces around it, and with three full stops read as
    /// the ellipsis menus use ("Find..." is "Find…").
    static func normalised(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "...", with: "…")
    }

    /// Whether a menu's `title` is the one `wanted` names: the same once both are normalised,
    /// ignoring case ("zoom in" is "Zoom In") but not accents ("Resume" is not "Résumé").
    static func matches(_ title: String, _ wanted: String) -> Bool {
        normalised(title).compare(normalised(wanted), options: .caseInsensitive) == .orderedSame
    }

    /// Follows `path` down from `bar`: at each level the first item, in menu order, whose title
    /// matches, which must be enabled to go on. It reads each title only until one matches and
    /// asks only the items on the path whether they are enabled, since each read is a request to
    /// the app. `items` gives what a menu bar, menu or submenu holds; an item with no title (a
    /// separator) never matches. A thrown error ends the search.
    static func find<Item>(_ path: [String], in bar: Item, items: (Item) throws -> [Item],
                           title: (Item) throws -> String?, isEnabled: (Item) throws -> Bool) throws -> MenuMatch<Item> {
        var current = bar
        for (index, wanted) in path.enumerated() {
            var found: Item?
            for item in try items(current) {
                if let text = try title(item), matches(text, wanted) {
                    found = item
                    break
                }
            }
            guard let next = found else { return .missing(index) }
            guard try isEnabled(next) else { return .disabled(index) }
            current = next
        }
        return .found(current)
    }

    /// The log line for a search that did not find something to choose, or nil when it did:
    /// which title was missing or dimmed, cut to 40 characters (`MenuItemPress.message`).
    static func problem<Item>(_ match: MenuMatch<Item>, in path: [String]) -> String? {
        switch match {
        case .found: nil
        case .missing(0): MenuItemPress.message(path, "no menu \"\(short(path[0]))\"")
        case .missing(let index): MenuItemPress.message(path, "no \"\(short(path[index]))\" in \"\(short(path[index - 1]))\"")
        case .disabled(let index): MenuItemPress.message(path, "\"\(short(path[index]))\" is disabled")
        }
    }

    /// A title as a log line names it: normalised, at most 40 characters.
    static func short(_ title: String) -> String {
        let text = normalised(title)
        return text.count <= 40 ? text : String(text.prefix(39)) + "…"
    }
}

/// An Accessibility request that did not get an answer, which ends a Menu Item press.
enum AXFailure: Error, Equatable {
    /// The app did not answer within `MenuItemPress.timeout`.
    case timedOut
    /// macOS refused: PureMouse is not allowed Accessibility.
    case notAllowed
    case other(Int32)

    init(_ error: AXError) {
        switch error {
        case .cannotComplete: self = .timedOut
        case .apiDisabled: self = .notAllowed
        default: self = .other(error.rawValue)
        }
    }
}

/// Chooses a Menu Item's path in the frontmost app's menu bar, through Accessibility, as a person
/// would with the pointer: the app's menu bar, then each title in turn (`MenuSearch`), then a press
/// of the item. Each read is a request to the app, which can be busy for seconds, so it all runs on
/// a queue of its own, never the main thread, where all HID work runs; each request waits at most
/// `timeout`. Nothing runs until a button is pressed, and nothing is kept between presses.
enum MenuItemPress {
    /// How long one request to the app may take: a busy or hung app ends the press within about a
    /// second, not the six seconds Accessibility waits by default.
    static let timeout: Float = 1

    /// One press at a time, in the order the buttons were pressed.
    private static let queue = DispatchQueue(label: "io.github.mblauberg.puremouse.menu-item", qos: .userInitiated)

    /// Starts choosing `path` in the app `pid` and returns at once. `finished` gets the log line for
    /// a press that failed (nil once the item was pressed), on the press's queue.
    static func start(_ path: [String], pid: pid_t, finished: @escaping @Sendable (String?) -> Void) {
        queue.async { finished(press(path, pid: pid)) }
    }

    /// Chooses `path` in the app `pid`, waiting on the app; the log line for a failure, or nil.
    static func press(_ path: [String], pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return failure(.notAllowed, path) }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        do {
            guard let bar = try element(app, kAXMenuBarAttribute) else { return message(path, "the frontmost app has no menu bar") }
            let match = try MenuSearch.find(path, in: bar, items: { try items(of: $0) },
                                            title: { try string($0, kAXTitleAttribute) },
                                            isEnabled: { try isEnabled($0) })
            guard case .found(let item) = match else { return MenuSearch.problem(match, in: path) }
            return pressed(AXUIElementPerformAction(item, kAXPressAction as CFString), path)
        } catch let error as AXFailure {
            return failure(error, path)
        } catch {
            return message(path, "\(error)")
        }
    }

    /// The log line for a press the app answered with `error`, or nil when it was pressed. An app
    /// that took the press but did not answer in time (one that opened a dialog, say, and answers
    /// when it closes) counts as pressed, so it is not logged as a failure.
    static func pressed(_ error: AXError, _ path: [String]) -> String? {
        switch error {
        case .success, .cannotComplete: nil
        default: failure(AXFailure(error), path)
        }
    }

    /// The log line for a press `error` ended.
    static func failure(_ error: AXFailure, _ path: [String]) -> String {
        switch error {
        case .timedOut: message(path, "the app did not answer")
        case .notAllowed: message(path, "Accessibility not allowed (Privacy & Security › Accessibility)")
        case .other(let code): message(path, "Accessibility error \(code)")
        }
    }

    /// One log line for a Menu Item: its path, as `SystemActions.shown` cuts a command, and what
    /// happened.
    static func message(_ path: [String], _ problem: String) -> String {
        "menu \"\(SystemActions.shown(MenuPath.text(path)))\": \(problem)"
    }

    // MARK: Accessibility

    /// `attribute`'s value, or nil when the element has none; any other error is thrown.
    private static func value(_ element: AXUIElement, _ attribute: String) throws -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        switch error {
        case .success: return value
        case .noValue, .attributeUnsupported: return nil
        default: throw AXFailure(error)
        }
    }

    private static func string(_ element: AXUIElement, _ attribute: String) throws -> String? {
        try value(element, attribute) as? String
    }

    /// An element-valued attribute, given the same short timeout: the timeout is the element's.
    private static func element(_ element: AXUIElement, _ attribute: String) throws -> AXUIElement? {
        guard let value = try value(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let found = value as! AXUIElement
        AXUIElementSetMessagingTimeout(found, timeout)
        return found
    }

    private static func children(_ element: AXUIElement) throws -> [AXUIElement] {
        guard let list = try value(element, kAXChildrenAttribute) as? [AXUIElement] else { return [] }
        for child in list { AXUIElementSetMessagingTimeout(child, timeout) }
        return list
    }

    /// What a menu bar, menu bar item or menu item holds: the menu bar's items are its children,
    /// and an item's are in the menu (`AXMenu`) that is its child.
    private static func items(of element: AXUIElement) throws -> [AXUIElement] {
        var items: [AXUIElement] = []
        for child in try children(element) {
            if try string(child, kAXRoleAttribute) == kAXMenuRole {
                items += try children(child)
            } else {
                items.append(child)
            }
        }
        return items
    }

    /// An item that does not say is taken as enabled; pressing it then does what the app does.
    private static func isEnabled(_ element: AXUIElement) throws -> Bool {
        try value(element, kAXEnabledAttribute) as? Bool ?? true
    }
}
