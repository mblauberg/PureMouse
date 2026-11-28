import AppKit
import PureMouseAppSupport
import PureMouseKit
import SwiftUI

/// One choice in the action picker.
struct PickerEntry: Identifiable, Equatable {
    enum Kind: Equatable {
        case set(ButtonAction)
        /// Keyboard Shortcut…, Run Script… and the other Custom entries: opens that action's editor sheet.
        case editor(SheetRequest.Kind)
        /// Hold and Move: the button's hold form, with the standard directions.
        case gesture
        /// Hold and Scroll: the button's hold form, which scrolls the wheel into an action pair (`HoldScrollChoice`).
        case holdAndScroll
        /// More Ways to Press: adds the button's Double-click or Hold row (`doubleClick`, `hold`).
        case trigger(String)
    }

    let id: String
    let label: String
    var detail: String?
    let group: String?
    let kind: Kind
    /// An SF Symbol shown before the label.
    var symbol: String?
    /// A line under the label: what an action does, or why it is off.
    var caption: String?
    /// Shown but not chosen (`caption` says why).
    var isDisabled = false
    /// The shortcut's glyphs, trailing the row (a pack action's).
    var shortcutText: String?
    /// Under the label, in secondary text: what to know before choosing (a pack action's keymap note).
    var note: String?
    /// The app's pack action this entry is: searched with the catalogue's own matcher.
    var packAction: ActionPackEntry?
    /// The pack's app name, the section its actions sit in.
    var appName: String?

    var isPackAction: Bool { packAction != nil }

    /// Which row a picker belongs to. A Click row (`nil` trigger) ends with More Ways to Press when
    /// `allowsGesture`; a Hold row opens with No Action, Hold and Move and Hold and Scroll; on Double-click and Hold
    /// and Move's directions an unset trigger reads No Action and a while-held action (Precise
    /// Pointer) is not offered, since Kit takes one only as a click or a hold. A Sequence's step
    /// (`step`) reads No Action while unset and offers neither Do Nothing nor Sequence….
    struct Row: Equatable {
        /// The trigger, or `step` for a step of a Sequence (`SequenceSheet`).
        var trigger: String?
        /// The click is Precise Pointer, which owns the button: More Ways to Press is off.
        var clickOwnsButton = false
        /// Double-click or Hold does something, so the click cannot become Precise Pointer.
        var othersApply = false
        /// The picker belongs to a button (not the thumb wheel): while-held actions are offered.
        var allowsWhileHeld = true
        /// A Sequence's step that is its last, the one place Switch to Computer can go.
        var isLastStep = false

        static let click = Row()

        /// The picker of step `index` of `count` in a Sequence.
        static func step(_ index: Int, of count: Int) -> Row {
            Row(trigger: Self.stepTrigger, allowsWhileHeld: false, isLastStep: index == count - 1)
        }

        static let stepTrigger = "step"
        var isStep: Bool { trigger == Self.stepTrigger }
    }

