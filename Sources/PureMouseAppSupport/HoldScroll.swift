import PureMouseKit

/// Hold and Scroll's rows on Mouse › Buttons and an app's page (#161): the Hold row's second form,
/// whose child row picks what turning the wheel does while the button is held, as a button's table
/// sets it with `scroll` (docs/configuration.md, Buttons, actions and gestures). The writes are
/// `ConfigTree.bindHoldAndScroll` and `bindHoldScrollAction`; this type says what the rows show.
public enum HoldScrollChoice {
    /// The row's title, and the Hold row's entry for the form.
    public static let title = "Hold and Scroll"
    /// The values the pop-up lists, in its order: the thumb wheel's pairs, then the two scrolls.
    public static let values = ["volume", "zoom", "tabs", "spaces", "sideways", "slow"]
    /// What the pop-up shows for `{"up": …, "down": …}`, which reveals Scroll up and Scroll down.
    public static let customValue = "custom"
    /// The pop-up's entries: `values`, then Custom.
    public static let menu = values + [customValue]
    /// The value written when Hold and Scroll is chosen on the Hold row.
    public static let seed = "volume"
    /// The names of the two Custom rows, by the config key they set.
    public static let directions = ["up", "down"]

    /// A value in words (docs/ui-language.md).
    public static func label(_ value: String) -> String { ButtonAction.holdAndScrollLabel(value) }

    /// The trigger name a Custom action row binds through (`ConfigTree.bindTrigger`): "scroll.up".
    public static func trigger(_ direction: String) -> String { "scroll.\(direction)" }

    /// The direction a trigger name from `trigger(_:)` stands for, nil for any other trigger.
    public static func direction(ofTrigger trigger: String) -> String? {
        let prefix = "scroll."
        guard trigger.hasPrefix(prefix) else { return nil }
        let direction = String(trigger.dropFirst(prefix.count))
        return directions.contains(direction) ? direction : nil
    }

    /// A direction row's title.
    public static func directionTitle(_ direction: String) -> String {
        direction == "up" ? "Scroll up" : "Scroll down"
    }

    /// The value a Hold row's action stands for: nil unless it is Hold and Scroll.
    public static func value(of action: ButtonAction) -> String? {
        if case .holdAndScroll(let value) = action { value } else { nil }
    }

    /// The child row's value for a button as its scope shows it: the scope's own, the one it
    /// inherits, and so the one in effect. All nil while the Hold row is no Hold and Scroll.
    public struct Reading: Equatable, Sendable {
        public let own: String?
        public let inherited: String?

        /// The row shows while Hold and Scroll applies, here or from a wider scope.
        public var isShown: Bool { effective != nil }
        public var effective: String? { own ?? inherited }
        /// Custom is in effect, so Scroll up and Scroll down show.
        public var isCustom: Bool { effective == HoldScrollChoice.customValue }
    }

    public static func reading(of button: AppButton) -> Reading {
        let hold = button.hold
        let own = value(of: hold.own)
        // A hold form of the scope's own (another action, Hold and Move) hides the wider one.
        let inherited = hold.own == .standard ? value(of: hold.inherited) : nil
        return Reading(own: own, inherited: inherited)
    }
}
