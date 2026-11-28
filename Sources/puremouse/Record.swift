import Foundation
import HIDPP

/// `puremouse record [seconds]`: the probe's dump, then each HID++ event the mice send, with its
/// time, in the trace format tests replay (`InputTrace`, docs/development.md, Input traces).
/// It sends only the probe's get-style requests and writes nothing to a mouse, so it records
/// what the PureMouse running beside it has taken over: a diverted button, a wheel, gesture
/// movement. Ordinary pointer movement and keystrokes are not HID++ events and never appear.
@MainActor
enum Record {
    static func run(monitor: HIDMonitor, seconds: Double?) async {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        print("# puremouse record: PureMouse \(version) on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        await Probe.run(monitor: monitor)
        print(InputTrace.marker)
        let start = ContinuousClock.now
        monitor.onReport = { interface, report in
            guard InputTrace.keeps(report) else { return }
            let elapsed = (ContinuousClock.now - start).components
            let event = InputTrace.Event(seconds: Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18,
                                         productID: interface.productID, report: report)
            print(InputTrace.line(event))
        }
        let until = seconds.map { String(format: " for %g s", $0) } ?? "; press Control-C to stop"
        FileHandle.standardError.write(Data("Recording\(until).\n".utf8))
        guard let seconds else { return }
        try? await Task.sleep(for: .seconds(seconds))
        exit(0)
    }
}
