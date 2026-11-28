import ApplicationServices
import Foundation
import PureMouseKit
import Testing
@testable import puremouse

/// `menu` actions (#162, Menu Item): how a path is found in a menu bar, what a failure logs, and
/// the permission it needs. The menu bar here is a tree of titles, as the Accessibility reads give
/// them, so no app is driven.
@Suite struct MenuItemPressTests {
    /// A menu bar, menu or item: its title (nil for a separator), whether it is enabled, and what
    /// it holds.
    struct Node: Sendable {
        let title: String?
        let enabled: Bool
        let items: [Node]

        init(_ title: String?, enabled: Bool = true, _ items: [Node] = []) {
            self.title = title
            self.enabled = enabled
            self.items = items
        }
    }

    /// The reads a search made, in order, so a test can see it asks no more than it needs.
    final class Reads {
        var titles: [String?] = []
        var enabled: [String?] = []
    }

    static let bar = Node(nil, [
        Node("Apple", [Node("About This Mac")]),
        Node("TextEdit", [Node("Settings…"), Node(nil), Node("Quit TextEdit")]),
        Node("Edit", [Node("Undo", enabled: false), Node("Copy"), Node(nil),
                      Node("Find", [Node("Find…"), Node("Find Next", enabled: false)])]),
        Node("Format", [Node("Font", [Node("Show Fonts"), Node("Bold"), Node("Italic")]),
                        Node("Text", enabled: false, [Node("Align Left")])]),
        Node("Window", [Node("Résumé.rtf")]),
    ])

    func find(_ path: [String], reads: Reads = Reads()) throws -> MenuMatch<Node> {
        try MenuSearch.find(path, in: Self.bar, items: { $0.items },
                            title: { reads.titles.append($0.title); return $0.title },
                            isEnabled: { reads.enabled.append($0.title); return $0.enabled })
    }

    func title(_ match: MenuMatch<Node>) -> String? {
        if case .found(let node) = match { node.title } else { nil }
    }

    @Test func itFollowsThePathToTheItem() throws {
        #expect(title(try find(["Format", "Font", "Bold"])) == "Bold")
        #expect(title(try find(["Edit", "Copy"])) == "Copy")
        #expect(title(try find(["TextEdit", "Quit TextEdit"])) == "Quit TextEdit")
    }

    @Test func titlesMatchWithoutCaseSpacesOrTheEllipsisCharacter() throws {
        #expect(title(try find(["format", "FONT", "bold"])) == "Bold")
        #expect(title(try find(["  Edit ", "Find", "Find..."])) == "Find…")
        #expect(title(try find(["TextEdit", "Settings..."])) == "Settings…")
        #expect(MenuSearch.matches("Zoom In", "zoom in"))
        #expect(MenuSearch.matches("Find…", "Find..."))
        // Accents count: a different letter is a different title.
        #expect(!MenuSearch.matches("Résumé.rtf", "Resume.rtf"))
        #expect(title(try find(["Window", "résumé.rtf"])) == "Résumé.rtf")
        // A title is whole, never a prefix.
        #expect(!MenuSearch.matches("Find Next", "Find"))
        #expect(MenuSearch.normalised("  Save As...  ") == "Save As…")
    }

    @Test func aMissingTitleNamesWhereItWasLookedFor() throws {
        guard case .missing(0) = try find(["Fromat", "Font", "Bold"]) else { Issue.record("menu"); return }
        guard case .missing(2) = try find(["Format", "Font", "Underline"]) else { Issue.record("item"); return }
        // An item that holds nothing has no item under it.
        guard case .missing(2) = try find(["Edit", "Copy", "Anything"]) else { Issue.record("leaf"); return }
        let path = ["Format", "Font", "Underline"]
        #expect(MenuSearch.problem(MenuMatch<Node>.missing(2), in: path)
            == #"menu "Format > Font > Underline": no "Underline" in "Font""#)
        #expect(MenuSearch.problem(MenuMatch<Node>.missing(0), in: ["Fromat", "Bold"]) == #"menu "Fromat > Bold": no menu "Fromat""#)
    }

