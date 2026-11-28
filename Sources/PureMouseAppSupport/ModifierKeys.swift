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
    /// entry the file sets applies whether or not smooth scrolling is on. Custom is only ever read
    /// (`{up, down}`, which the file sets), so choosing it again keeps the file's entry.
    public static func choose(_ value: String, for key: Config.Modifiers.Key, in config: inout ConfigTree,
                              scope: ConfigScope) {
        guard value != customValue else { return }
        config.set(["scroll": value], at: ["modifiers", key.rawValue], in: scope)
    }

    // MARK: An app's page

    /// The entry an app sets for `key` itself (`apps.<app>.modifiers`); nil while it leaves the key
    /// to the mice.
    public static func own(_ key: Config.Modifiers.Key, in config: ConfigTree, app: String) -> String? {
        switch config[ConfigTree.appScope(app).prefix + path(key)] {
        case nil: return nil
        case let name as String where values.contains(name): return name
        case is [String: Any]: return customValue
        default: return Config.Modifiers.normalValue  // a value Kit rejects; the file's error says so
        }
    }

    /// What `key` does on each of the mice an app falls back to (`AppModel.appInheritedScopes`).
    public static func inherited(_ key: Config.Modifiers.Key, in config: ConfigTree,
                                 mice: [ConfigScope]) -> Applied<String> {
        Applied((mice.isEmpty ? [.global] : mice).map { value(key, in: config, scope: $0) })
    }

    /// Gives `key` back to the mice in `app`.
    public static func reset(_ key: Config.Modifiers.Key, in config: inout ConfigTree, app: String) {
        config.set(nil, at: paths(key)[0], in: ConfigTree.appScope(app))
    }

    /// The collapsed section's caption on an app's page: the keys the app sets, in the rows'
    /// order ("Command: Zoom. Option: Scroll Slowly."), else nil.
    public static func summary(in config: ConfigTree, app: String) -> String? {
        let set = Config.Modifiers.Key.allCases.compactMap { key in
            own(key, in: config, app: app).map { "\(title(key)): \(label($0))." }
        }
        return set.isEmpty ? nil : set.joined(separator: " ")
    }
}
