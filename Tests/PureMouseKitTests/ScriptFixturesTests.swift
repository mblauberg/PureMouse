import Foundation
import PureMouseKit
import Testing

/// The configs in scripts/fixtures, which the UI matrix and the captures start from
/// (docs/development.md, UI matrix): each decodes, with no warning, so a capture shows what it says.
@Test func everyScriptFixtureDecodesCleanly() throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("scripts/fixtures")
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
    #expect(files.count >= 3)
    for file in files {
        let config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: file))
        #expect(config.warnings.isEmpty, "\(file.lastPathComponent): \(config.warnings)")
    }
}
