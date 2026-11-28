import PureMouseKit

/// The Easy-Switch computers a mouse reports, for Switch to Computer in the menu, the picker and
/// About This Mouse, read from the daemon's status alone: the menu and Settings never open HID
/// devices, and the daemon sends the switch (`AppModel.switchComputer`).
public enum EasySwitch {
    public struct Computer: Equatable, Sendable, Identifiable {
        /// 1-based, as the mouse's channel lights and `{"switchComputer": N}` number them.
        public var number: Int
        /// The name the computer gave the mouse, where it reports one.
        public var name: String?
        /// False for an empty channel; nil where the mouse does not say.
        public var paired: Bool?
        /// The computer the mouse is on now: this Mac.
        public var current: Bool

        public var id: Int { number }
        /// A Switch can be offered: another computer, not known to be empty.
        public var canSwitch: Bool { !current && paired != false }

        public init(number: Int, name: String? = nil, paired: Bool? = nil, current: Bool = false) {
            self.number = number
            self.name = name
            self.paired = paired
            self.current = current
        }
    }

    /// The computers `device` can switch between, at most `Action.computerRange`'s three. None for
    /// a mouse that reports no hosts or only one: there is nowhere to switch to.
    public static func computers(_ device: Status.Device) -> [Computer] {
        guard let hosts = device.hosts, hosts.slots.count >= 2 else { return [] }
        return hosts.slots.prefix(Action.computerRange.upperBound).enumerated().map { index, slot in
            Computer(number: index + 1, name: slot.name.flatMap { $0.isEmpty ? nil : $0 },
                     paired: slot.paired, current: hosts.current == index)
        }
    }

    /// Whether `device` reports host switching.
    public static func offers(_ device: Status.Device) -> Bool { !computers(device).isEmpty }

    /// Whether a switch for `device` can be asked of the daemon now: it is online, and the request
    /// can name it, by its device key, or as every mouse when it is the only one online
    /// (`Control.SwitchComputer.device`). Mice of one model share a key, so both would switch.
    public static func canAsk(_ device: Status.Device, among devices: [Status.Device]) -> Bool {
        device.online && (device.deviceKey != nil || devices.filter(\.online).count == 1)
    }

    /// Under About This Mouse's Switch buttons: nothing on this Mac brings the mouse back.
    public static let comeBackCaption = "Press the mouse's Easy-Switch button to come back."
}

extension ControlAvailability {
    /// Switch to Computer `computer` in the picker for `devices` (`AppModel.capabilityDevices(in:)`):
    /// available where one of them has that computer, else shown only while it is bound, with the
    /// caption. No known mouse leaves it available, as every control is (offline editing).
    public static func switchComputer(_ computer: Int, devices: [Status.Device], configured: Bool) -> ControlAvailability {
        let offered = devices.isEmpty || devices.contains { EasySwitch.computers($0).count >= computer }
        if offered { return .available }
        return configured ? .unsupportedButConfigured : .hidden
    }
}