    /// The picker's entries, in order. Gesture directions get neither Mouse Default nor Hold and
    /// Move. On a mouse or in an app, `inherited` (what applies elsewhere, and where from) adds the
    /// entry that removes the own binding, worded by its source, and Mouse Default then writes
    /// `"default"` as the scope's own value; but not while the wider scope already is Mouse Default
    /// (that is "Same as …" then), unless it is `current`. `haptics`: whether to list the haptic
    /// waveforms (`ControlAvailability`). `computers`: Switch to Computer 1, 2 and 3 in turn, at
    /// the foot of the Mouse section (`switchComputerAvailability`); none when empty. `row`: the
    /// trigger row it opens from (`Row`).
    static func all(allowsDefault: Bool, allowsGesture: Bool, inherited: InheritedValue<String>? = nil,
                    haptics: Bool = true, computers: [ControlAvailability] = [], current: ButtonAction = .standard,
                    row: Row = .click, app: String? = nil) -> [PickerEntry] {
        var entries: [PickerEntry] = []
        if let inherited {
            entries.append(PickerEntry(id: "inherit", label: inherited.entry, detail: "(\(inherited.inherited))", group: nil,
                                       kind: .set(.standard), symbol: "globe"))
        }
        let isTrigger = row.trigger != nil
        let none = PickerEntry(id: "none", label: isTrigger ? Triggers.noAction : "Do Nothing", group: nil,
                               kind: .set(.named("none")), symbol: ActionCatalog.symbol(for: "none"))
        if row.trigger == "hold" {
            entries.append(none)
            entries.append(PickerEntry(id: "gesture", label: ButtonAction.gesture.label, group: nil, kind: .gesture,
                                       symbol: Self.holdAndMoveSymbol))
            entries.append(PickerEntry(id: "holdAndScroll", label: HoldScrollChoice.title, group: nil, kind: .holdAndScroll,
                                       symbol: Self.holdAndScrollSymbol))
        }
        let widerIsDefault = inherited?.inherited == ButtonAction.standard.label
        if allowsDefault, !isTrigger, !widerIsDefault || current == .mouseDefault {
            // Where something wider applies, Mouse Default is a value of its own ("default") and
            // "Same as …" above is the entry that removes the key; at the top level they are one.
            entries.append(PickerEntry(id: "default", label: ButtonAction.standard.label, group: nil,
                                       kind: .set(inherited == nil ? .standard : .mouseDefault)))
        }
        if row.trigger != "hold", !row.isStep { entries.append(none) }
        let whileHeld = row.allowsWhileHeld && (row.trigger == nil || row.trigger == "hold")

        // On an app's page, that app's pack follows the top entries, in a section named for the app.
        if let app, let pack = ActionPackCatalog.shared.pack(for: app) {
            for action in pack.actions {
                entries.append(PickerEntry(
                    id: action.id, label: action.label, group: pack.name, kind: .set(action.buttonAction),
                    symbol: action.symbol ?? "app", shortcutText: Shortcut.display(action.payload),
                    note: action.keymapNote, packAction: action, appName: pack.name
                ))
            }
        }

        for group in ActionCatalog.groups {
            for name in group.names {
                let holds = ButtonAction.named(name).isWhileHeld
                if holds, !whileHeld { continue }
                var entry = PickerEntry(id: name, label: ActionCatalog.label(for: name), group: group.title,
                                        kind: .set(.named(name)), symbol: ActionCatalog.symbol(for: name),
                                        caption: ActionCatalog.caption(for: name))
                if holds, !isTrigger, row.othersApply, current != .named(name) {
                    entry.isDisabled = true
                    entry.caption = Self.removeOthersFirst
                }
                entries.append(entry)
            }
            if group.title == Self.switchComputerGroup {
                for (index, availability) in computers.enumerated() where availability.isShown {
                    let computer = index + 1
                    // The mouse is on the other computer after it, so only a Sequence's last step can be one.
                    let notLast = row.isStep && !row.isLastStep && current != .switchComputer(computer)
                    entries.append(PickerEntry(id: "switchComputer.\(computer)",
                                               label: ButtonAction.switchComputerLabel(computer), group: group.title,
                                               kind: .set(.switchComputer(computer)), symbol: Self.switchComputerSymbol,
                                               caption: notLast ? Self.onlyLastStep : availability.caption,
                                               isDisabled: notLast))
                }
            }
        }
        if haptics {
            for name in ActionCatalog.hapticNames {
                entries.append(PickerEntry(id: "haptic." + name, label: ActionCatalog.hapticLabel(for: name),
                                           group: ActionCatalog.hapticGroup, kind: .set(.haptic(name)), symbol: "waveform"))
            }
        }
        for kind in SheetRequest.Kind.allCases where !(row.isStep && kind == .sequence) {
            entries.append(PickerEntry(id: kind.entryID, label: kind.entryLabel, group: "Custom", kind: .editor(kind),
                                       symbol: kind.symbol))
        }
        if allowsGesture, !isTrigger {
            // More Ways to Press, at the foot. A click that owns the button leaves none to add.
            let off = row.clickOwnsButton ? Triggers.removeHoldFirst : nil
            let ways: [(String, String, Kind, String)] = [
                ("trigger.doubleClick", "Double-Click", .trigger("doubleClick"), "cursorarrow.click.2"),
                ("trigger.hold", "Hold", .trigger("hold"), "hand.tap"),
                ("gesture", ButtonAction.gesture.label, .gesture, Self.holdAndMoveSymbol),
                ("holdAndScroll", HoldScrollChoice.title, .holdAndScroll, Self.holdAndScrollSymbol),
            ]
            for (id, label, kind, symbol) in ways {
                entries.append(PickerEntry(id: id, label: label, group: Triggers.moreWaysToPress, kind: kind,
                                           symbol: symbol, caption: off, isDisabled: off != nil))
            }
        }
        return entries
    }

