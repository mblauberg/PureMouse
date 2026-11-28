import Foundation
import Testing
@testable import HIDPP

/// `puremouse record`'s text: which reports it keeps, and that its lines read back.
@Suite struct InputTraceTests {
    func report(_ bytes: [UInt8]) -> Report { Report(bytes: bytes)! }

    @Test func keepsEventsAndNotRepliesOrErrors() {
        // A diverted button (HID++ 2.0 event: software ID 0).
        #expect(InputTrace.keeps(report([0x11, 0xFF, 0x09, 0x00, 0x00, 0x53])))
        // A receiver's connection notification (HID++ 1.0, sub-ID 0x41, data in byte 3).
        #expect(InputTrace.keeps(report([0x10, 0x01, 0x41, 0x14, 0x00, 0x2C, 0xB0])))
        // A reply to the daemon's request (software ID 1) or the probe's (2…7).
        #expect(!InputTrace.keeps(report([0x11, 0xFF, 0x09, 0x01, 0x00, 0x53])))
        #expect(!InputTrace.keeps(report([0x11, 0xFF, 0x0E, 0x27])))
        // A long report at a 1.0 sub-ID with a software ID is someone's reply, not a notification.
        #expect(!InputTrace.keeps(report([0x11, 0x01, 0x41, 0x13])))
        // Errors: byte 3 is the failed feature index, which can end in 0.
        #expect(!InputTrace.keeps(report([0x11, 0xFF, 0xFF, 0x10, 0x01, 0x02])))
        #expect(!InputTrace.keeps(report([0x10, 0x01, 0x8F, 0x80, 0x02, 0x02, 0x00])))
    }

    @Test func aLineReadsBackAsItsEvent() throws {
        // As a report arrives: padded to its length.
        let event = InputTrace.Event(seconds: 1.5, productID: 0xB02C,
                                     report: report(report([0x11, 0xFF, 0x09, 0x00, 0x00, 0x53]).bytes))
        let line = InputTrace.line(event)
        #expect(line == "+1.500 pid=0xb02c 11 ff 09 00 00 53" + String(repeating: " 00", count: 14))
        let parsed = InputTrace.parse("== x pid=0xb02c\n\(InputTrace.marker)\n\(line)\n")
        #expect(parsed.events == [event])
        #expect(parsed.dump == "== x pid=0xb02c")
    }

    @Test func linesThatAreNotEventsAreSkipped() {
        let text = """
        # a comment
        == Logi M750 pid=0xb02c page=0x0001
        -- input
        # the person pressed Back here
        +0.100 pid=0xb02c 11 ff 09 00 00 53
        +x pid=0xb02c 11 ff 09 00
        +0.200 pid=0xb02c 11 ff zz 00 00 53
        +0.300 pid=0xb02c 99 ff 09 00 00 53

        """
        let parsed = InputTrace.parse(text)
        #expect(parsed.events.map(\.seconds) == [0.1])
        #expect(InputTrace.parse("no marker").events.isEmpty)
    }

    @Test func aSectionIsOneInterfacesDump() {
        let dump = """
        # header
        == Receiver pid=0xc548 page=0xff00
        -- index 1: HID++ 4.5
          name: MX Master 4
        == Logi M750 pid=0xb02c page=0x0001
          name: Signature Plus M750
        """
        #expect(InputTrace.section(of: dump, productID: 0xB02C) == "== Logi M750 pid=0xb02c page=0x0001\n  name: Signature Plus M750")
        #expect(InputTrace.section(of: dump, productID: 0xC548)?.contains("MX Master 4") == true)
        #expect(InputTrace.section(of: dump, productID: 0x1234) == nil)
    }

    /// The replayed traces are read on macOS only (the daemon's tests), so check here that each one
    /// parses: it has events, and its first event's interface has a section in the dump.
    @Test func everyTraceFixtureParses() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Fixtures/traces").standardized
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".trace") }
        #expect(!names.isEmpty)
        for name in names {
            let text = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
            let trace = InputTrace.parse(text)
            let first = try #require(trace.events.first, "\(name) has no events")
            #expect(InputTrace.section(of: trace.dump, productID: first.productID) != nil, "\(name)")
            #expect(trace.events.map(\.seconds) == trace.events.map(\.seconds).sorted(), "\(name) is in order")
            #expect(trace.events.allSatisfy { InputTrace.keeps($0.report) }, "\(name) holds only what record keeps")
        }
    }
}