    @Test func aDisabledItemOrSubmenuIsNotChosen() throws {
        guard case .disabled(1) = try find(["Edit", "Undo"]) else { Issue.record("item"); return }
        guard case .disabled(1) = try find(["Format", "Text", "Align Left"]) else { Issue.record("submenu"); return }
        guard case .disabled(2) = try find(["Edit", "Find", "Find Next"]) else { Issue.record("nested"); return }
        #expect(MenuSearch.problem(MenuMatch<Node>.disabled(1), in: ["Edit", "Undo"]) == #"menu "Edit > Undo": "Undo" is disabled"#)
    }

    @Test func itReadsOnlyWhatThePathNeeds() throws {
        let reads = Reads()
        _ = try find(["Edit", "Copy"], reads: reads)
        // The menu bar's titles up to Edit, then Edit's up to Copy; enabled only along the path.
        #expect(reads.titles == ["Apple", "TextEdit", "Edit", "Undo", "Copy"])
        #expect(reads.enabled == ["Edit", "Copy"])
    }

    @Test func aSeparatorNeverMatches() throws {
        guard case .missing(1) = try find(["Edit", ""]) else { Issue.record("blank"); return }
    }

    @Test func anErrorFromTheAppEndsTheSearch() {
        var asked = 0
        var thrown: (any Error)?
        do {
            _ = try MenuSearch.find(["Edit", "Copy"], in: Self.bar, items: { $0.items },
                                    title: { node in
                                        asked += 1
                                        if node.title == "TextEdit" { throw AXFailure.timedOut }
                                        return node.title
                                    },
                                    isEnabled: { $0.enabled })
        } catch {
            thrown = error
        }
        #expect(thrown as? AXFailure == .timedOut)
        #expect(asked == 2)
    }

    @Test func aFailureIsOneShortLine() {
        let path = ["Format", "Font", "Bold"]
        #expect(MenuItemPress.failure(.timedOut, path) == #"menu "Format > Font > Bold": the app did not answer"#)
        #expect(MenuItemPress.failure(.notAllowed, path)
            == #"menu "Format > Font > Bold": Accessibility not allowed (Privacy & Security › Accessibility)"#)
        #expect(MenuItemPress.failure(.other(-25200), path) == #"menu "Format > Font > Bold": Accessibility error -25200"#)
        #expect(AXFailure(.cannotComplete) == .timedOut && AXFailure(.apiDisabled) == .notAllowed)
        #expect(AXFailure(.failure) == .other(AXError.failure.rawValue))
        // A long path and a long title are cut, so the line stays short.
        let long = ["Window", String(repeating: "A very long window name ", count: 8)]
        let line = MenuSearch.problem(MenuMatch<Node>.missing(1), in: long) ?? ""
        #expect(line.count < 160 && !line.contains("\n"), "\(line)")
    }

    @Test func aPressTheAppAnswersLateStillCounts() {
        let path = ["File", "Export…"]
        #expect(MenuItemPress.pressed(.success, path) == nil)
        // An app that opened a dialog answers when it closes: the press was taken.
        #expect(MenuItemPress.pressed(.cannotComplete, path) == nil)
        #expect(MenuItemPress.pressed(.actionUnsupported, path)
            == #"menu "File > Export…": Accessibility error \#(AXError.actionUnsupported.rawValue)"#)
    }

    @Test func choosingAMenuItemNeedsAccessibility() {
        let action = Action.menuItem(["Edit", "Copy"])
        #expect(action.postsEvents)
        #expect(!Config.Binding.action(action).isPerformable(canPostEvents: false))
        #expect(Config.Binding.action(action).isPerformable(canPostEvents: true))
        #expect(!action.actsOnDevice)
    }

    @Test func theRequestTimeoutIsShort() {
        #expect(MenuItemPress.timeout > 0 && MenuItemPress.timeout <= 1)
    }
}