    static let holdAndMoveSymbol = "arrow.up.and.down.and.arrow.left.and.right"
    /// Switch to Computer N sits at the foot of this section.
    static let switchComputerGroup = "Mouse"
    static let switchComputerSymbol = "desktopcomputer"
    static let holdAndScrollSymbol = "arrow.up.arrow.down"

    /// Why Precise Pointer is off on a Click row whose Double-click or Hold does something: it would
    /// own the button, and they could not be told apart from it.
    static let removeOthersFirst = "Remove Double-click and Hold first."

    /// Why Switch to Computer is off on a Sequence's step other than the last.
    static let onlyLastStep = "Only as the last step."

    var isHaptic: Bool { group == ActionCatalog.hapticGroup }

    /// Whether a mouse or an app may choose Mouse Default for the button `key`: only where the mouse
    /// has a behaviour of its own to hand back (`Config.nativeBehaviour(of:)`). Under All Mice the
    /// choice is just an unbound button, so it is always there; `current` keeps a hand-edited
    /// "default" on another control in view.
    static func offersMouseDefault(for key: String, inMouseOrApp: Bool, current: ButtonAction = .standard) -> Bool {
        guard inMouseOrApp else { return true }
        if current == .mouseDefault { return true }
        return NamedButton.cid(forKey: key).flatMap(Config.nativeBehaviour(of:)) != nil
    }

    func matches(_ action: ButtonAction) -> Bool {
        if let packAction { return packAction.matches(action) }
        return switch (kind, action) {
        case (.set(let mine), _): mine == action
        case (.editor(let kind), _): kind.edits(action)
        case (.gesture, .gesture): true
        case (.holdAndScroll, .holdAndScroll): true
        default: false
        }
    }

    /// The search as typed, without its surrounding spaces; empty means no search.
    static func searchTerm(_ query: String) -> String { query.trimmingCharacters(in: .whitespaces) }

    func matchesQuery(_ query: String) -> Bool {
        let query = Self.searchTerm(query)
        if label.localizedStandardContains(query) || (group?.localizedStandardContains(query) ?? false) { return true }
        guard let packAction else { return false }
        return ActionPackCatalog.matches(action: packAction, query: query, appName: appName ?? "")
    }

    static func filter(_ entries: [PickerEntry], query: String) -> [PickerEntry] {
        let query = searchTerm(query)
        guard !query.isEmpty else { return entries }
        return entries.filter { $0.matchesQuery(query) }
    }
}

/// A row of the picker's list: an entry, or the haptic group's own row, which opens and closes
/// the group (collapsed by default, since only one mouse has the motor).
enum PickerItem: Identifiable, Equatable {
    case entry(PickerEntry)
    case hapticGroup(expanded: Bool)
    case showAll(section: String, count: Int)
    case packHint(String)

    static let hapticGroupID = "group.haptics"
    static let hapticCaption = "Makes the mouse vibrate. Needs an MX Master 4."

    var id: String {
        switch self {
        case .entry(let entry): entry.id
        case .hapticGroup: Self.hapticGroupID
        case .showAll(let section, _): "showAll.\(section)"
        case .packHint: "hint.pack"
        }
    }

    var isDisabled: Bool { if case .entry(let entry) = self { entry.isDisabled } else { false } }

    /// The section the row sits under: the haptic group's entries sit under its row, not a header.
    var section: String? {
        switch self {
        case .entry(let entry): entry.isHaptic ? nil : entry.group
        case .hapticGroup: nil
        case .showAll(let section, _): section
        case .packHint: nil
        }
    }

