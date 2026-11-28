import Foundation

// Modifier Keys (#161, ADR 24): `"modifiers": {"option": {"scroll": "slow"}}`. What the main wheel
// does while exactly one modifier key is held, in the values Hold and Scroll takes. A section of
// the top level, a device entry and an app, layered per modifier.

extension Config {
    public struct Modifiers: Equatable, Sendable {
        public enum Key: String, CaseIterable, Comparable, Sendable {
            case shift, option, command, control

            public static func < (a: Key, b: Key) -> Bool {
                allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
            }
        }

        /// The value that turns an entry off: the wheel scrolls as usual (Normal Scrolling).
        public static let normalValue = "none"

        /// What the wheel does while each key alone is held; a key with no entry scrolls normally.
        public var scroll: [Key: HoldScroll]
        /// Whether a config file sets any entry, as opposed to the built-in Shift one alone. Only
        /// then may the section take the wheel over: the built-in entry applies only where the
        /// wheel already runs through PureMouse, as Shift's sideways scrolling always has.
        public var isConfigured = false

        /// With nothing configured, Shift and the wheel scroll sideways.
        public static let builtIn = Modifiers(scroll: [.shift: .sideways])

        public init(scroll: [Key: HoldScroll], isConfigured: Bool = false) {
            self.scroll = scroll
            self.isConfigured = isConfigured
        }

        /// Whether the wheel must come to PureMouse for this scope's entries.
        public var takesOverWheel: Bool { isConfigured && !scroll.isEmpty }

        /// The keys `c` names, on top of `base`; `"none"` removes an inherited entry.
        init(_ c: KeyedDecodingContainer<AnyKey>, base: Modifiers) throws {
            self = base
            for key in c.allKeys.sorted(by: { $0.stringValue < $1.stringValue }) {
                guard let modifier = Key(rawValue: key.stringValue) else {
                    throw DecodingError.dataCorruptedError(forKey: key, in: c,
                        debugDescription: "unknown modifier key; use shift, option, command or control")
                }
                let entry = try c.nestedContainer(keyedBy: AnyKey.self, forKey: key)
                for field in entry.allKeys where field.stringValue != "scroll" {
                    throw DecodingError.dataCorruptedError(forKey: field, in: entry, debugDescription: "use scroll")
                }
                guard entry.contains(AnyKey("scroll")) else { continue }
                isConfigured = true
                if (try? entry.decode(String.self, forKey: AnyKey("scroll"))) == Self.normalValue {
                    scroll[modifier] = nil
                } else {
                    scroll[modifier] = try entry.decode(HoldScroll.self, forKey: AnyKey("scroll"))
                }
            }
        }
    }
}
