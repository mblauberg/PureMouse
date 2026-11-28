import Foundation
import PureMouseKit
import Testing
@testable import puremouse

/// Every trace in `Tests/Fixtures/traces` replayed into a session (`TraceReplay`), against the
/// golden beside it: `<name>.trace` (from `puremouse record`), `<name>.json` (the config it is
/// replayed under) and `<name>.expected` (what the session did). `PUREMOUSE_UPDATE_GOLDEN=1`
/// rewrites the goldens from the replays; review the diff (docs/development.md, Input traces).
@Suite(.quietLog) @MainActor
struct TraceReplayTests {
    nonisolated static let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Fixtures/traces")

    nonisolated static let names: [String] = {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".trace") }.map { String($0.dropLast(6)) }.sorted()
    }()

    @Test func thereAreTracesToReplay() {
        #expect(!Self.names.isEmpty)
    }

    @Test(arguments: TraceReplayTests.names)
    func aTraceReplaysAsItsGoldenSays(_ name: String) async throws {
        let trace = try String(contentsOf: Self.directory.appending(path: "\(name).trace"), encoding: .utf8)
        let config = try JSONDecoder().decode(Config.self,
                                              from: Data(contentsOf: Self.directory.appending(path: "\(name).json")))
        let actual = try await TraceReplay.run(trace, config: config).map { $0 + "\n" }.joined()
        let golden = Self.directory.appending(path: "\(name).expected")
        if ProcessInfo.processInfo.environment["PUREMOUSE_UPDATE_GOLDEN"] == "1" {
            try actual.write(to: golden, atomically: true, encoding: .utf8)
            return
        }
        let expected = try String(contentsOf: golden, encoding: .utf8)
        // The whole replay on a mismatch, so a CI log shows what changed.
        #expect(actual == expected, "\(name) now replays as:\n\(actual)")
    }
}