    /// The rows for a search or browse. The haptic entries fold into their group's row, which is
    /// open while `hapticsOpen` or while the search matches one of them. The app's own pack section
    /// folds to five rows and "Show All (N)" when it has more than six, unless searching or in
    /// `expandedSections`. In Mouse scope (`app == nil`) a search that finds nothing says which
    /// apps' packs have it.
    static func visible(
        _ entries: [PickerEntry],
        query: String,
        hapticsOpen: Bool,
        expandedSections: Set<String> = [],
        app: String? = nil
    ) -> [PickerItem] {
        let searching = !PickerEntry.searchTerm(query).isEmpty
        let expanded = hapticsOpen || searching
        let packCounts = Dictionary(grouping: entries.filter(\.isPackAction), by: \.group).mapValues(\.count)
        var shown: [String?: Int] = [:]
        var items: [PickerItem] = []
        for entry in PickerEntry.filter(entries, query: query) {
            if entry.isHaptic {
                if !items.contains(.hapticGroup(expanded: expanded)) { items.append(.hapticGroup(expanded: expanded)) }
                if expanded { items.append(.entry(entry)) }
            } else if entry.isPackAction, !searching, let section = entry.group,
                      packCounts[section, default: 0] > foldThreshold, !expandedSections.contains(section) {
                let count = shown[section, default: 0]
                shown[section] = count + 1
                if count < foldedRows {
                    items.append(.entry(entry))
                } else if count == foldedRows {
                    items.append(.showAll(section: section, count: packCounts[section, default: 0]))
                }
            } else {
                var entry = entry
                // A search shows where a pack action lives, since its section is not always in view.
                if searching, entry.isPackAction { entry.detail = entry.packAction?.category }
                items.append(.entry(entry))
            }
        }
        if searching, app == nil, items.isEmpty {
            let apps = ActionPackCatalog.shared.appsMatchingSearch(PickerEntry.searchTerm(query))
            if !apps.isEmpty {
                items.append(.packHint("Also in \(ListFormatter.localizedString(byJoining: apps)). Choose them on the app's page."))
            }
        }
        return items
    }

    /// The pack sections to start open: the one whose action is the current binding, so its
    /// checkmark is in view.
    static func sectionsHolding(_ current: ButtonAction, in entries: [PickerEntry]) -> Set<String> {
        Set(entries.filter { $0.isPackAction && $0.matches(current) }.compactMap(\.group))
    }

    /// A section with more rows than this folds to `foldedRows` and Show All.
    static let foldThreshold = 6
    static let foldedRows = 5

    /// The group starts open when the current action is one of its waveforms.
    static func opensHaptics(for current: ButtonAction) -> Bool {
        if case .haptic = current { return true }
        return false
    }
}

/// The popover behind each action button: a search field over a grouped list, operated with the
/// arrow keys and Return as well as the pointer. The list draws the system's selection.
struct ActionPicker: View {
    let current: ButtonAction
    let entries: [PickerEntry]
    var app: String? = nil
    /// Opened from the keyboard: the search field takes focus at once. Opened with the pointer,
    /// nothing is focused (no ring or caret) until the first keystroke, which goes to the search.
    var focusSearch = false
    let choose: (PickerEntry) -> Void

    @State private var query = ""
    @State private var highlighted: String?
    @State private var hapticsOpen: Bool
    @State private var expandedSections: Set<String>

    init(current: ButtonAction, entries: [PickerEntry], app: String? = nil, focusSearch: Bool = false, choose: @escaping (PickerEntry) -> Void) {
        self.current = current
        self.entries = entries
        self.app = app
        self.focusSearch = focusSearch
        self.choose = choose
        _hapticsOpen = State(initialValue: PickerItem.opensHaptics(for: current))
        _expandedSections = State(initialValue: PickerItem.sectionsHolding(current, in: entries))
    }

    private var visible: [PickerItem] {
        PickerItem.visible(entries, query: query, hapticsOpen: hapticsOpen, expandedSections: expandedSections, app: app)
    }

    /// Consecutive rows under one header.
    private var sections: [(title: String?, items: [PickerItem])] {
        var sections: [(title: String?, items: [PickerItem])] = []
        for item in visible {
            if let last = sections.last, last.title == item.section {
                sections[sections.count - 1].items.append(item)
            } else {
                sections.append((item.section, [item]))
            }
        }
        return sections
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SearchField(text: $query, placeholder: "Search actions", focusOnAppear: focusSearch,
                        onMove: move, onSubmit: submit)
                .accessibilityLabel("Search actions")
            // The rule that keeps rows scrolling under the field from reading as part of it.
            Divider()
            ScrollViewReader { proxy in
                List(selection: Binding(get: { highlighted }, set: { select($0) })) {
                    ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                        Section {
                            ForEach(section.items) { item in
                                row(item)
                                    .tag(item.id)
                                    .id(item.id)
                                    .selectionDisabled(item.isDisabled)
                                    .disabled(item.isDisabled)
                                    .accessibilityAction { activate(item) }
                                    .listRowSeparator(.hidden)
                            }
                        } header: {
                            if let title = section.title { Text(title) }
                        }
                    }
                    if visible.isEmpty {
                        Text("No matching actions").foregroundStyle(.secondary)
                            .selectionDisabled()
                    }
                }
                // The rows sit on the popover's own material, as a menu's do: no second, inset
                // surface inside the popover and no separators between actions.
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onKeyPress(.return) {
                    submit()
                    return .handled
                }
                .onChange(of: highlighted) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
        .padding(8)
        // A List has no size of its own, so the popover keeps one width and height (allow-listed in
        // UIChromeScanTests); the search field and the list take theirs from the system.
        .frame(width: 320, height: 464)
        .onAppear { highlighted = entries.first { $0.matches(current) }?.id }
        .onChange(of: query) { _, _ in highlighted = visible.first?.id }
    }

