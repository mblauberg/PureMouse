import Foundation

/// The text `puremouse record` writes: `puremouse probe`'s dump of each mouse, then the HID++
/// events they sent, one per line, with the seconds since recording began and the product ID of
/// the interface each came in on.
///
///     == Logi M750 pid=0xb02c page=0x0001 transport=Bluetooth Low Energy
///     …the probe dump…
///     -- input
///     +0.512 pid=0xb02c 11 ff 09 00 00 53 00 00 00 00 00 00 00 00 00 00 00 00 00 00
///
/// Tests build a fake from the dump and replay the events into a session. Only events are kept
/// (`keeps`): never a reply to a request, the daemon's or anyone else's, and never an error.
public enum InputTrace {
    /// The line that ends the dump and starts the events.
    public static let marker = "-- input"

    public struct Event: Equatable, Sendable {
        /// Seconds since recording began.
        public let seconds: Double
        /// The product ID of the interface it came in on, as the dump's `pid=` names it.
        public let productID: Int
        public let report: Report

        public init(seconds: Double, productID: Int, report: Report) {
            self.seconds = seconds
            self.productID = productID
            self.report = report
        }
    }

    /// Whether a trace keeps `report`: an event the mouse or receiver sent unasked (`Report.isEvent`),
    /// not an error, whose byte 3 names the failed request rather than a software ID.
    public static func keeps(_ report: Report) -> Bool {
        report.isEvent && report.featureIndex != 0xFF && report.featureIndex != 0x8F
    }

    /// One event's line, its time to the millisecond.
    public static func line(_ event: Event) -> String {
        String(format: "+%.3f pid=0x%04x ", event.seconds, event.productID)
            + event.report.bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    /// The dump (everything above the marker) and the events below it. Lines that are not events,
    /// such as `#` comments, are skipped; a trace without the marker is all dump and no events.
    public static func parse(_ text: String) -> (dump: String, events: [Event]) {
        let lines = text.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == marker }) else {
            return (text, [])
        }
        let events = lines[(start + 1)...].compactMap(event)
        return (lines[..<start].joined(separator: "\n"), events)
    }

    /// The dump's part for one interface: from its `== … pid=0x…` heading to the next heading.
    public static func section(of dump: String, productID: Int) -> String? {
        let heading = Substring(String(format: "pid=0x%04x", productID))
        var sections: [[String]] = []
        for line in dump.components(separatedBy: .newlines) {
            if line.hasPrefix("== ") {
                sections.append([line])
            } else if !sections.isEmpty {
                sections[sections.count - 1].append(line)
            }
        }
        return sections.first { $0[0].split(separator: " ").contains(heading) }?.joined(separator: "\n")
    }

    private static func event(_ line: String) -> Event? {
        let words = line.split(separator: " ")
        guard words.count >= 6, words[0].hasPrefix("+"), let seconds = Double(words[0].dropFirst()),
              words[1].hasPrefix("pid=0x"), let productID = Int(words[1].dropFirst(6), radix: 16) else { return nil }
        let bytes = words[2...].compactMap { $0.count == 2 ? UInt8($0, radix: 16) : nil }
        guard bytes.count == words.count - 2, let report = Report(bytes: bytes) else { return nil }
        return Event(seconds: seconds, productID: productID, report: report)
    }
}
