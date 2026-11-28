import Foundation
import PureMouseKit
import Testing
@testable import PureMouseAppSupport

// `{"switchComputer": N}` (#163) as Settings reads, names and writes it, wherever an action goes.

@Test func aSwitchComputerBindingReadsAndNamesItsComputer() {
    #expect(ButtonAction(json: ["switchComputer": 2]) == .switchComputer(2))
    #expect(ButtonAction(json: ["switchComputer": NSNumber(value: 3)]) == .switchComputer(3))
    #expect(ButtonAction.switchComputer(2).label == "Switch to Computer 2")
    #expect(ButtonAction.switchComputer(2).spokenLabel == "Switch to Computer 2")
    #expect(!ButtonAction.switchComputer(1).isWhileHeld)
    #expect(ButtonAction.switchComputer(3).json as? [String: Int] == ["switchComputer": 3])
}

@Test func aSwitchComputerBindingRoundTripsOnEveryTrigger() throws {
    var config = ConfigTree()
    config.bind("back", to: .switchComputer(2))
    #expect(config.root as NSDictionary == ["buttons": ["back": ["switchComputer": 2]]] as NSDictionary)
    #expect(config.binding("back") == .switchComputer(2))
    config.bindTrigger("forward", "click", to: .switchComputer(1))
    config.bindTrigger("forward", "doubleClick", to: .switchComputer(2))
    config.bindTrigger("forward", "hold", to: .switchComputer(3))
    config.bind("gesture", direction: "up", to: .switchComputer(1))
    config.setThumbWheel("left", to: .switchComputer(1), at: ["thumbWheel"])
    config.setThumbWheel("right", to: .switchComputer(2), at: ["thumbWheel"])
    #expect(config.thumbWheel(at: ["thumbWheel"]).pair == .init(left: .switchComputer(1), right: .switchComputer(2)))
    // What Settings writes, Kit reads.
    try ConfigCheck.validate(config.data())
    let kit = try JSONDecoder().decode(Config.self, from: config.data())
    guard case .action(.switchComputer(2))? = kit.bindings[0x0053] else { Issue.record("back"); return }
    guard case .gesture(let forward)? = kit.bindings[0x0056] else { Issue.record("forward"); return }
    #expect(forward.click == .switchComputer(1) && forward.doubleClick == .switchComputer(2)
            && forward.hold == .switchComputer(3))
    guard case .gesture(let gesture)? = kit.bindings[0x00C3] else { Issue.record("gesture"); return }
    #expect(gesture.up == .switchComputer(1))
    #expect(kit.thumbWheel?.mode == .actions(left: .switchComputer(1), right: .switchComputer(2)))
}

@Test func theComputersAreThoseTheMouseReportsAndOnlyOthersCanBeSwitchedTo() {
    var device = Status.Device(id: "1", name: "MX Master 3S", connection: .bluetooth, online: true, battery: nil,
                               dpi: nil, dpiSteps: [], wheelMode: nil, controls: [])
    #expect(EasySwitch.computers(device).isEmpty && !EasySwitch.offers(device))
    device.hosts = .init(current: 0, slots: [.init(name: "Studio", paired: true)])
    #expect(EasySwitch.computers(device).isEmpty)  // one channel: nowhere to switch to
    device.hosts = .init(current: 0, slots: [.init(name: "Studio", paired: true), .init(name: "", paired: true),
                                             .init(paired: false), .init(name: "Fourth", paired: true)])
    let computers = EasySwitch.computers(device)
    #expect(computers == [.init(number: 1, name: "Studio", paired: true, current: true),
                          .init(number: 2, name: nil, paired: true),
                          .init(number: 3, name: nil, paired: false)])
    #expect(computers.map(\.canSwitch) == [false, true, false])
    // A mouse with only 0x1814 says nothing of pairing: the computer may be there.
    device.hosts = .init(current: 1, slots: [.init(), .init(), .init()])
    #expect(EasySwitch.computers(device).map(\.canSwitch) == [true, false, true])
}