    @ViewBuilder private func row(_ item: PickerItem) -> some View {
        switch item {
        case .entry(let entry):
            PickerRow(entry: entry, checked: entry.matches(current))
        case .hapticGroup(let expanded):
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ActionCatalog.hapticGroup)
                    if expanded {
                        Text(PickerItem.hapticCaption).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        case .showAll(let section, let count):
            Button {
                expandedSections.insert(section)
            } label: {
                HStack {
                    Text("Show All (\(count))")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show all \(count) actions in \(section)")
        case .packHint(let text):
            Text(text)
                .foregroundStyle(.secondary)
                .selectionDisabled()
        }
    }

    /// The list sets the selection on a click, which picks the row as a menu does; anything
    /// else (arrows in a focused list) only moves the selection.
    private func select(_ id: String?) {
        highlighted = id
        guard let id, let item = visible.first(where: { $0.id == id }),
              let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type) else { return }
        activate(item)
    }

    private func activate(_ item: PickerItem) {
        switch item {
        case .entry(let entry): if !entry.isDisabled { choose(entry) }
        case .hapticGroup: hapticsOpen.toggle()
        case .showAll(let section, _): expandedSections.insert(section)
        case .packHint: break
        }
    }

    private func move(_ delta: Int) {
        let list = visible.filter {
            if case .packHint = $0 { return false }
            return true
        }
        guard !list.isEmpty else { return }
        let index = list.firstIndex { $0.id == highlighted } ?? (delta > 0 ? -1 : list.count)
        highlighted = list[min(max(index + delta, 0), list.count - 1)].id
    }

    private func submit() {
        let selectable = visible.filter {
            if case .packHint = $0 { return false }
            return true
        }
        if let item = selectable.first(where: { $0.id == highlighted }) ?? selectable.first {
            activate(item)
        }
    }
}

private struct PickerRow: View {
    let entry: PickerEntry
    let checked: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark")
                .imageScale(.small)
                .opacity(checked ? 1 : 0)
                .accessibilityHidden(true)
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(entry.label).lineLimit(1).help(entry.label).layoutPriority(1)
                        // The detail gives way first: one line, cut at its end, as a menu item is.
                        if let detail = entry.detail { Text(detail).lineLimit(1).foregroundStyle(.secondary).help(detail) }
                    }
                    if let caption = entry.caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
                    if let note = entry.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
            } icon: {
                Image(systemName: entry.symbol ?? "circle")
                    .opacity(entry.symbol == nil ? 0 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let shortcut = entry.shortcutText {
                Spacer(minLength: 8)
                Text(shortcut)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, entry.isHaptic ? 12 : 0)
        .foregroundStyle(entry.isDisabled ? .tertiary : .primary)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

/// A native `NSSearchField` that hands ↑/↓/Return to the list below it. Unless told to focus at
/// once, it takes focus on the first keystroke in its window, which it then receives.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var focusOnAppear = false
    let onMove: (Int) -> Void
    let onSubmit: () -> Void

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.focusRingType = .none
        let focus = focusOnAppear
        DispatchQueue.main.async { field.window?.makeFirstResponder(focus ? field : nil) }
        context.coordinator.watchKeys(for: field)
        return field
    }

    static func dismantleNSView(_ field: NSSearchField, coordinator: Coordinator) {
        coordinator.stopWatching()
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField
        private var monitor: Any?
        init(parent: SearchField) { self.parent = parent }

        /// Hands a keystroke to the field when nothing in its window has focus: it becomes first
        /// responder before the event is dispatched, so the key lands in it. Escape (close) and
        /// Tab (keyboard navigation) keep their usual meaning.
        func watchKeys(for field: NSSearchField) {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak field] event in
                // Local monitors run on the main thread.
                nonisolated(unsafe) let event = event
                nonisolated(unsafe) var result: NSEvent? = event
                MainActor.assumeIsolated {
                    guard let field, let window = field.window, field.currentEditor() == nil,
                          event.window === window || event.window === window.parent,
                          ![48, 53].contains(event.keyCode),
                          event.modifierFlags.isDisjoint(with: [.command, .control]) else { return }
                    // With nothing focused the popover may not be key; the key then reached
                    // the Settings window, so deliver it to the field here.
                    if !window.isKeyWindow { window.makeKey() }
                    window.makeFirstResponder(field)
                    if event.window !== window {
                        field.currentEditor()?.keyDown(with: event)
                        result = nil
                    }
                }
                return result
            }
        }

        func stopWatching() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1)
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1)
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit()
            default: return false
            }
            return true
        }
    }
}

