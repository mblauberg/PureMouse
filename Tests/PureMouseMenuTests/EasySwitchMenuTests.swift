import Foundation
import PureMouseAppSupport
import PureMouseKit
import Testing
@testable import PureMouseMenu

/// The Easy-Switch submenu (#163): only while a mouse answering now reports host switching, this
/// Mac checked, an empty channel disabled, and a section per mouse with two or more.
struct EasySwitchMenuTests {
    static let masterKey = "mb03400000000"
    static let anywhereKey = "mb03300000000"

    static func mouse(_ id: String, name: String, key: String?, online: Bool = true,
                      hosts: Status.Device.Hosts?) -> Status.Device {
        var device = Status.Device(id: id, name: name, connection: .receiver, online: online,
                                   battery: .init(percent: 80, level: .good, charging: false), dpi: 800,
                                   dpiSteps: [400, 800, 1600], wheelMode: .ratchet, controls: [], model: key)
        device.hosts = hosts
        return device
    }

    static let masterHosts = Status.Device.Hosts(current: 0, slots: [
        .init(name: "Studio", paired: true), .init(name: "MacBook Air", paired: true), .init(paired: false),
    ])
    static let master = mouse("a", name: "MX Master 3S", key: masterKey, hosts: masterHosts)

    private func easySwitch(_ devices: [Status.Device], paused: Bool = false) -> MenuItem? {
        var state = MenuPlanTests.running(devices)
        state.paused = paused
        for case let .item(item) in MenuPlan.rows(for: state, option: false) where item.title == "Easy-Switch" {
            return item
        }
        return nil
    }

    private func dump(_ item: MenuItem?) -> String {
        MenuPlanTests().dump(item?.submenu ?? [])
    }

    @Test func noMouseThatReportsHostSwitchingHasNoSubmenu() {
        #expect(easySwitch([]) == nil)
        #expect(easySwitch([Self.mouse("a", name: "M750", key: "m4082", hosts: nil)]) == nil)
        // One channel: nowhere to switch to.
        #expect(easySwitch([Self.mouse("a", name: "M750", key: "m4082",
                                       hosts: .init(current: 0, slots: [.init(name: "Studio", paired: true)]))]) == nil)
        // Asleep, or PureMouse off or paused: nothing to send to.
        #expect(easySwitch([Self.mouse("a", name: "MX Master 3S", key: Self.masterKey, online: false,
                                       hosts: Self.masterHosts)]) == nil)
        #expect(easySwitch([Self.master], paused: true) == nil)
        var off = MenuPlanTests.running([Self.master])
        off.daemonRunning = false
        #expect(!MenuPlanTests().lines(off).contains("Easy-Switch"))
    }

    @Test func oneMouseListsItsComputersUnderPointerSpeed() throws {
        let rows = MenuPlanTests().lines(MenuPlanTests.running([Self.master]))
        #expect(rows.contains("""
              Edit Presets… [-> editPresets(device: nil)]
            Easy-Switch
              Computer 1 · This Mac [on, disabled]
              Computer 2 · MacBook Air [-> switchComputer(2, device: Optional("mb03400000000"))]
              Computer 3 · Not Paired [disabled]
            ---
            Pause PureMouse
            """))
        let items = try #require(easySwitch([Self.master])?.submenu).compactMap { row -> MenuItem? in
            if case .item(let item) = row { item } else { nil }
        }
        #expect(items.map(\.spoken) == ["Computer 1, This Mac", "Computer 2, MacBook Air", "Computer 3, Not Paired"])
    }

    @Test func aMouseThatNamesNoComputerShowsTheNumbersAlone() {
        // Only 0x1814: the count and the current one, nothing of names or pairing.
        let bare = Self.mouse("a", name: "MX Master 2S", key: "m406900000001", hosts: .init(current: 1, slots: [.init(), .init(), .init()]))
        #expect(dump(easySwitch([bare])) == """
            Computer 1 [-> switchComputer(1, device: Optional("m406900000001"))]
            Computer 2 · This Mac [on, disabled]
            Computer 3 [-> switchComputer(3, device: Optional("m406900000001"))]
            """)
    }

    @Test func twoMiceGetASectionEachAndTheRequestNamesTheMouse() throws {
        let anywhere = Self.mouse("b", name: "MX Anywhere 3S", key: Self.anywhereKey, hosts: .init(current: 1, slots: [
            .init(name: "Studio", paired: true), .init(name: "Mac mini", paired: true),
        ]))
        // A mouse without host switching gets no section.
        let other = Self.mouse("c", name: "M750", key: "m4082", hosts: nil)
        let item = easySwitch([Self.master, other, anywhere])
        #expect(dump(item) == """
            section MX Master 3S
            Computer 1 · This Mac [on, disabled]
            Computer 2 · MacBook Air [-> switchComputer(2, device: Optional("mb03400000000"))]
            Computer 3 · Not Paired [disabled]
            section MX Anywhere 3S
            Computer 1 · Studio [-> switchComputer(1, device: Optional("mb03300000000"))]
            Computer 2 · This Mac [on, disabled]
            """)
        let spoken = try #require(item?.submenu).compactMap { row -> String? in
            if case .item(let item) = row { item.spoken } else { nil }
        }
        #expect(spoken.first == "Computer 1, This Mac, MX Master 3S")
        #expect(spoken.last == "Computer 2, This Mac, MX Anywhere 3S")
    }

    @Test func miceOfOneModelShareTheirSectionAndAKeylessMouseCountsOnlyAlone() {
        let twin = Self.mouse("b", name: "MX Master 3S", key: Self.masterKey, hosts: Self.masterHosts)
        #expect(!dump(easySwitch([Self.master, twin])).contains("section"))
        let keyless = Self.mouse("k", name: "Mouse", key: nil, hosts: Self.masterHosts)
        #expect(dump(easySwitch([keyless])).contains("switchComputer(2, device: nil)"))
        // Beside another mouse a request could not name it.
        #expect(!dump(easySwitch([keyless, Self.master])).contains("device: nil"))
    }
}
