import PureMouseKit

/// Modifier Keys' rows in Scrolling's Advanced… sheet (#161): what the main wheel does while a key
/// alone is held, as `modifiers.<key>.scroll` sets it (docs/configuration.md, Modifier Keys).
public enum ModifierKeyChoice {
    /// The values a row offers, in its order: Normal Scrolling, then Hold and Scroll's.
    public static let values = [Config.Modifiers.normalValue, "sideways", "slow", "zoom", "volume", "tabs", "spaces"]
    /// What a row shows for `{"up": …, "down": …}`, which only the file sets.
    public static let customValue = "custom"

    /// A row's title: the key as macOS names it.
    public static func title(_ key: Config.Modifiers.Key) -> String {
        switch key {
        case .shift: "Shift"
        case .option: "Option"
        case .command: "Command"
        case .control: "Control"
        }
    }

    /// A value in words (docs/ui-language.md).
    public static func label(_ value: String) -> String {
        value == Config.Modifiers.normalValue ? "Normal Scrolling" : ButtonAction.holdAndScrollLabel(value)
    }

    static func path(_ key: Config.Modifiers.Key) -> [String] { ["modifiers", key.rawValue, "scroll"] }

    /// Every key's path, for a row's override note and reset.
    public static func paths(_ key: Config.Modifiers.Key) -> [[String]] { [["modifiers", key.rawValue]] }

    /// The value in effect for `key` in `scope`: the entry the scope or a wider one sets, else the
    /// built-in one. That is Shift's Scroll Sideways only while smooth scrolling is on, since the
    /// wheel is otherwise native and Shift does what macOS does with it.
    public static func value(_ key: Config.Modifiers.Key, in config: ConfigTree, scope: ConfigScope) -> String {
        switch config.resolved(path(key), in: scope) {
        case let name as String where values.contains(name): return name
        case is [String: Any]: return customValue
        case nil: return key == .shift && config.smoothScrollEnabled(in: scope) ? "sideways" : Config.Modifiers.normalValue
        default: return Config.Modifiers.normalValue  // a value Kit rejects; the file's error says so
        }
    }

    /// Sets `key`'s entry in `scope`. Every choice is written, Shift's built-in one included: an
    /// entry the file sets applies whether or not smooth scrolling is on.
    public static func choose(_ value: String, for key: Config.Modifiers.Key, in config: inout ConfigTree,
                              scope: ConfigScope) {
        config.set(["scroll": value], at: ["modifiers", key.rawValue], in: scope)
    }
}