/// The button showing a binding, drawn as the form's own pop-up menus are (natural width,
/// trailing, the system chevrons; every choice in primary, an inherited one too). It opens the searchable
/// picker, which a `Picker` cannot hold.
struct ActionButton: View {
    @Environment(AppModel.self) private var model
    let action: ButtonAction
    let allowsDefault: Bool
    let allowsGesture: Bool
    @Binding var isPresented: Bool
    let choose: (PickerEntry) -> Void
    var accessibilityName: String
    /// In an app or on a mouse: what applies elsewhere, which `.standard` shows (`InheritedValue`).
    var sameAsInherited: String?
    /// `sameAsInherited` as VoiceOver says it (a shortcut in words); the label itself when nil.
    var spokenInherited: String?
    /// The wider scope `sameAsInherited` comes from: Mouse Settings for an app, All Mice for a mouse.
    var source = InheritedScope.mouseSettings
    /// The scope whose mice decide whether the haptic waveforms are listed.
    var scope = ConfigScope.global
    /// The trigger row the pop-up is on (`PickerEntry.Row`).
    var row = PickerEntry.Row.click
    /// The bundle ID of the app whose pack actions apply.
    var app: String? = nil
    @State private var openedFromKeyboard = false

    /// A scope's binding as its row shows it: `.standard` leaves it to the inherited label. On a
    /// trigger row other than the click, an unset trigger reads No Action.
    static func inherited(_ action: ButtonAction, inheriting: String, source: String = InheritedScope.mouseSettings,
                          trigger: Bool = false) -> InheritedValue<String> {
        InheritedValue(own: action == .standard ? nil : trigger ? action.triggerLabel : action.label,
                       inherited: inheriting, source: source)
    }

    /// A trigger of a table as its row shows it: the scope's own, else the wider table's (or nothing).
    static func inherited(_ trigger: AppButton.Trigger, source: String) -> InheritedValue<String> {
        inherited(trigger.own, inheriting: trigger.inheritedLabel, source: source, trigger: true)
    }

    private var inherited: InheritedValue<String>? {
        sameAsInherited.map { Self.inherited(action, inheriting: $0, source: source, trigger: row.trigger != nil) }
    }

    /// Longer labels (a command) are shortened in the middle to this many characters.
    static let labelLimit = 32

    private var label: String {
        if let inherited, inherited.isInherited { return inherited.effective }
        return Self.displayName(for: action, in: app, trigger: row.trigger != nil)
    }

    /// Display name order for a stored binding: its label if it has one, else a match against the app's
    /// catalogue. On a trigger row other than the click, an unset trigger reads No Action.
    public static func displayName(for action: ButtonAction, in app: String? = nil, trigger: Bool = false) -> String {
        if let app, let packAction = ActionPackCatalog.shared.action(matching: action, in: app) {
            return packAction.label
        }
        return trigger ? action.triggerLabel : action.label
    }

    /// What VoiceOver reads as the value: a shortcut in words ("Shift Command 4"), not glyphs, and
    /// an inherited one with its source ("Mission Control, same as Mouse Settings").
    static func spokenValue(for action: ButtonAction, in app: String? = nil, inheriting: String?, spokenInheriting: String?,
                            source: String = InheritedScope.mouseSettings, trigger: Bool = false) -> String {
        let ownSpoken: String? = if action == .standard {
            nil
        } else if let app, let packAction = ActionPackCatalog.shared.action(matching: action, in: app) {
            packAction.label
        } else if trigger, action == .named("none") {
            action.triggerLabel
        } else {
            action.spokenLabel
        }
        guard let inheriting else { return ownSpoken ?? (trigger ? action.triggerLabel : action.spokenLabel) }
        return InheritedValue(own: ownSpoken, inherited: spokenInheriting ?? inheriting, source: source).spoken
    }

