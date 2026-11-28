import CoreGraphics
import PureMouseKit

/// Which modifier key is held alone, for Modifier Keys (#161). Read from the session's combined
/// keyboard state when the wheel turns, so nothing listens for keys in between.
enum ModifierKeys {
    static func held() -> Config.Modifiers.Key? {
        held(CGEventSource.flagsState(.combinedSessionState))
    }

    /// The one key of the four that `flags` holds, or nil for none or several: an entry matches
    /// only its key alone, so Shift with Option is neither Shift's nor Option's. Caps Lock and fn
    /// are not modifier keys here.
    static func held(_ flags: CGEventFlags) -> Config.Modifiers.Key? {
        let down = keys.filter { flags.contains($0.0) }
        return down.count == 1 ? down[0].1 : nil
    }

    /// The flag `key` sets on an event.
    static func mask(_ key: Config.Modifiers.Key) -> CGEventFlags {
        keys.first { $0.1 == key }!.0
    }

    private static let keys: [(CGEventFlags, Config.Modifiers.Key)] = [
        (.maskShift, .shift), (.maskAlternate, .option), (.maskCommand, .command), (.maskControl, .control),
    ]
}