    /// The haptic waveforms, unless the mouse is known to have no motor; a bound one still shows.
    private var offersHaptics: Bool { Self.offersHaptics(for: action, devices: model.capabilityDevices(in: scope)) }

    /// Switch to Computer 1, 2 and 3, each where a deciding mouse has that computer; a bound one
    /// still shows, with the caption.
    private var offeredComputers: [ControlAvailability] {
        Self.switchComputerAvailability(for: action, devices: model.capabilityDevices(in: scope))
    }

    /// Switch to Computer N's availability for N = 1, 2, 3 (`ControlAvailability.switchComputer`),
    /// for `devices` (`AppModel.capabilityDevices(in:)`) with `action` bound.
    static func switchComputerAvailability(for action: ButtonAction, devices: [Status.Device]) -> [ControlAvailability] {
        Action.computerRange.map { computer in
            ControlAvailability.switchComputer(computer, devices: devices, configured: action == .switchComputer(computer))
        }
    }

    /// Whether the picker lists the haptic waveforms for `devices` (`AppModel.capabilityDevices(in:)`):
    /// unless one is known to lack the motor, or when `action` is a waveform already bound.
    static func offersHaptics(for action: ButtonAction, devices: [Status.Device]) -> Bool {
        let bound = if case .haptic = action { true } else { false }
        return ControlAvailability.of([\.haptics], devices: devices, configured: bound).isShown
    }

    var body: some View {
        Button {
            openedFromKeyboard = NSApp.currentEvent?.type == .keyDown
            isPresented = true
        } label: {
            PopUpLabel(text: Self.shortened(label))
        }
        .fixedSize()
        .help(Self.tooltip(for: action, in: app))
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(Self.spokenValue(for: action, in: app, inheriting: sameAsInherited, spokenInheriting: spokenInherited,
                                             source: source, trigger: row.trigger != nil))
        .accessibilityHint("Opens the list of actions")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            ActionPicker(current: action,
                         entries: PickerEntry.all(allowsDefault: allowsDefault, allowsGesture: allowsGesture,
                                                  inherited: inherited, haptics: offersHaptics, computers: offeredComputers,
                                                  current: action, row: row, app: app),
                         app: app,
                         focusSearch: openedFromKeyboard) { entry in
                isPresented = false
                choose(entry)
            }
        }
    }

    /// `text`, shortened in the middle to `labelLimit` characters.
    static func shortened(_ text: String) -> String {
        guard text.count > labelLimit else { return text }
        let half = (labelLimit - 1) / 2
        return text.prefix(half) + "…" + text.suffix(labelLimit - 1 - half)
    }

    /// The tooltips are under 75 characters (docs/ui-language.md).
    nonisolated static let tooltipLimit = 74

    /// The tooltip: what a shortcut presses or a command runs, shortened to `tooltipLimit`.
    static func tooltip(for action: ButtonAction, in app: String? = nil) -> String {
        var text = switch action {
        case .run(let command): "Runs: \(command)"
        case .appleScript(let source):
            "Runs: " + source.split(whereSeparator: { $0.isNewline })
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        case .open(let spec): "Opens \(spec)"
        case .runShortcut(let name): "Runs the Shortcut \u{201C}\(name)\u{201D}"
        case .menuItem(let path): "Chooses \(MenuPath.text(path))"
        case .sequence(let steps, _): steps.map(\.label).joined(separator: ", ")
        case .insertText(let text): "Types \u{201C}\(text.split(whereSeparator: { $0.isNewline }).joined(separator: " "))\u{201D}"
        case .keys(let spec): "Presses \(Shortcut.display(spec) ?? spec)"
        default: ""
        }
        if let app, let note = ActionPackCatalog.shared.action(matching: action, in: app)?.keymapNote {
            text += ". \(note)."
        }
        guard text.count > tooltipLimit else { return text }
        let half = (tooltipLimit - 1) / 2
        return text.prefix(half) + "…" + text.suffix(tooltipLimit - 1 - half)
    }

    static func tooltip(for action: ButtonAction) -> String {
        tooltip(for: action, in: nil)
    }
}
